import AppKit
import AVFoundation
import Speech
import Accelerate

protocol LocalWakeDetector { func start(onWake:@escaping @Sendable () -> Void) throws; func stop() }
@MainActor protocol SpeechOutput: AnyObject {
    var playing: Bool { get }
    var finished: (() -> Void)? { get set }
    var pulse: ((Double) -> Void)? { get set }
    func speak(_ text:String)
    func cancel()
}
@MainActor final class AppleOutput: NSObject, SpeechOutput, AVSpeechSynthesizerDelegate {
    var finished: (() -> Void)?
    var pulse: ((Double) -> Void)?
    var playing:Bool { last != nil || neural != nil }
    private var neural:Task<Void,Never>?
    private let playback = NeuralPlayback()
    private(set) var usedNeural = false
    var localOnly = false
    private var unavailableUntil = Date.distantPast
    private var last:ObjectIdentifier?
    // Immutable system voice descriptors. Enumerating the catalog can stall the
    // main thread on the first spoken token, so populate it at launch.
    private final class VoiceList: @unchecked Sendable {
        let entries = AVSpeechSynthesisVoice.speechVoices()
    }
    private nonisolated static let catalog = VoiceList()
    static var voices:[AVSpeechSynthesisVoice] { catalog.entries }
    static func prepare() {
        Task.detached(priority:.utility) { _ = catalog }
    }
    static var irish:[AVSpeechSynthesisVoice] { voices.filter{$0.language == "en-IE"}.sorted { $0.quality.rawValue > $1.quality.rawValue } }
    static var automatic:AVSpeechSynthesisVoice? {
        let enhanced = voices.filter { $0.gender == .female && $0.quality != .default }
        return enhanced.first { $0.language == "en-IE" } ?? enhanced.first { $0.language == "en-GB" }
            ?? irish.first { $0.gender == .female } ?? irish.first ?? AVSpeechSynthesisVoice(language:"en-US")
    }
    static var names:[String] {
        var words = UserDefaults.standard.stringArray(forKey:"speechWords") ?? []
        if let name = Personality().name.nonempty, !words.contains(name) { words.append(name) }
        return words + ["FRIDAY"]
    }
    static var sounds:[String] { names.dropLast() + ["Friday"] }
    // Configure the delegate before handing all synthesis calls to a FIFO.
    // An utterance becomes immutable as soon as it enters the queue.
    private final class Driver: @unchecked Sendable {
        private let queue = DispatchQueue(label:"Friday.appleSpeech",qos:.userInitiated)
        private let synth = AVSpeechSynthesizer()
        init(_ owner:AppleOutput) { synth.delegate = owner }
        private struct Job: @unchecked Sendable { let speech:AVSpeechUtterance }
        func speak(_ u:AVSpeechUtterance) {
            let job = Job(speech:u)
            queue.async { self.synth.speak(job.speech) }
        }
        func stop() { queue.async { self.synth.stopSpeaking(at:.immediate) } }
    }
    private lazy var synthesizer = Driver(self)
    func speak(_ text:String) {
        let d = UserDefaults.standard
        guard !d.bool(forKey:"muted") else { return }
        if playing { cancel() }
        var spoken = text
        for (word,sound) in zip(Self.names,Self.sounds) {
            let replacement = d.string(forKey:"pron."+word) ?? sound
            if !replacement.isEmpty { spoken = spoken.replacingOccurrences(of:"\\b"+NSRegularExpression.escapedPattern(for:word)+"\\b",with:NSRegularExpression.escapedTemplate(for:replacement),options:.regularExpression) }
        }
        usedNeural = false
        let phrase = spoken
        if !localOnly, !spoken.hasTelugu, d.bool(forKey:"elConsent"), d.bool(forKey:"elFree"),
           Date() >= unavailableUntil {
            neural = Task { [weak self] in
                guard let self else { return }
                do {
                    let options = try ElevenOptions()
                    let ms = try await ElevenService.shared.speak(phrase,options:options,
                        volume:Float(d.object(forKey:"volume") as? Double ?? 1)) { [weak self] level in
                            if !Task.isCancelled { self?.pulse?(level) }
                        }
                    guard !Task.isCancelled else { return }
                    d.set("ElevenLabs · first playback \(ms) ms",forKey:"elStatus")
                    neural = nil
                    finished?()
                } catch {
                    guard !Task.isCancelled else { return }
                    let issue = error as? SpeechIssue ?? .network
                    neural = nil
                    unavailableUntil = Date().addingTimeInterval(20)
                    if issue == .interrupted {
                        d.set(issue.rawValue,forKey:"elStatus")
                        finished?()
                    } else {
                        d.set(issue.rawValue+" Using local speech.",forKey:"elStatus")
                        local(phrase)
                    }
                }
            }
        } else { local(phrase) }
    }
    func retryCloud() { unavailableUntil = .distantPast }
    private func local(_ spoken:String) {
        let d = UserDefaults.standard
        if !spoken.hasTelugu, d.bool(forKey:"kokoro"), let peer = d.data(forKey:"speechPeer") {
            let pace = (d.object(forKey:"speed") as? Double ?? 0.48) / 0.49
            neural = Task { [weak self] in
                do {
                    let data = try await LocalSpeech.audio(spoken,pace:pace,peer:peer)
                    try Task.checkCancellation()
                    guard let self else { return }
                    let volume = Float(d.object(forKey:"volume") as? Double ?? 1)
                    try await playback.play(data,volume:volume) { [weak self] value in
                        guard !Task.isCancelled else { return }
                        self?.usedNeural = true
                        self?.pulse?(value)
                    }
                    guard !Task.isCancelled else { return }
                    neural = nil
                    finished?()
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    neural = nil
                    apple(spoken)
                }
            }
        } else { apple(spoken) }
    }
    private func apple(_ spoken:String) {
        let d = UserDefaults.standard
        let u = AVSpeechUtterance(string:spoken)
        let id = d.string(forKey:"voiceID") ?? ""
        let telugu = spoken.hasTelugu ? Self.voices.first{$0.language == "te-IN"} : nil
        u.voice = telugu ?? Self.voices.first{$0.identifier == id} ?? Self.automatic
        u.rate = Float(d.object(forKey:"speed") as? Double ?? 0.48)
        u.pitchMultiplier = Float(d.object(forKey:"pitch") as? Double ?? 1)
        u.volume = Float(d.object(forKey:"volume") as? Double ?? 1)
        last = ObjectIdentifier(u); synthesizer.speak(u)
    }
    func cancel() {
        neural?.cancel()
        neural = nil
        if last != nil { last = nil; synthesizer.stop() }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.last == id { self.last = nil; self.finished?() } }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,willSpeakRangeOfSpeechString range:NSRange,utterance:AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.last == id { self.pulse?(min(1,Double(range.length)/8)) } }
    }
}
@MainActor final class VoiceController: NSObject {
    private var output: any SpeechOutput
    private var waiting:[String] = []
    var playing:Bool { output.playing || !waiting.isEmpty }
    var onEnd:(()->Void)?
    var onTimeout:(()->Void)?
    var onFinal:(()->Void)?
    var captureLimit = 30
    struct Access {
        var speech: @Sendable () async -> SFSpeechRecognizerAuthorizationStatus = { await VoiceController.authorization() }
        var microphone: @Sendable () async -> Bool = { await AVCaptureDevice.requestAccess(for:.audio) }
        var hasInput: @Sendable () -> Bool = { AVCaptureDevice.default(for:.audio)?.isConnected == true }
    }
    private let access:Access
    init(output:any SpeechOutput = AppleOutput(), access:Access = Access()) {
        self.access = access
        self.output = output
        super.init()
        output.finished = { [weak self] in
            guard let self else { return }
            onLevel?(0)
            if !waiting.isEmpty { self.output.speak(waiting.removeFirst()) }
            else { onEnd?() }
        }
        output.pulse = { [weak self] v in self?.onLevel?(v) }
        NotificationCenter.default.addObserver(self,selector:#selector(deviceChanged),name:.AVAudioEngineConfigurationChange,object:engine)
    }
    @objc nonisolated private func deviceChanged() {
        Task { @MainActor [weak self] in self?.handleChange() }
    }
    private func handleChange() {
        guard request != nil || playing else { return }
        stop(); onError?("Audio device changed. Start again when ready.")
    }

    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var hasTap = false
    private var recognitionID = UUID()
    private var timeout: Task<Void, Never>?
    var onLevel: ((Double) -> Void)?
    var onTranscript: ((String) -> Void)?
    var onState: ((AssistantState) -> Void)?
    var onError: ((String) -> Void)?
    var allowRemote = false

    static var permissionSummary:String {
        func name(_ n:Int) -> String { ["Not requested","Restricted","Denied","Granted"][min(3,max(0,n))] }
        return "Speech · "+(SFSpeechRecognizer.authorizationStatus() == .denied ? "Denied" : SFSpeechRecognizer.authorizationStatus() == .restricted ? "Restricted" : SFSpeechRecognizer.authorizationStatus() == .authorized ? "Granted" : "Not requested")+"   Microphone · "+name(AVCaptureDevice.authorizationStatus(for:.audio).rawValue)
    }
    // TCC can deliver even an already-decided result on a background queue.
    // Only the waiting task resumes on MainActor. Never isolate the callback.
    nonisolated static func authorization(
        request: @Sendable (@escaping @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void) -> Void = {
            SFSpeechRecognizer.requestAuthorization($0)
        }
    ) async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            request { @Sendable status in continuation.resume(returning:status) }
        }
    }
    static func requestPermissions() async -> String {
        let permission = await authorization()
        if permission == .authorized && !UserDefaults.standard.bool(forKey:"disableMic") {
            _ = await AVCaptureDevice.requestAccess(for:.audio)
        }
        return permissionSummary + ". To change a denial, open System Settings → Privacy & Security."
    }
    #if SESSION_CHECK
    var syntheticCapture = false
    #endif
    func start() async {
        guard !Task.isCancelled else { return }
        stop()
        #if SESSION_CHECK
        if syntheticCapture { onState?(.listening); return }
        #endif
        let sessionID = recognitionID
        let auth = await access.speech()
        guard !Task.isCancelled, recognitionID == sessionID else { return }
        guard auth == .authorized else { onError?("Speech recognition permission is denied. Enable FRIDAY in System Settings → Privacy & Security → Speech Recognition, or type instead."); return }
        let mic = await access.microphone()
        guard !Task.isCancelled, recognitionID == sessionID else { return }
        guard mic else { onError?("Microphone permission is denied. Enable FRIDAY in System Settings → Privacy & Security → Microphone, or type instead."); return }
        guard access.hasInput() else { onError?("No microphone is connected. Select an input in System Settings → Sound, then try again."); return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier:UserDefaults.standard.string(forKey:"recognitionLocale") == "te-IN" ? "te-IN":"en-US")), recognizer.isAvailable else { onError?("Speech recognition is unavailable. Use text input."); return }
        guard recognizer.supportsOnDeviceRecognition || allowRemote else { onError?("On-device recognition for this language is unavailable. To use Apple’s remote recognition, explicitly enable it in Settings. Audio may then be sent to Apple."); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let hardware = input.inputFormat(forBus:0)
        guard !hasTap, hardware.sampleRate > 0, hardware.channelCount > 0,
              format.sampleRate > 0, format.channelCount > 0 else {
            onError?("Microphone input is unavailable. Check Sound → Input and try again.")
            return
        }
        self.request = request
        input.installTap(onBus:0,bufferSize:1024,format:format,block:tap(request,sessionID))
        hasTap = true
        recognition = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, self.request != nil, self.recognitionID == sessionID else { return }
                if let text { self.onTranscript?(text) }
                if final || failed { self.stopListening(); self.onState?(.idle); if final && !failed { self.onFinal?() } else if failed { self.onError?("Speech recognition stopped. Review the transcript or type your request.") } }
            }
        }
        do {
            engine.prepare(); try engine.start(); onState?(.listening)
            refreshTimeout()
        } catch { stopListening(); onError?("Microphone could not start. Check the selected input device.") }
    }
    func refreshTimeout() {
        guard request != nil else { return }
        timeout?.cancel()
        let id = recognitionID, limit = captureLimit
        timeout = Task { [weak self] in
            try? await Task.sleep(for:.seconds(limit))
            guard !Task.isCancelled, let self, recognitionID == id else { return }
            stopListening()
            onState?(.idle)
            onTimeout?()
        }
    }
    // Audio engine taps run on a real-time thread, outside MainActor.
    nonisolated private func tap(_ request:SFSpeechAudioBufferRecognitionRequest,_ sessionID:UUID) -> AVAudioNodeTapBlock {
        return { [weak self] buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var rms: Float = 0
            vDSP_rmsqv(samples,1,&rms,vDSP_Length(buffer.frameLength))
            let value = min(1,Double(rms)*8)
            Task { @MainActor in if self?.recognitionID == sessionID { self?.onLevel?(value) } }
        }
    }
    func stopListening() {
        recognitionID = UUID()
        onLevel?(0); timeout?.cancel(); timeout = nil
        if engine.isRunning { engine.stop() }
        if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
        request?.endAudio(); request = nil
        recognition?.cancel(); recognition = nil
    }
    func speak(_ text:String) {
        guard !UserDefaults.standard.bool(forKey:"muted") else { return }
        stopListening()
        onState?(.speaking)
        output.speak(text)
    }
    func enqueue(_ text:String) {
        if playing { waiting.append(text) } else { speak(text) }
    }
    func testVoice() {
        (output as? AppleOutput)?.retryCloud()
        speak(ElevenOptions.sample)
    }
    func stop() { waiting.removeAll(); stopListening(); output.cancel(); onState?(.idle) }
}

import CryptoKit

/// Pair the helper's public key. Only the local helper can open the request.
/// Each utterance gets a fresh key, including after cancellation.
enum LocalSpeech {
    private final class DirectOnly:NSObject,URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) {
            completionHandler(nil)
        }
    }
    private static let client:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 5
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration:config,delegate:DirectOnly(),delegateQueue:nil)
    }()
    static func audio(_ text:String,pace:Double,peer:Data) async throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation:peer)
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with:pub)
        let key = shared.hkdfDerivedSymmetricKey(using:SHA256.self,salt:Data("FridayVoice".utf8),sharedInfo:Data("v1".utf8),outputByteCount:32)
        let payload = try JSONSerialization.data(withJSONObject:[text,pace] as [Any])
        let sealed = try AES.GCM.seal(payload,using:key,authenticating:Data("text".utf8))
        var request = URLRequest(url:URL(string:"http://127.0.0.1:18746/voice")!)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        request.httpBody = ephemeral.publicKey.rawRepresentation + sealed.combined!
        let (bytes,response) = try await client.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.count < 4_000_000 else { throw URLError(.badServerResponse) }
        return try AES.GCM.open(AES.GCM.SealedBox(combined:bytes),using:key,authenticating:Data("audio".utf8))
    }
}

/// Audio device startup can block for hundreds of milliseconds. Keep all
/// AVAudioPlayer calls on this actor, including cancellation and teardown.
private actor NeuralPlayback {
    private var current:AVAudioPlayer?
    func play(_ data:Data,volume:Float,pulse:@MainActor @Sendable (Double)->Void) async throws {
        try Task.checkCancellation()
        current?.stop()
        let sound = try AVAudioPlayer(data:data)
        current = sound
        defer {
            sound.stop()
            if current === sound { current = nil }
        }
        sound.isMeteringEnabled = true
        sound.volume = volume
        guard sound.prepareToPlay() else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
        guard sound.play() else { throw URLError(.cannotDecodeContentData) }
        while sound.isPlaying {
            try Task.checkCancellation()
            sound.updateMeters()
            await pulse(max(0,min(1,Double(sound.averagePower(forChannel:0)+48)/48)))
            try await Task.sleep(for:.milliseconds(55))
        }
    }
}

// HTTPS is restricted to ElevenLabs. No provider URLs, prompts, keys or response
// bodies are included in diagnostics. Costs are reserved before posting audio.
enum SpeechIssue:String, Error {
    case disabled = "Cloud speech is off."
    case key = "Save an ElevenLabs key in Voice Studio."
    case access = "Check the API key and its user, voice, model and speech permissions."
    case invalidKey = "ElevenLabs rejected the API key."
    case userRead = "Cannot verify free access. Enable User read permission on the ElevenLabs key."
    case voiceRead = "Cannot check voice. Enable Voices read permission and verify voice access."
    case modelsRead = "Cannot check model. Enable Models read permission."
    case synthesis = "Speech blocked. Check Text to Speech access and free API eligibility."
    case blocked = "ElevenLabs restricted this account. Check free-tier eligibility."
    case tier = "A free account with overages disabled could not be verified."
    case voice = "Voice unavailable for this account. Check the voice ID."
    case model = "Selected model unavailable for speech."
    case quota = "Speech limit reached. Check the daily cap and free credits."
    case network = "ElevenLabs unavailable."
    case interrupted = "Audio stream interrupted. See the complete answer in chat."
}

struct ElevenOptions:Sendable {
    static let flash = "eleven_flash_v2_5", multi = "eleven_multilingual_v2"
    static let sample = "Good morning. I'm Friday. What shall we work on today?"
    let id:String, model:String
    let settings:[String:Double]
    init(_ d:UserDefaults = .standard, model override:String? = nil) throws {
        guard d.bool(forKey:"elConsent"), d.bool(forKey:"elFree") else { throw SpeechIssue.disabled }
        id = d.string(forKey:"elVoice") ?? ""
        guard id.range(of:"^[A-Za-z0-9_-]{1,80}$",options:.regularExpression) != nil else { throw SpeechIssue.voice }
        model = override ?? d.string(forKey:"elModel") ?? Self.flash
        guard [Self.flash,Self.multi].contains(model) else { throw SpeechIssue.model }
        func value(_ key:String,_ base:Double)->Double { d.object(forKey:key) as? Double ?? base }
        settings = d.bool(forKey:"elCustom") ? [
            "stability":value("elStability",0.5),"similarity_boost":value("elSimilarity",0.75),
            "style":value("elStyle",0),"speed":value("elSpeed",1)] : [:]
    }
    func payload(_ text:String,style:Bool) throws -> Data {
        var body:[String:Any] = ["text":text,"model_id":model]
        if !settings.isEmpty {
            var controls = settings
            if !style { controls.removeValue(forKey:"style") }
            body["voice_settings"] = controls
        }
        return try JSONSerialization.data(withJSONObject:body)
    }
}

actor ElevenService {
    static let shared = ElevenService()
    private final class NoRedirect:NSObject,URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) {
            completionHandler(nil)
        }
    }
    private let client:URLSession
    init(configuration:URLSessionConfiguration = .ephemeral) {
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 9
        configuration.timeoutIntervalForResource = 45
        client = URLSession(configuration:configuration,delegate:NoRedirect(),delegateQueue:nil)
    }
    private struct Plan:Decodable {
        let tier:String, status:String, character_count:Int, character_limit:Int
        let can_extend_character_limit:Bool, allowed_to_extend_character_limit:Bool
        let max_credit_limit_extension:Int?
        func check(_ amount:Int) throws {
            guard tier == "free", ["free","active"].contains(status), !can_extend_character_limit,
                  !allowed_to_extend_character_limit, (max_credit_limit_extension ?? 0) == 0 else { throw SpeechIssue.tier }
            guard character_count >= 0, character_limit >= character_count,
                  amount <= character_limit-character_count else { throw SpeechIssue.quota }
        }
    }
    private struct Voice:Decodable { let voice_id:String; let available_for_tiers:[String]? }
    private struct Model:Decodable { let model_id:String; let can_do_text_to_speech:Bool?; let can_use_style:Bool? }
    private var validated:(id:String,model:String,hash:SHA256.Digest,style:Bool,until:Date)?
    private func check(_ response:URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401,403: throw SpeechIssue.synthesis
        case 402,429: throw SpeechIssue.quota
        case 404: throw SpeechIssue.voice
        default: throw SpeechIssue.network
        }
    }
    private func request(_ path:String,_ key:String) throws -> URLRequest {
        try Task.checkCancellation()
        guard !key.isEmpty else { throw SpeechIssue.key }
        var r = URLRequest(url:URL(string:"https://api.elevenlabs.io/v1/"+path)!)
        r.setValue(key,forHTTPHeaderField:"xi-api-key")
        return r
    }
    private func read<T:Decodable>(_ path:String,_ key:String) async throws -> T {
        let (data,response) = try await client.data(for:request(path,key))
        if let status = (response as? HTTPURLResponse)?.statusCode, [401,403].contains(status) {
            let body = try? JSONSerialization.jsonObject(with:data) as? [String:Any]
            let detail = body?["detail"] as? [String:Any]
            switch detail?["status"] as? String {
            case "invalid_api_key","invalid_authorization_header": throw SpeechIssue.invalidKey
            case "quota_exceeded": throw SpeechIssue.quota
            case "detected_unusual_activity","free_tier_disabled": throw SpeechIssue.blocked
            default: throw path == "user/subscription" ? SpeechIssue.userRead : path == "models" ? SpeechIssue.modelsRead : SpeechIssue.voiceRead
            }
        }
        try check(response)
        return try JSONDecoder().decode(T.self,from:data)
    }
    private func capability(_ options:ElevenOptions,_ key:String) async throws -> Bool {
        let hash = SHA256.hash(data:Data(key.utf8))
        if let v = validated, v.id == options.id, v.model == options.model, v.hash == hash, v.until > Date() { return v.style }
        async let modelList:[Model] = read("models",key)
        let voice:Voice = try await read("voices/"+options.id,key)
        let tiers = voice.available_for_tiers ?? []
        guard voice.voice_id == options.id, tiers.isEmpty || tiers.contains("free") else { throw SpeechIssue.voice }
        let models = try await modelList
        guard let entry = models.first(where:{$0.model_id == options.model}), entry.can_do_text_to_speech == true else { throw SpeechIssue.model }
        let style = entry.can_use_style == true
        validated = (options.id,options.model,hash,style,Date().addingTimeInterval(120))
        return style
    }
    static func today() -> Int { Int(Date().timeIntervalSince1970/86400) }
    static func used(_ d:UserDefaults) -> Int { d.integer(forKey:"elDay") == today() ? max(0,d.integer(forKey:"elUsed")) : 0 }
    static func allowed(_ d:UserDefaults,_ amount:Int) throws {
        guard d.bool(forKey:"elConsent"), d.bool(forKey:"elFree") else { throw SpeechIssue.disabled }
        let cap = min(10000,d.object(forKey:"elLimit") as? Int ?? 1000)
        guard amount > 0, cap >= amount, used(d) <= cap-amount else { throw SpeechIssue.quota }
    }
    func speak(_ text:String,options:ElevenOptions,volume:Float,
               pulse:@MainActor @Sendable (Double)->Void) async throws -> Int {
        try Self.allowed(.standard,text.unicodeScalars.count)
        guard let key = try? KeychainStore.read(account:"ElevenLabs.TTS"), !key.isEmpty else { throw SpeechIssue.key }
        return try await stream(text,options:options,key:key,volume:volume,pulse:pulse)
    }
    func stream(_ text:String,options:ElevenOptions,key:String,volume:Float,
                pulse:@MainActor @Sendable (Double)->Void) async throws -> Int {
        let d = UserDefaults.standard
        let cost = text.unicodeScalars.count
        try Self.allowed(d,cost)
        let start = ContinuousClock.now
        async let capability = capability(options,key)
        let plan:Plan = try await read("user/subscription",key)
        try plan.check(cost)
        let style = try await capability
        var r = try request("text-to-speech/"+options.id+"/stream?output_format=pcm_24000",key)
        r.httpMethod = "POST"
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        r.httpBody = try options.payload(text,style:style)
        try Self.allowed(d,cost)
        let total = Self.used(d)+cost
        d.set(total,forKey:"elUsed")
        d.set(Self.today(),forKey:"elDay")
        let (bytes,response) = try await client.bytes(for:r)
        try check(response)
        guard !((response.mimeType ?? "").contains("json")) else { throw SpeechIssue.network }
        return try await Self.play(bytes,volume:volume,start:start,pulse:pulse)
    }
    // 24 kHz, signed little-endian mono PCM. Decode and enqueue ~100 ms at a
    // time, without waiting for the response or writing an audio file.
    private nonisolated static func play(_ bytes:URLSession.AsyncBytes,volume:Float,start:ContinuousClock.Instant,
                                         pulse:@MainActor @Sendable (Double)->Void) async throws -> Int {
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
        engine.attach(player)
        engine.connect(player,to:engine.mainMixerNode,format:format)
        player.volume = volume
        var first:Int?
        var chunk = [UInt8]()
        let (finished,continuation) = AsyncStream<Int>.makeStream()
        defer { player.stop(); engine.stop(); continuation.finish() }
        var queued = 0
        func enqueue() throws -> Double {
            try Task.checkCancellation()
            let count = chunk.count/2
            guard count > 0, let pcm = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)),
                  let channel = pcm.floatChannelData?[0] else { throw SpeechIssue.network }
            pcm.frameLength = AVAudioFrameCount(count)
            var peak:Float = 0
            for i in 0..<count {
                let sample = Float(Int16(bitPattern:UInt16(chunk[2*i]) | UInt16(chunk[2*i+1]) << 8))/32768
                channel[i] = sample
                peak = max(peak,abs(sample))
            }
            chunk.removeAll(keepingCapacity:true)
            if first == nil { try engine.start() }
            queued += 1
            let index = queued
            player.scheduleBuffer(pcm,completionCallbackType:.dataPlayedBack) { @Sendable _ in continuation.yield(index) }
            if first == nil {
                player.play()
                let elapsed = start.duration(to:.now).components
                first = Int(elapsed.seconds)*1000+Int(elapsed.attoseconds/1_000_000_000_000_000)
            }
            return Double(peak)
        }
        do {
            for try await byte in bytes {
                chunk.append(byte)
                if chunk.count == 4800 {
                    guard queued < 1800 else { throw SpeechIssue.network }
                    let level = try enqueue()
                    await pulse(level)
                }
            }
            if !chunk.isEmpty { _ = try enqueue() }
            guard let first else { throw SpeechIssue.network }
            let deadline = Task { [queued, continuation] in
                do { try await Task.sleep(for:.seconds(Double(queued)/10 + 3)) }
                catch { return }
                continuation.finish()
            }
            defer { deadline.cancel() }
            var drained = false
            for await n in finished {
                if n == queued { drained = true; break }
            }
            guard drained else { throw SpeechIssue.interrupted }
            try Task.checkCancellation()
            return first
        } catch {
            if first != nil { throw SpeechIssue.interrupted }
            throw error
        }
    }
}
