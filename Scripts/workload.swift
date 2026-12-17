import SwiftUI
import AVFoundation

@MainActor final class FrameClock: NSObject {
    static var presented = [Double]()
    var stamps = [Double]()
    @objc func tick(_ sender: CADisplayLink) { stamps.append(CACurrentMediaTime()) }
    static func report(_ name:String, _ samples:[Double]) {
        guard !samples.isEmpty else { print(name,"no samples"); return }
        let values = samples.sorted()
        func percentile(_ p:Double)->Double { values[Int(ceil(p*Double(values.count)))-1] }
        print(name, values.count, String(format:"p95 %.2f p99 %.2f max %.2f ms",percentile(0.95),percentile(0.99),values.last!))
    }
    static func frames(_ name:String, _ values:[Double]) {
        guard values.count > 1 else { print(name,"unavailable"); return }
        let gaps = zip(values.dropFirst(),values).map { ($0-$1)*1000 }
        report(name,gaps)
        print("missed 60Hz slots",gaps.reduce(0){$0+max(0,Int(($1*0.06).rounded())-1)})
    }
}
@main struct Workload {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { await run(); exit(0) }
        app.run()
    }
    @MainActor static func run() async {
        UserDefaults.standard.register(defaults:["volume":0.08])
        let output = AppleOutput()
        if CommandLine.arguments.contains("--neural") {
            let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FridayVoice/FridayVoice.pub")
            UserDefaults.standard.register(defaults:["kokoro":true,"speechPeer":try! Data(contentsOf:path)])
            output.speak("This sentence must be cancelled.")
            try? await Task.sleep(for:.milliseconds(25))
            output.cancel()
            precondition(!output.playing)
        }
        let m = AssistantModel(preview:true,voice:VoiceController(output:output))
        m.orbVisible = true
        m.messages = (1...16).map { ChatMessage(role:$0%2==0 ? "assistant":"user",content:"Synthetic conversation turn \($0). Here is a sample of a longer answer.") }
        let w = FloatingPanel(contentRect:NSMakeRect(0,0,420,650),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        w.isOpaque = false
        w.backgroundColor = .clear
        let host = FirstHost(rootView:ConversationView(model:m,settings:{},hide:{}))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        NSApp.activate(ignoringOtherApps:true)
        AppleOutput.prepare()
        _ = OrbResources.shared
        try? await Task.sleep(for:.milliseconds(550))
        let warm = CACurrentMediaTime()
        host.layoutSubtreeIfNeeded()
        w.displayIfNeeded()
        print("prelayout ms",(CACurrentMediaTime()-warm)*1000)
        var times = [Double]()
        for _ in 0..<31 {
            let start = CACurrentMediaTime()
            w.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            CATransaction.flush()
            times.append((CACurrentMediaTime()-start)*1000)
            try? await Task.sleep(for:.milliseconds(55))
            w.orderOut(nil)
            try? await Task.sleep(for:.milliseconds(30))
        }
        print("first commit after prewarm ms", times.removeFirst())
        FrameClock.report("warm commit",times)
        for name in ["panel","ambient","focus"] {
            m.state = .thinking
            if name == "ambient" { w.contentView = FirstHost(rootView:Ambient(model:m,feedback:OrbFeedback())); w.setContentSize(NSMakeSize(76,76)) }
            if name == "focus" { w.contentView = FirstHost(rootView:Studio(model:m,demo:false)); w.setContentSize(NSMakeSize(660,620)) }
            w.center()
            w.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for:.milliseconds(450))
            FrameClock.presented = []
            let probe = FrameClock()
            let link = w.contentView!.displayLink(target:probe,selector:#selector(FrameClock.tick))
            link.add(to:.main,forMode:.common)
            let start = CACurrentMediaTime(), cpu = clock()
            for i in 0..<50 {
                m.partial += " word \(i)"
                if i == 20 { m.voice.speak("Good morning. I've checked the schedule and there is time for coffee.") }
                try? await Task.sleep(for:.milliseconds(80))
            }
            link.invalidate()
            print(name,"process CPU %",Double(clock()-cpu)*100/Double(CLOCKS_PER_SEC)/(CACurrentMediaTime()-start))
            FrameClock.frames(name,probe.stamps)
            FrameClock.frames("presented",FrameClock.presented.filter{$0 >= start}.sorted())
            print("zero timestamps",FrameClock.presented.filter{$0 == 0}.count)
            print("neural audio",output.usedNeural)
            m.interrupt()
            precondition(!output.playing)
            w.orderOut(nil)
        }
    }
}
