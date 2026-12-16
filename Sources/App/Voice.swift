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
    var playing:Bool { last != nil }
    private var last:ObjectIdentifier?
    static let voices = AVSpeechSynthesisVoice.speechVoices()
    static var irish:[AVSpeechSynthesisVoice] { voices.filter{$0.language == "en-IE"}.sorted { $0.quality.rawValue > $1.quality.rawValue } }
    static var names:[String] {
        var words = UserDefaults.standard.stringArray(forKey:"speechWords") ?? []
        if let name = Personality().name.nonempty, !words.contains(name) { words.append(name) }
        return words + ["FRIDAY"]
    }
    static var sounds:[String] { names.dropLast() + ["Friday"] }
    private let synthesizer = AVSpeechSynthesizer()
    override init() { super.init(); synthesizer.delegate = self }
    func speak(_ text:String) {
        let d = UserDefaults.standard
        guard !d.bool(forKey:"muted") else { return }
        var spoken = text
        for (word,sound) in zip(Self.names,Self.sounds) {
            let replacement = d.string(forKey:"pron."+word) ?? sound
            if !replacement.isEmpty { spoken = spoken.replacingOccurrences(of:"\\b"+NSRegularExpression.escapedPattern(for:word)+"\\b",with:NSRegularExpression.escapedTemplate(for:replacement),options:.regularExpression) }
        }
        let u = AVSpeechUtterance(string:spoken)
        let id = d.string(forKey:"voiceID") ?? ""
        u.voice = Self.voices.first{$0.identifier == id} ?? Self.irish.first{$0.gender == .female} ?? Self.irish.first ?? AVSpeechSynthesisVoice(language:"en-US")
        u.rate = d.object(forKey:"speed") as? Float ?? 0.48
        u.pitchMultiplier = d.object(forKey:"pitch") as? Float ?? 1
        u.volume = d.object(forKey:"volume") as? Float ?? 1
        last = ObjectIdentifier(u); synthesizer.speak(u)
    }
    func cancel() { last = nil; synthesizer.stopSpeaking(at:.immediate) }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.last == id { self.last = nil; self.finished?() } }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,willSpeakRangeOfSpeechString range:NSRange,utterance:AVSpeechUtterance) {
        Task { @MainActor in if self.playing { self.pulse?(min(1,Double(range.length)/8)) } }
    }
}
@MainActor final class VoiceController: NSObject {
    private var output: any SpeechOutput
    var playing:Bool { output.playing }
    var onEnd:(()->Void)?
    var onTimeout:(()->Void)?
    var onFinal:(()->Void)?
    var captureLimit = 30
    init(output:any SpeechOutput = AppleOutput()) {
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
    static func requestPermissions() async -> String {
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        if permission == .authorized && !UserDefaults.standard.bool(forKey:"disableMic") {
            _ = await AVCaptureDevice.requestAccess(for:.audio)
        }
        return permissionSummary + ". To change a denial, open System Settings → Privacy & Security."
    }
    func start() async {
        guard !Task.isCancelled else { return }
        stop()
        let auth = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
        guard !Task.isCancelled else { return }
        guard auth == .authorized else { onError?("Speech recognition permission is denied. Enable FRIDAY in System Settings → Privacy & Security → Speech Recognition, or type instead."); return }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        guard !Task.isCancelled else { return }
        guard mic else { onError?("Microphone permission is denied. Enable FRIDAY in System Settings → Privacy & Security → Microphone, or type instead."); return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else { onError?("Speech recognition is unavailable. Use text input."); return }
        guard recognizer.supportsOnDeviceRecognition || allowRemote else { onError?("On-device English recognition is unavailable. To use Apple’s remote recognition, explicitly enable it in Settings. Audio may then be sent to Apple."); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = true
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { self.request = nil; onError?("No usable microphone is available."); return }
        let sessionID = UUID(); recognitionID = sessionID
        input.installTap(onBus:0,bufferSize:1024,format:format,block:tap(request,sessionID))
        hasTap = true
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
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
            timeout = Task { [weak self] in try? await Task.sleep(for: .seconds(limit)); guard !Task.isCancelled else { return }; self?.stopListening(); self?.onState?(.idle); self?.onTimeout?() }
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
