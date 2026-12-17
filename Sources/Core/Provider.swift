import Foundation
import OSLog

enum ProviderKind: String, CaseIterable, Codable, Sendable { case nvidia = "NVIDIA", openRouter = "OpenRouter"
    case compatible = "OpenAI compatible", ollama = "Ollama"
    var defaultModel:String {
        switch self {
        case .nvidia: "nvidia/nemotron-3.5-lightning-30b-a3b"
        case .openRouter: "openrouter/free"
        default: ""
        }
    }
    func base(_ override:String? = nil) throws -> URL {
        switch self {
        case .nvidia: return URL(string:"https://integrate.api.nvidia.com/v1")!
        case .openRouter: return URL(string:"https://openrouter.ai/api/v1")!
        case .ollama: return URL(string:"http://127.0.0.1:11434/v1")!
        case .compatible:
            guard let raw = override ?? UserDefaults.standard.string(forKey:"compatibleBase"),
                  let c = URLComponents(string:raw), c.scheme == "https", c.host?.nonempty != nil,
                  c.password == nil, c.user == nil, c.query == nil, c.fragment == nil,
                  c.path.hasSuffix("/v1"), !raw.contains(" "), let url = c.url else { throw ProviderError.endpoint }
            return url
        }
    }
}
private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) { completionHandler(nil) }
}
struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    let role: String
    let content: String
    var date: Date = Date()
    var cloudEligible: Bool = true
    var destination: ProviderKind? = nil
    var wire: WireMessage { WireMessage(role: role, content: content) }
}
struct WireMessage: Codable, Equatable, Sendable { let role: String; let content: String }
enum ProviderError: LocalizedError {
    case endpoint, model, missingKey, paidModel, http(Int), empty, unsupported
    case reasoningOnly, truncated, malformed, incomplete, blocked, remote, oversized
    var errorDescription: String? { switch self {
    case .endpoint: "Use an HTTPS base URL ending in /v1 without credentials, query or fragment."
    case .model: "Choose an available model in Settings → Advanced."
    case .missingKey: "No API key saved. Local commands still work. Add a free-tier key in Settings."
    case .paidModel: "OpenRouter is restricted to openrouter/free or models ending in :free."
    case .http(let code): code == 404 ? "Model or endpoint unavailable. Check Advanced." : code == 429 ? "Provider rate limit reached. Try later; local commands still work." : code == 401 || code == 403 ? "Provider rejected the credential or access. Check Settings." : "Provider unavailable (HTTP \(code)). Try later."
    case .empty: "The model finished without visible text. Try a shorter prompt or check the model settings."
    case .reasoningOnly: "Only reasoning was returned. Increase the completion budget in Advanced."
    case .truncated: "The completion limit was reached. Increase the budget in Advanced or ask for a shorter answer."
    case .malformed: "The response format was invalid. Check the chat completions endpoint."
    case .incomplete: "The stream ended early. Check your connection and try again."
    case .blocked: "The provider stopped generation. Rephrase the request."
    case .remote: "The provider reported a stream error. Check access and quota before trying again."
    case .oversized: "The answer exceeded the display limit. Ask for a shorter reply."
    case .unsupported: "Ollama is reserved for a future phase. No local model was loaded."
    } }
}
protocol InferenceProvider: Sendable { func reply(messages: [WireMessage]) async throws -> String }
struct CloudProvider: InferenceProvider {
    let kind: ProviderKind
    let model: String
    let key: String
    static let transport:URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForResource = 120
        return URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
    }()
    var session:URLSession = CloudProvider.transport
    var baseOverride:String? = nil
    var budget:Int = CloudProvider.savedBudget
    static var savedBudget:Int {
        let n = UserDefaults.standard.integer(forKey:"completionBudget")
        return n == 0 ? 4096 : min(16384,max(1024,n))
    }
    var diagnostics:@Sendable (AttemptMetrics)->Void = { $0.log() }
    func models() async throws -> [String] {
        var r = URLRequest(url:try kind.base(baseOverride).appendingPathComponent("models"))
        r.timeoutInterval = 15
        if !key.isEmpty && kind != .ollama { r.setValue("Bearer "+key,forHTTPHeaderField:"Authorization") }
        let (data,response) = try await session.data(for:r)
        guard let http = response as? HTTPURLResponse else { throw ProviderError.empty }
        guard http.statusCode == 200 else { throw ProviderError.http(http.statusCode) }
        struct List:Decodable { struct Item:Decodable { let id:String }; let data:[Item] }
        return try JSONDecoder().decode(List.self,from:data).data.map(\.id).filter {
            !$0.isEmpty && $0.count <= 200 && (kind != .openRouter || $0.hasSuffix(":free") || $0 == "openrouter/free")
        }.sorted()
    }
    func request(messages: [WireMessage], streaming: Bool = false) throws -> URLRequest {
        guard kind == .ollama || !key.isEmpty else { throw ProviderError.missingKey }
        guard kind != .openRouter || model == "openrouter/free" || model.hasSuffix(":free") else { throw ProviderError.paidModel }
        guard model.nonempty != nil, model.count <= 200 else { throw ProviderError.model }
        var request = URLRequest(url:try kind.base(baseOverride).appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"; request.timeoutInterval = 60
        if kind != .ollama { request.setValue("Bearer "+key, forHTTPHeaderField:"Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField:"Accept")
        struct Body: Encodable { let model: String; let messages: [WireMessage]; let max_tokens:Int; let stream: Bool; let chat_template_kwargs: [String: Bool]? }
        request.httpBody = try JSONEncoder().encode(Body(model: model, messages: messages, max_tokens:min(16384,max(1024,budget)), stream: streaming, chat_template_kwargs: kind == .nvidia && [kind.defaultModel,"nvidia/nemotron-3-nano-30b-a3b"].contains(model) ? ["enable_thinking": false] : nil))
        return request
    }
    func reply(messages:[WireMessage]) async throws -> String {
        try await attempt(messages,stream:false,retry:false) { _ in }
    }

    func streamed(messages:[WireMessage], allowFreeRetry:Bool = false,
                  update:@MainActor @Sendable (String)->Void) async throws -> String {
        do {
            return try await attempt(messages,stream:true,retry:false,update:update)
        } catch let failure as EmptyStream {
            try Task.checkCancellation()
            guard allowFreeRetry else { throw failure.reason }
            // Never recurse or change provider, parameters, model or turn.
            return try await attempt(messages,stream:false,retry:true,update:update)
        }
    }

    private struct EmptyStream:Error { let reason:ProviderError }

    private func attempt(_ messages:[WireMessage],stream:Bool,retry:Bool,
                         update:@MainActor @Sendable (String)->Void) async throws -> String {
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime-start)*1000) }
        var parser = AnswerParser()
        var info = AttemptMetrics(stream:stream,retry:retry)
        var last = -100
        var delivered = false
        defer {
            info.elapsedMS = elapsed()
            info.visible = parser.text.count
            info.events = parser.events
            info.finish = parser.finish
            info.usage = parser.usage
            info.reasoning = parser.reasoning
            diagnostics(info)
        }
        do {
            try Task.checkCancellation()
            let request = try request(messages:messages,streaming:stream)
            if stream {
                let (bytes,response) = try await session.bytes(for:request)
                defer { bytes.task.cancel() }
                info.http = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard info.http == 200 else { throw ProviderError.http(info.http) }
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    if try parser.line(line) { break }
                    if parser.text.nonempty != nil && (elapsed()-last >= 80) {
                        if info.firstMS == nil { info.firstMS = elapsed() }
                        delivered = true
                        await update(parser.text)
                        last = elapsed()
                    }
                }
            } else {
                let (data,response) = try await session.data(for:request)
                info.http = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard info.http == 200 else { throw ProviderError.http(info.http) }
                try parser.decode(data,stream:false)
            }
            try Task.checkCancellation()
            let answer = try parser.answer()
            if info.firstMS == nil { info.firstMS = elapsed() }
            if last < 0 || retry { await update(answer) }
            try Task.checkCancellation()
            return answer
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                info.category = "cancelled"
                throw CancellationError()
            }
            if let reason = error as? ProviderError {
                info.category = reason.category
                if stream && !delivered && parser.text.nonempty == nil && !parser.action && parser.complete {
                    switch reason {
                    case .empty,.reasoningOnly,.truncated: throw EmptyStream(reason:reason)
                    default: break
                    }
                }
            } else { info.category = (error as? URLError)?.code == .timedOut ? "timeout" : "network" }
            throw error
        }
    }
}

extension ProviderError {
    var category:String {
        switch self {
        case .http(let status): status == 429 ? "rate_limit" : [401,403].contains(status) ? "auth" : "http"
        case .model: "model"
        case .endpoint: "endpoint"
        case .paidModel: "paid_model"
        case .missingKey: "no_key"
        case .unsupported: "unsupported"
        case .empty: "empty"
        case .reasoningOnly: "reasoning_only"
        case .truncated: "token_limit"
        case .malformed: "malformed"
        case .incomplete: "incomplete"
        case .blocked: "filtered"
        case .remote: "provider"
        case .oversized: "size_limit"
        }
    }
}

// Fixed vocabulary and counters only. Never pass a response, key or Error to Logger.
struct AttemptMetrics:Sendable {
    let stream:Bool
    let retry:Bool
    var http = 0, elapsedMS = 0, visible = 0, events = 0
    var firstMS:Int?
    var finish = "none", category = "ok"
    var reasoning = false
    var usage = Usage()
    struct Usage:Sendable { var prompt:Int?, completion:Int?, reasoning:Int?, total:Int? }
    var summary:String {
        func n(_ value:Int?)->String { value.map(String.init) ?? "-" }
        return "stream=\(stream) retry=\(retry) http=\(http) ms=\(elapsedMS) firstVisibleMS=\(n(firstMS)) finish=\(finish) events=\(events) chars=\(visible) reasoning=\(reasoning) promptTokens=\(n(usage.prompt)) completionTokens=\(n(usage.completion)) reasoningTokens=\(n(usage.reasoning)) totalTokens=\(n(usage.total)) category=\(category)"
    }
    func log() {
        Logger(subsystem:Bundle.main.bundleIdentifier ?? "FRIDAY",category:"AIResponse").notice("\(summary,privacy:.public)")
    }
}

struct AnswerParser {
    private(set) var events = 0, finish = "none", text = ""
    private(set) var reasoning = false, action = false, complete = false
    private(set) var usage = AttemptMetrics.Usage()
    private var carry = "", hidden = false, pending = ""
    private typealias Object = [String:Any]

    mutating func line(_ input:String) throws -> Bool {
        let value = input.trimmingCharacters(in:.whitespaces)
        if value.hasPrefix("event:") && value.lowercased().contains("error") { throw ProviderError.remote }
        guard value.hasPrefix("data:") else {
            if value.hasPrefix("{") {
                guard events == 0 else { throw ProviderError.malformed }
                try decode(Data(value.utf8),stream:false)
                return true
            }
            return false
        }
        let payload = String(value.dropFirst(5)).trimmingCharacters(in:.whitespaces)
        if payload == "[DONE]" {
            guard pending.isEmpty else { throw ProviderError.malformed }
            complete = true
            return true
        }
        if payload.isEmpty { return false }
        pending += (pending.isEmpty ? "" : "\n") + payload
        guard pending.utf8.count <= 262144 else { throw ProviderError.oversized }
        let data = Data(pending.utf8)
        guard let obj = (try? JSONSerialization.jsonObject(with:data)) as? Object else {
            // A single SSE event may use multiple data lines.
            guard pending.hasPrefix("{"), !pending.hasSuffix("}") else { throw ProviderError.malformed }
            return false
        }
        pending = ""
        try consume(obj,stream:true)
        return false
    }

    mutating func decode(_ data:Data,stream:Bool) throws {
        guard let obj = (try? JSONSerialization.jsonObject(with:data)) as? Object else { throw ProviderError.malformed }
        try consume(obj,stream:stream)
    }

    private mutating func consume(_ obj:Object,stream:Bool) throws {
        events += 1
        if let error = obj["error"], !(error is NSNull) {
            if let code = (error as? Object)?["code"] as? Int, (400...599).contains(code) { throw ProviderError.http(code) }
            throw ProviderError.remote
        }
        if let u = obj["usage"] as? Object {
            usage.prompt = u["prompt_tokens"] as? Int ?? usage.prompt
            usage.completion = u["completion_tokens"] as? Int ?? usage.completion
            usage.total = u["total_tokens"] as? Int ?? usage.total
            usage.reasoning = (u["completion_tokens_details"] as? Object)?["reasoning_tokens"] as? Int ?? usage.reasoning
        }
        guard let choices = obj["choices"] as? [Object] else {
            if obj["usage"] != nil { return }
            throw ProviderError.malformed
        }
        guard let choice = choices.first(where:{ ($0["index"] as? Int ?? 0) == 0 }) else {
            if !stream { complete = true }
            return
        }
        if let reason = choice["finish_reason"] as? String {
            finish = ["stop","length","content_filter","tool_calls","function_call","error"].contains(reason) ? reason : "other"
            complete = true
        }
        let delta = choice["delta"] as? Object
        let message = choice["message"] as? Object
        guard delta != nil || message != nil || finish != "none" else { throw ProviderError.malformed }
        for part in [delta,message].compactMap({$0}) {
            for field in ["reasoning_content","reasoning","reasoning_details"] {
                if let item = part[field], !(item is NSNull) { reasoning = true }
            }
            if (part["tool_calls"] as? [Any])?.isEmpty == false || part["function_call"] is Object { action = true }
            if let refusal = part["refusal"] as? String, !refusal.isEmpty { throw ProviderError.blocked }
        }
        if action || ["tool_calls","function_call","error","other"].contains(finish) { throw ProviderError.remote }
        if finish == "content_filter" { throw ProviderError.blocked }
        if let item = delta?["content"], !(item is NSNull) {
            guard let s = item as? String else { throw ProviderError.malformed }
            try appendVisible(s)
        }
        if let full = message?["content"], !(full is NSNull) {
            guard let s = full as? String else { throw ProviderError.malformed }
            if text.isEmpty && !hidden { try appendVisible(s) }
            else if !text.isEmpty && s.hasPrefix(text) { try appendVisible(String(s.dropFirst(text.count))) }
        }
        if !stream || (message != nil && delta == nil) { complete = true }
    }

    // Only content is eligible. Hold potential split tags until classified.
    private mutating func appendVisible(_ chunk:String) throws {
        carry += chunk
        while let i = carry.firstIndex(of:"<") {
            if !hidden { text += carry[..<i] }
            carry = String(carry[i...])
            let tags = ["<think>","</think>","<reasoning>","</reasoning>","<analysis>","</analysis>"]
            let prefix = carry.prefix(13).lowercased()
            if let tag = tags.first(where:{ prefix.hasPrefix($0) }) {
                hidden = !tag.hasPrefix("</")
                reasoning = true
                carry.removeFirst(tag.count)
            } else if tags.contains(where:{ $0.hasPrefix(prefix) }) { return }
            else { if !hidden { text += "<" }; carry.removeFirst() }
        }
        if !hidden { text += carry }
        carry = ""
        guard text.utf8.count <= 96000 else { throw ProviderError.oversized }
    }

    func answer() throws -> String {
        guard pending.isEmpty else { throw ProviderError.malformed }
        guard complete else { throw ProviderError.incomplete }
        if finish == "length" { throw ProviderError.truncated }
        guard text.nonempty != nil else {
            if events == 0 { throw ProviderError.incomplete }
            throw reasoning ? ProviderError.reasoningOnly : ProviderError.empty
        }
        guard !hidden else { throw ProviderError.incomplete }
        return text
    }
}

struct ConversationContext {
    static func messages(from history:[ChatMessage]) -> [WireMessage] {
        guard let latest = history.last, latest.role == "user", latest.cloudEligible, latest.content.nonempty != nil else { return [] }
        var pending:ChatMessage?
        var result:[WireMessage] = []
        var seen:Set<UUID> = []
        for entry in history.dropLast() {
            guard entry.cloudEligible, entry.destination == latest.destination,
                  entry.content.nonempty != nil else { pending = nil; continue }
            if entry.id == latest.id || !seen.insert(entry.id).inserted { continue }
            if entry.role == "user" { pending = entry; continue }
            if entry.role == "assistant", let user = pending {
                result += [user.wire,entry.wire]
            }
            pending = nil
        }
        return Array(result.suffix(14)) + [latest.wire]
    }
}
