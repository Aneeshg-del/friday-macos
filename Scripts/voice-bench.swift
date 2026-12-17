import AVFoundation
final class Measure: @unchecked Sendable {
    let start = ProcessInfo.processInfo.systemUptime
    let cpu = clock()
    var first = 0.0
    private let mutex = NSLock()
    private var done = false
    func receive(_ b:AVAudioBuffer) {
        mutex.lock(); defer { mutex.unlock() }
        guard !done, let pcm = b as? AVAudioPCMBuffer else { return }
        if pcm.frameLength > 0 {
            if first == 0 { first = (ProcessInfo.processInfo.systemUptime-start)*1000 }
        } else {
            done = true
        }
    }
    func report() {
        mutex.lock(); defer { mutex.unlock() }
        if first > 0 {
            var usage = rusage()
            getrusage(RUSAGE_SELF,&usage)
            print("first ms",Int(first),"process CPU ms",Int(Double(clock()-cpu)*1000/Double(CLOCKS_PER_SEC)),"peak MiB",usage.ru_maxrss/1048576)

        }
    }
}
@main struct SpeechBench {
    @MainActor static func main() async {
        setbuf(stdout,nil)
        for v in AVSpeechSynthesisVoice.speechVoices() where v.language == "en-IE" || v.language == "te-IN" || (v.language.hasPrefix("en") && (v.quality != .default || v.language == "en-GB" && v.gender == .female)) {
            print(v.name,v.language,v.gender.rawValue,v.quality.rawValue)
            for _ in 0..<2 {
                let u = AVSpeechUtterance(string:v.language == "te-IN" ? "శుభోదయం. మీ రోజు ఎలా ఉంది?" : "Good morning. I've checked the schedule and there's time for coffee.")
                u.voice = v
                u.rate = 0.48
                let m = Measure()
                let synth = AVSpeechSynthesizer()
                synth.write(u) { m.receive($0) }
                try? await Task.sleep(for:.milliseconds(1500))
                m.report()
                synth.stopSpeaking(at:.immediate)
            }
        }
    }
}
