import Foundation
import Speech

// Compile with Core, AssistantModel, LocalActions, Voice and Storage. No live input.
@MainActor final class TestOutput: SpeechOutput {
    var playing = false
    var finished: (() -> Void)?
    var pulse: ((Double) -> Void)?
    var spoken = ""
    func speak(_ text:String) { spoken = text; playing = true }
    func cancel() { playing = false }
}
@main struct SessionCheck {
    @MainActor static func main() async throws {
        UserDefaults.standard.register(defaults:["personName":"Sam","addressMode":"Contextual Mix"])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = try HistoryStore(testDirectory:scratch)
        try await db.add(ChatMessage(role:"user",content:"Synthetic example"))
        let saved = try await db.load()
        precondition(saved.count == 1)
        try await db.clear()
        let deleted = try await db.load()
        precondition(deleted.isEmpty)
        let output = TestOutput()
        let voice = VoiceController(output:output)
        let model = AssistantModel(preview:true,voice:voice)
        var ambient = false
        model.ambient = { ambient = true }
        model.online = false
        model.input = "calculate 3 + 4"
        model.submit()
        try await Task.sleep(for:.milliseconds(100))
        precondition(output.spoken == "7")
        model.stopPressed()
        model.online = true
        model.session = true
        voice.onState?(.listening)
        voice.onTimeout?()
        precondition(!model.session && ambient)
        model.session = true
        voice.onState?(.listening)
        voice.onTranscript?("Friday, are you there?")
        precondition(model.input == "Friday, are you there?")
        voice.onFinal?()
        precondition(!model.session && model.messages.count == 2)
        model.submit()
        precondition(output.spoken.hasPrefix("I’m here") && model.state == .speaking)
        model.stopPressed()
        precondition(!output.playing && model.state == .cancelled)
        model.session = true
        voice.onState?(.listening)
        voice.onTranscript?("time")
        voice.onError?("Device disconnected")
        try await Task.sleep(for:.milliseconds(1450))
        precondition(!model.session && model.state == .idle && !model.notice.isEmpty && model.input == "time")
        model.submit()
        try await Task.sleep(for:.milliseconds(100))
        precondition(output.spoken.hasSuffix(", Sir.") && output.spoken == model.messages.last?.content)
        output.playing = false
        output.finished?()
        precondition(model.state == .success)
        model.input = "hello"
        model.submit()
        precondition(!output.spoken.contains("Sam"))
        model.stopPressed()
        voice.onError?("Speech recognition permission is denied.")
        precondition(model.state == .idle && !model.notice.isEmpty && !model.session)
        for _ in 0..<30 {
            let status = await VoiceController.authorization { reply in
                DispatchQueue.global().async { reply(.authorized) }
            }
            precondition(status == .authorized)
        }
        for kind in 0...2 {
            let access = VoiceController.Access(speech:{ kind == 0 ? .denied : .authorized },
                                                microphone:{ kind != 1 },hasInput:{ false })
            let instance = AssistantModel(preview:true,voice:VoiceController(output:output,access:access))
            for _ in 0..<5 {
                instance.beginSession()
                try await Task.sleep(for:.milliseconds(50))
                precondition(instance.state == .idle && !instance.working && !instance.session)
                precondition(instance.notice.contains(["Speech recognition permission","Microphone permission","No microphone"][kind]))
            }
        }
        let slow = VoiceController.Access(speech:{
            try? await Task.sleep(for:.milliseconds(100))
            return .authorized
        },microphone:{ fatalError("Cancelled startup requested the microphone") })
        let interrupted = AssistantModel(preview:true,voice:VoiceController(output:output,access:slow))
        interrupted.beginSession()
        try await Task.sleep(for:.milliseconds(15))
        interrupted.interrupt()
        try await Task.sleep(for:.milliseconds(150))
        precondition(!interrupted.working && interrupted.state == .idle && interrupted.notice.isEmpty)
        #if SESSION_CHECK
        let loopOutput = TestOutput()
        let loopVoice = VoiceController(output:loopOutput)
        loopVoice.syntheticCapture = true
        let loop = AssistantModel(preview:true,voice:loopVoice)
        loop.beginSession()
        try await Task.sleep(for:.milliseconds(70))
        for n in 1...4 {
            precondition(loop.session && loop.state == .listening && !loopOutput.playing)
            loopVoice.onTranscript?("calculate 3 + "+String(n))
            if n == 1 { try await Task.sleep(for:.milliseconds(1500)) }
            else { loopVoice.onFinal?() }
            try await Task.sleep(for:.milliseconds(80))
            precondition(loopOutput.spoken == String(3+n) && loopOutput.playing)
            loopOutput.playing = false
            loopOutput.finished?()
            try await Task.sleep(for:.milliseconds(660))
        }
        precondition(loop.session && loop.state == .listening)
        loopVoice.onTranscript?("Friday, stop listening.")
        loopVoice.onFinal?()
        precondition(!loop.session && loop.messages.count == 8)
        loop.beginSession(automatic:false)
        try await Task.sleep(for:.milliseconds(40))
        loopVoice.onTranscript?("calculate 2 + 2")
        loopVoice.onFinal?()
        precondition(!loop.session && loop.input == "calculate 2 + 2" && loop.messages.count == 8)
        loopVoice.enqueue("First.")
        loopVoice.enqueue("Second.")
        loopVoice.enqueue("Third.")
        precondition(loopOutput.spoken == "First.")
        loopOutput.playing = false
        loopOutput.finished?()
        precondition(loopOutput.spoken == "Second.")
        loop.interrupt()
        loopOutput.finished?()
        precondition(!loopVoice.playing && loopOutput.spoken == "Second.")
        print("Passed four consecutive hands-free turns, adaptive submit, spoken stop, review and queue interruption")
        #endif
        print("Passed background authorization, speech and microphone denials, missing input and cancelled startup")
        print("Passed isolated SQLite deletion, offline calculation, simulated denial and simulated session timeout, transcript review, local status, interruption, device error, spoken address and spacing")
    }
}
