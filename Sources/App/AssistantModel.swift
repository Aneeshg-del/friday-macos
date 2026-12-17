import SwiftUI
import Network

enum AssistantState: String, CaseIterable {
    case idle = "Ready", listening = "Listening", thinking = "Thinking", executing = "Executing", speaking = "Speaking", success = "Complete", cancelled = "Cancelled", error = "Needs attention", offline = "Offline"
}
@MainActor final class ReplyStream: ObservableObject {
    @Published var text = ""
}
@MainActor final class AssistantModel: ObservableObject {
    let meter = Meter()
    private let preview:Bool
    @Published var orbVisible = false
    @Published var session = false
    @Published var connection = "Not tested"
    @Published var preparing = false
    var presentChat: (() -> Void)?
    var ambient: (() -> Void)?
    private var quiet:Task<Void,Never>?
    private var resume:Task<Void,Never>?
    private var spoken = SpokenTurn()
    private var handsFree = false
    private var lastActivity = ContinuousClock.now
    private var noise:Double = 0.04
    private var turnStart = Date()
    private var transcript = ""
    private var duration:Int { max(10,UserDefaults.standard.integer(forKey:"sessionSeconds")) }
    var profile:Personality { Personality() }
    var recent:[String] { messages.suffix(22).filter{$0.role == "assistant"}.map(\.content) }
    private var localEndpoint:Bool { UserDefaults.standard.string(forKey:"provider") == ProviderKind.ollama.rawValue }
    var working:Bool { busy || voice.playing || preparing || session && state != .listening }
    func beginSession(automatic:Bool = true) { guard pending == nil, input.nonempty == nil else { notice = "Finish the current message first."; presentChat?(); return }; interrupt(); handsFree = automatic; session = true; listen() }
    func listen() {
        guard !Task.isCancelled else { return }
        guard !busy, !voice.playing, !preparing, pending == nil else { return }
        if input.nonempty != nil { session = false; presentChat?(); return }
        noise = 0.04; lastActivity = .now
        transcript = ""; notice = ""; preparing = true
        guard !UserDefaults.standard.bool(forKey:"disableMic") else { preparing = false; session = false; state = .idle; notice = "Microphone disabled in Privacy."; presentChat?(); return }
        voice.allowRemote = UserDefaults.standard.bool(forKey:"remoteSpeech")
        voice.captureLimit = session ? duration : 30
        voiceStart = Task {
            await voice.start()
            if !Task.isCancelled { preparing = false }
        }
    }
    private func heard(_ text:String) {
        guard state == .listening, !voice.playing else { return }
        guard text != transcript else { return }
        transcript = text; input = text
        lastActivity = .now
        voice.refreshTimeout()
        quiet?.cancel()
        if session && text.nonempty != nil {
            quiet = Task {
                let delay = UserDefaults.standard.object(forKey:"speechPause") as? Double ?? 1.35
                let interval = Duration.seconds(ConversationTiming.pause(text,base:delay))
                let turn = generation
                while !Task.isCancelled && state == .listening && turn == generation {
                    let remaining = interval - lastActivity.duration(to:.now)
                    if remaining <= .zero { finishCapture(); return }
                    try? await Task.sleep(for:remaining)
                }
            }
        }
    }
    private func finishCapture() {
        quiet?.cancel(); voice.stopListening(); state = .idle
        if transcript.nonempty == nil { session = false; ambient?(); return }
        if session && handsFree && input == transcript {
            if ConversationTiming.ending(profile.localInput(transcript)) { input = ""; interrupt(); return }
            submit()
        }
        else { session = false; presentChat?() }
    }
    private func followUp() {
        guard session else { return }
        resume?.cancel()
        let ended = Date(), turn = generation
        resume = Task {
            try? await Task.sleep(for:.milliseconds(550))
            if turn == generation && InteractionPolicy.resume(session:session,speaking:voice.playing,busy:busy,interrupted:Task.isCancelled,elapsed:Date().timeIntervalSince(ended),timeout:Double(duration)) { listen() }
        }
    }
    private func speakProgress(_ text:String, final:Bool = false) {
        guard !muted else { return }
        for phrase in spoken.take(text,final:final) { voice.enqueue(phrase) }
    }
    func localReply(_ text:String) -> String? {
        let t = profile.localInput(text).lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"!?. "))
        if ["నమస్తే","హాయ్","హలో","namaskaram","హాయ్ friday"].contains(t) {
            let title = profile.address(personal:true,recent:recent).map { ", "+$0 } ?? ""
            return recent.last?.hasTelugu == true ? "చెప్పండి, ఏం చేద్దాం?" : "నమస్తే"+title+"! ఎలా ఉన్నారు?"
        }
        if ["ఎలా ఉన్నావు","ఎలా ఉన్నారు","ela unnav","ela unnaru"].contains(t) {
            return t.hasTelugu ? "నేను సిద్ధంగా ఉన్నాను. మీరు ఎలా ఉన్నారు?" : "Ready when you are. Meeru ela unnaru?"
        }
        if t == "how are you" {
            if profile.sass >= 6 && profile.professionalism < 10 && recent.isEmpty {
                return "In good form, even without coffee. How are you?"
            }
            return profile.warmth >= 6 ? "I’m here with you. How’s your day going?" : "Ready to help."
        }
        if ["hi","hello","hey","hey friday","hello "+profile.assistant.lowercased(),"hi "+profile.assistant.lowercased(),"good morning","good evening","good afternoon"].contains(t) {
            if messages.isEmpty { return greeting }
            let question = profile.warmth >= 6 ? "What’s on your mind?" : "How can I help?"
            return recent.last == question ? "I’m listening." : question
        }
        if ["are you there","status","are you online","who are you"].contains(t) {
            return "I’m here. Local commands are ready. " + (online ? (connection == "Not tested" ? "Cloud access hasn’t been tested." : connection) : "You’re offline.")
        }
        return nil
    }
    private var reset: Task<Void,Never>?
    @Published var state: AssistantState = .idle {
        didSet {
            reset?.cancel()
            if state == .success || state == .cancelled || state == .error {
                reset = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1.7))
                    guard !Task.isCancelled, let self else { return }
                    self.state = online ? .idle : .offline
                }
            }
        }
    }
    @Published var messages: [ChatMessage] = []
    let stream = ReplyStream()
    var partial:String {
        get { stream.text }
        set { if newValue != stream.text { stream.text = newValue } }
    }
    @Published var input = ""
    @Published var notice = ""
    @Published var pending: LocalCommand?
    @Published var busy = false
    @Published var online = true
    @Published var visible = true
    static func height(_ count:Int) -> CGFloat { count == 0 ? 430 : CGFloat(340+min(4,count)*65) }
    var panelHeight:CGFloat { Self.height(messages.count) }
    @Published var muted = UserDefaults.standard.bool(forKey: "muted") { didSet { UserDefaults.standard.set(muted, forKey: "muted"); if muted { interrupt() } } }
    let voice:VoiceController
    private var history: HistoryStore?
    private var writes:Task<Void,Never>?
    private func persist(_ message:ChatMessage?) {
        guard !preview, message == nil || !UserDefaults.standard.bool(forKey:"noHistory") else { return }
        let previous = writes
        writes = Task {
            await previous?.value
            do {
                guard let history else { throw StoreError.database }
                if let message { try await history.add(message) }
                else { try await history.clear(); notice = "Local conversation history deleted." }
            } catch { notice = error.localizedDescription }
        }
    }
    private var operation: Task<Void, Never>?
    private var voiceStart: Task<Void, Never>?
    private var generation = UUID()
    private let monitor = NWPathMonitor()
    @Published var previewState: AssistantState?
    init(preview: Bool = false, voice:VoiceController = VoiceController()) {
        self.preview = preview
        self.voice = voice
        if !preview { writes = Task {
            do {
                let db = try await Task.detached { try HistoryStore() }.value
                history = db
                guard !UserDefaults.standard.bool(forKey:"noHistory") else { return }
                let old = try await db.load()
                if !discardLoaded { messages = Array((old+messages).suffix(200)) }
            } catch { notice = error.localizedDescription }
        }
        }
        voice.onLevel = { [weak self] value in
            guard let self else { return }
            if state == .listening && session {
                if value > max(0.12,noise*2.4) { lastActivity = .now }
                noise = noise*0.94 + value*0.06
            }
            if abs(meter.value-value) > 0.025 || (value == 0 && meter.value != 0) { meter.value = value }
        }
        voice.onTimeout = { [weak self] in self?.session = false; self?.finishCapture() }
        voice.onFinal = { [weak self] in self?.finishCapture() }
        voice.onEnd = { [weak self] in
            guard let self,state == .speaking else { return }
            state = busy ? .thinking : .success
            if !busy { followUp() }
        }
        voice.onTranscript = { [weak self] text in self?.heard(text) }
        voice.onState = { [weak self] state in if state != .success || self?.state == .speaking { self?.state = state } }
        voice.onError = { [weak self] text in self?.interrupt(); self?.notice = text; self?.state = .idle; self?.presentChat?() }
        if preview { return }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in guard self?.online != online else { return }; self?.online = online; if self?.busy == false && self?.state != .listening && self?.state != .speaking { self?.state = online ? .idle : .offline } }
        }
        monitor.start(queue: DispatchQueue(label: "local.friday.network"))
    }
    var greeting:String { profile.greeting(recent:recent) }
    func append(_ role: String, _ text: String, cloud: Bool = false) {
        let destination = ProviderKind(rawValue:UserDefaults.standard.string(forKey:"provider") ?? "") ?? .nvidia
        let message = ChatMessage(role:role,content:text,cloudEligible:cloud,destination:cloud ? destination : nil)
        messages.append(message)
        if messages.count > 200 { messages.removeFirst(messages.count - 200) }
        persist(message)
    }
    func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if CommandRouter.route(profile.localInput(text)) == .local(.cancel) { input = ""; stopPressed(); return }
        guard !text.isEmpty, !busy, pending == nil else { return }
        guard text.count <= 8000 else { notice = "Please keep each message under 8,000 characters."; return }
        quiet?.cancel(); resume?.cancel(); spoken = SpokenTurn(); voiceStart?.cancel(); preparing = false; voice.stop(); input = ""; notice = ""
        if let reply = localReply(text) { append("user",text); answer(reply); return }
        let route = CommandRouter.route(profile.localInput(text))
        let cloud = route == .conversation && (online || localEndpoint) && UserDefaults.standard.bool(forKey:"freeAccess") && UserDefaults.standard.bool(forKey:"cloudConsent")
        append("user", text, cloud: cloud)
        switch route {
        case .blocked: session = false; state = .error; append("assistant","I can’t perform that request. Try ‘help’ for supported commands.")
        case .local(let command):
            if case .shortcut(let alias) = command, UserDefaults.standard.string(forKey:"shortcut."+alias) == nil {
                session = false; append("assistant","Add that exact shortcut name under Settings → General first."); return
            }
            if command.needsConfirmation { state = .idle; pending = command; session = false; presentChat?() } else { runLocal(command) }
        case .conversation: runCloud()
        }
    }
    func answer(_ text: String, cloud: Bool = false) {
        append("assistant", text, cloud: cloud)
        state = online ? .success : .offline
        speakProgress(text,final:true)
        if voice.playing { state = .speaking } else { followUp() }
    }
    func runLocal(_ command: LocalCommand) {
        busy = true; state = .executing
        operation = Task {
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { busy = false } }
            await Task.yield()
            guard !Task.isCancelled else { return }
            do { let response = try await LocalActions().execute(command); guard !Task.isCancelled else { return }; answer(profile.acknowledged(response,recent:recent)) }
            catch { guard !Task.isCancelled else { return }; session = false; notice = error.localizedDescription; state = .error; append("assistant", error.localizedDescription) }
        }
    }
    func confirm() { guard let command = pending else { return }; pending = nil; runLocal(command) }
    func cancelPending() { pending = nil; append("assistant","Cancelled. No change made."); state = .cancelled }
    func runCloud() {
        guard online || localEndpoint else { session = false; state = .offline; append("assistant","You’re offline. Local commands are still available."); return }
        guard UserDefaults.standard.bool(forKey: "cloudConsent"), UserDefaults.standard.bool(forKey:"freeAccess") else { session = false; state = .error; append("assistant","Cloud chat is off. In Settings, confirm free access and enable cloud chat. Local commands work without it."); return }
        busy = true; state = .thinking
        let token = UUID(); generation = token
        operation = Task {
            defer { if generation == token { busy = false; partial = "" } }
            do {
                let kind = ProviderKind(rawValue: UserDefaults.standard.string(forKey: "provider") ?? "") ?? .nvidia
                let endpoint = try kind.base().absoluteString
                let key = try await Task.detached { try KeychainStore.read(kind) }.value
                try Task.checkCancellation()
                let model = UserDefaults.standard.string(forKey: "model.\(kind.rawValue)") ?? kind.defaultModel
                let system = WireMessage(role:"system",content:profile.prompt(recent:recent))
                turnStart = Date()
                let context = ConversationContext.messages(from: kind == .compatible ? Array(messages.suffix(1)) : messages)
                let response = try await CloudProvider(kind: kind, model: model, key: key, baseOverride:endpoint).streamed(messages:[system]+context,allowFreeRetry:UserDefaults.standard.bool(forKey:"freeAccess")) { [weak self] text in
                    guard let self, generation == token else { return }
                    if partial.isEmpty && !text.isEmpty { connection = "First token · " + String(Int(Date().timeIntervalSince(turnStart)*1000)) + " ms" }
                    partial = text
                    speakProgress(text)
                }
                guard !Task.isCancelled, generation == token, UserDefaults.standard.bool(forKey:"cloudConsent") else { return }
                if connection.hasPrefix("First token") { connection = "Connected · "+connection }
                answer(response, cloud: true)
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                session = false; voice.stop()
                notice = (error as? URLError)?.code == .timedOut ? "Cloud request timed out. Local commands remain available." : (error as? ProviderError)?.localizedDescription ?? "Cloud request failed. Check your connection and provider settings."
                connection = notice; state = .error; append("assistant", notice)
            }
        }
    }
    func drain() async { await writes?.value }
    func stopPressed() { interrupt(); pending = nil; state = .cancelled }
    func interrupt() {
        session = false; preparing = false; quiet?.cancel(); resume?.cancel(); partial = ""; generation = UUID(); operation?.cancel(); operation = nil; voiceStart?.cancel(); voiceStart = nil; voice.stop(); busy = false; state = online ? .idle : .offline
    }
    func toggleListening() {
        if state == .listening { finishCapture(); return }
        if session && handsFree && (voice.playing || busy) {
            interrupt()
            session = true
            followUp()
            return
        }
        if working { stopPressed(); return }
        listen()
    }
    private var discardLoaded = false
    func changeRetention() {
        stopPressed(); discardLoaded = true; messages = []; input = ""
    }
    func clearHistory() {
        interrupt(); pending = nil
        discardLoaded = true; messages = []; notice = "Clearing history…"; persist(nil)
    }
}

@MainActor final class Meter:ObservableObject { @Published var value = 0.0 }
