import Foundation

enum ProviderKind: String, CaseIterable, Codable, Sendable { case nvidia = "NVIDIA", openRouter = "OpenRouter"
    case compatible = "OpenAI compatible", ollama = "Ollama"
    var defaultModel:String {
        switch self {
        case .nvidia: "nvidia/nemotron-3-nano-30b-a3b"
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
    var errorDescription: String? { switch self {
    case .endpoint: "Use an HTTPS base URL ending in /v1 without credentials, query or fragment."
    case .model: "Choose an available model in Settings → Advanced."
    case .missingKey: "No API key saved. Local commands still work. Add a free-tier key in Settings."
    case .paidModel: "OpenRouter is restricted to openrouter/free or models ending in :free."
    case .http(let code): code == 404 ? "Model or endpoint unavailable. Check Advanced." : code == 429 ? "Provider rate limit reached. Try later; local commands still work." : code == 401 || code == 403 ? "Provider rejected the credential or access. Check Settings." : "Provider unavailable (HTTP \(code)). Try later."
    case .empty: "The provider returned no answer."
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
        struct Body: Encodable { let model: String; let messages: [WireMessage]; let max_tokens = 1024; let stream: Bool; let chat_template_kwargs: [String: Bool]? }
        request.httpBody = try JSONEncoder().encode(Body(model: model, messages: messages, stream: streaming, chat_template_kwargs: kind == .nvidia && model == kind.defaultModel ? ["enable_thinking": false] : nil))
        return request
    }
    func reply(messages: [WireMessage]) async throws -> String {
        let (data, response) = try await session.data(for: request(messages: messages))
        guard let http = response as? HTTPURLResponse else { throw ProviderError.empty }
        guard (200...299).contains(http.statusCode) else { throw ProviderError.http(http.statusCode) }
        struct Response: Decodable { struct Choice: Decodable { struct Message: Decodable { let content: String? }; let message: Message }; let choices: [Choice] }
        let content = try JSONDecoder().decode(Response.self, from: data).choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let content, !content.isEmpty else { throw ProviderError.empty }
        return String(content.prefix(24000))
    }
}
struct ConversationContext {
    static func messages(from history: [ChatMessage]) -> [WireMessage] {
        var result: [WireMessage] = []
        for message in history where message.cloudEligible && ["user", "assistant"].contains(message.role) {
            // An interrupted/failed turn may leave two user messages. Keep the latest.
            if result.last?.role == message.role { result.removeLast() }
            result.append(message.wire)
        }
        result = Array(result.suffix(16))
        if result.first?.role == "assistant" { result.removeFirst() }
        return result
    }
}

extension CloudProvider {
    func streamed(messages:[WireMessage], update:@MainActor @Sendable (String)->Void) async throws -> String {
        try Task.checkCancellation()
        let (bytes,response) = try await session.bytes(for:request(messages:messages,streaming:true))
        guard let http = response as? HTTPURLResponse else { throw ProviderError.empty }
        guard http.statusCode == 200 else { throw ProviderError.http(http.statusCode) }
        var result = ""
        var last = Date.distantPast
        var complete = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in:.whitespaces)
            if data == "[DONE]" { complete = true; break }
            struct Chunk: Decodable {
                struct Choice: Decodable {
                    struct Delta: Decodable { let content: String? }
                    let delta: Delta
                    let finish_reason: String?
                }
                let choices: [Choice]
            }
            let chunk = try JSONDecoder().decode(Chunk.self,from:Data(data.utf8))
            guard let first = chunk.choices.first else { continue }
            if let reason = first.finish_reason {
                guard reason == "stop" else { throw ProviderError.empty }
                complete = true
            }
            result += first.delta.content ?? ""
            guard result.utf8.count <= 96000 else { throw ProviderError.empty }
            if !result.isEmpty && Date().timeIntervalSince(last) > 0.08 {
                await update(result)
                last = Date()
            }
        }
        try Task.checkCancellation()
        guard complete, !result.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw ProviderError.empty }
        return result
    }
}
