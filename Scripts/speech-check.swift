import Foundation

// Synthetic output only. Exercise the real Apple delegate and deliberately
// fail pairing to verify fallback without reading any user settings.
@main struct SpeechCheck {
    @MainActor static func main() async throws {
        UserDefaults.standard.register(defaults:["volume":0.06])
        let output = AppleOutput()
        var completed = 0
        var pulses = 0
        output.finished = { completed += 1 }
        output.pulse = { _ in pulses += 1 }
        output.speak("This preview should stop before it finishes.")
        try await Task.sleep(for:.milliseconds(500))
        output.cancel()
        precondition(!output.playing)
        UserDefaults.standard.register(defaults:["kokoro":true,"speechPeer":Data()])
        output.speak("Ready.")
        for _ in 0..<120 {
            if !output.playing { break }
            try await Task.sleep(for:.milliseconds(50))
        }
        print("Fallback completions",completed,"meter events",pulses,"busy",output.playing)
        precondition(!output.usedNeural && completed == 1 && !output.playing)
    }
}
