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
    var playing:Bool { output.playing }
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
        output.finished = { [weak self] in self?.onLevel?(0); self?.onEnd?() }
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
    func start() async {
        guard !Task.isCancelled else { return }
        stop()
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
            let limit = captureLimit
            timeout = Task { [weak self] in try? await Task.sleep(for: .seconds(limit)); guard !Task.isCancelled, self?.recognitionID == sessionID else { return }; self?.stopListening(); self?.onState?(.idle); self?.onTimeout?() }
        } catch { stopListening(); onError?("Microphone could not start. Check the selected input device.") }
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
    func stop() { stopListening(); output.cancel(); onState?(.idle) }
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
