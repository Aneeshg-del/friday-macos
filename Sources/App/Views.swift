import SwiftUI
import AVFoundation
import ServiceManagement

extension AssistantState {
    var tint: Color {
        switch self {
        case .idle: .cyan
        case .listening: Color(red:0.1,green:1,blue:0.8)
        case .thinking: Color(red:0.7,green:0.48,blue:1)
        case .executing: .orange
        case .speaking: Color(red:0.28,green:0.72,blue:1)
        case .success: .mint
        case .cancelled: .indigo
        case .error: .pink
        case .offline: .gray
        }
    }
    var index: Double { Double(Self.allCases.firstIndex(of:self)!) }
}

struct EnergyOrb: View {
    let state: AssistantState
    @AppStorage("orbReduced") private var reduced = false
    @ObservedObject private var resources = OrbResources.shared
    let active: Bool
    var level = 0.0
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let paused = !active || still || reduced || state == .offline || (low && state == .idle)
        Group {
        if state == .idle && !CommandLine.arguments.contains("--legacy-orb") {
            GeometryReader { g in
                IdleTexture(size:min(g.size.width,g.size.height),motion:!paused)
            }
        } else if !paused, state != .idle, let pipeline = resources.pipeline {
            MetalField(pipeline:pipeline,state:state,level:level,fps:low ? 24:60)
        } else {
        TimelineView(.animation(minimumInterval: state == .idle ? 0.5 : low ? 1.0/24 : 1.0/60, paused: paused)) { date in
            let _ = active ? UIProbe.tick(state) : ()
            CoreField(time: still || reduced ? 0 : date.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6283.185307), phase: state.index, level: still || reduced ? 0 : level)
                .id(state).transition(.opacity)
        }
        }
        }.animation(still || reduced ? nil : .easeInOut(duration:0.28),value:state).allowsHitTesting(false).accessibilityLabel("FRIDAY: \(state.rawValue)")
    }
}

struct CoreField: View {
    var time: Double
    var phase: Double
    var level: Double
    func weight(_ s: AssistantState) -> Double { max(0,1-abs(phase-s.index)) }
    var body: some View {
        Canvas { ctx,size in
            let side = min(size.width,size.height)
            let radius = side * 0.355
            ctx.translateBy(x:size.width/2,y:size.height/2)
            let t = time
            let color = AssistantState.allCases[min(8,max(0,Int(phase.rounded())))].tint
            let listen = weight(.listening), speak = weight(.speaking), think = weight(.thinking)
            let run = weight(.executing), done = weight(.success), cancel = weight(.cancelled)
            let fault = weight(.error), idle = weight(.idle)
            let wave = (listen+speak)*(0.15+level)
            let glow = CGRect(x:-side/2,y:-side/2,width:side,height:side)
            ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[color.opacity(0.36),color.opacity(0.05),color.opacity(0.18),.clear]),center:.zero,startRadius:0,endRadius:side*0.5))
            ctx.blendMode = .plusLighter
            let count = side > 180 ? 180 : 60
            let spin = t*(0.2 + think*1.1 + run*0.8 - cancel*0.6)
            let breath = 0.88 + 0.023*sin(t*1.5) - think*0.17 - cancel*0.32 + done*0.1
            var dots = [Path(),Path(),Path(),Path()]
            let bands = side > 180 ? 20 : 12
            for j in 0..<bands {
                let f = Double(j)/Double(bands)
                let band = f*6.283185
                var line = Path()
                for i in 0...count {
                    let u = Double(i)/Double(count)*6.283185
                    let a = u+spin
                    let twist = sin(3*u+band+t*0.7)*0.15 + cos(5*u-band+t*0.4)*0.08
                    let depth = cos(band+2*u+t*0.4)
                    var r = breath + 0.095*depth + twist*(0.6+think)
                    r += wave*0.19*sin(7*u-5*t+band) + fault*0.075*sin(17*u+band+t*6)
                    r += 0.12*done*sin(band-t*3)
                    let tilt = sin(band+t*0.3)*0.32 + run*0.55
                    let x = cos(a)*r + fault*(sin(a)>0 ? 0.14 : -0.14)
                    let y = sin(a)*r*(1-tilt*tilt) + cos(a)*tilt*0.42
                    let p = CGPoint(x:x*radius,y:y*radius)
                    if i == 0 { line.move(to:p) } else { line.addLine(to:p) }
                    if (i+j)%3 == 0 {
                        let d = max(0.6,side*0.003)*(1.3+depth*0.65)
                        dots[(i+j*5)%4].addEllipse(in:CGRect(x:p.x,y:p.y,width:d,height:d))
                    }
                }
                ctx.stroke(line,with:.color((j%3 == 0 ? Color.indigo : color).opacity(0.13)),lineWidth:max(0.38,side/900))
            }
            for k in 0..<4 {
                ctx.fill(dots[k],with:.color([color,Color.indigo,Color.white,color][k].opacity(0.65)))
            }
            for i in 0..<3 {
                let r = radius*(1.23+Double(i)*0.05)
                let angle = Double(i)*2.1+t*(i == 1 ? -1 : 1)*(0.6+run*2-idle*0.5)
                var arc = Path()
                arc.addArc(center:.zero,radius:r,startAngle:.radians(angle),endAngle:.radians(angle+0.65+run*2+done*1.4),clockwise:false)
                ctx.stroke(arc,with:.color(color.opacity(0.65)),lineWidth:0.85)
            }
            var dust = Path()
            for i in 1...220 {
                let f = Double(i)/220
                let a = Double(i)*2.39996+t*(0.22+think*1.3)
                let d = radius*sqrt(f)*(0.96+0.26*sin(a*3+t*0.4))
                let size = max(0.5,side*0.0025)
                dust.addEllipse(in:CGRect(x:cos(a)*d,y:sin(a)*d,width:size,height:size))
            }
            ctx.fill(dust,with:.color(color.opacity(0.52)))
            let seed = side*(0.065+wave*0.035+think*0.04)
            ctx.fill(Path(ellipseIn:CGRect(x:-seed,y:-seed,width:seed*2,height:seed*2)),with:.radialGradient(Gradient(colors:[.white,color.opacity(0.8),.clear]),center:.zero,startRadius:0,endRadius:seed))
        }
    }
}
/// Token arrivals only invalidate the text surface, never the whole orb or transcript.
private struct StreamText:View {
    @ObservedObject var stream:ReplyStream
    var fallback:String?
    var body:some View {
        if let fallback {
            Text(stream.text.isEmpty ? fallback : stream.text)
                .lineLimit(3,reservesSpace:true).multilineTextAlignment(.center)
        } else if !stream.text.isEmpty {
            Text(stream.text).textSelection(.enabled)
        }
    }
}

struct ConversationView: View {
    @ObservedObject var model: AssistantModel
    let settings: () -> Void
    let hide: () -> Void
    @AppStorage("autoSubmit") private var automatic = true
    @FocusState private var inputFocused: Bool
    private var volumePrompt: String { if case .shortcut(let name) = model.pending { return "Run “"+name+"”? It can change files or contact others." }; if case .mute(let on) = model.pending { return on ? "Mute the Mac?" : "Unmute the Mac?" }; if case .volume(let percent) = model.pending { return "Set output volume to \(percent)%?" }; return "Confirm action?" }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(model.online ? Color.cyan : .gray).frame(width: 5, height: 5)
                Text("F R I D A Y").font(.system(size: 12, weight: .semibold, design: .rounded))
                DragStrip().frame(maxWidth: .infinity).frame(height: 32)
                IconControl(symbol: "rectangle.compress.vertical", title: "Return to ambient orb") { model.ambient?() }.frame(width: 34,height: 34)
                IconControl(symbol: "slider.horizontal.3", title: "Settings", action: settings).frame(width: 34,height: 34)
                IconControl(symbol: "minus", title: "Hide FRIDAY", action: hide).frame(width: 34,height: 34)
            }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 16).padding(.vertical, 8)
            Group {
                HStack {
                    MeterOrb(meter:model.meter,state:model.state,active:model.visible).frame(width:54,height:54)
                    Text(model.preparing ? "Preparing microphone…" : model.state.rawValue).foregroundStyle(model.state == .listening ? Color.orange : model.state.tint)
                        .accessibilityLabel(model.preparing ? "Input status: Preparing microphone" : "Assistant status: \(model.state.rawValue)")
                    Spacer()
                    Button(model.session ? "End session" : automatic ? "Hands-free" : "Dictate & review") { if model.session { model.stopPressed() } else { model.beginSession(automatic:automatic) } }.buttonStyle(.plain).foregroundStyle(.cyan)
                        .accessibilityHint(model.session ? "Stops the active voice session" : automatic ? "Starts hands-free conversation and sends turns after a pause" : "Starts dictation for manual review before sending")
                }.padding(.horizontal,18)
                Divider().overlay(.white.opacity(0.08)).padding(.horizontal, 20)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 15) {
                            if model.messages.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(model.greeting).font(.system(size: 15)).foregroundStyle(.white.opacity(0.9))
                                    Text("ON YOUR MAC").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(2).foregroundStyle(.white.opacity(0.4))
                                    ForEach(["What time is it?", "Battery status", "Open Xcode"], id: \.self) { text in
                                        Button { model.input = text; model.submit() } label: { HStack { Text(text); Spacer(); Image(systemName: "arrow.up.left") }.padding(10).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain).foregroundStyle(.cyan.opacity(0.85))
                                    }
                                }.padding(.top, 10)
                            }
                            ForEach(model.messages) { message in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(message.role == "user" ? "YOU" : model.profile.assistant.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.6).foregroundStyle(message.role == "user" ? .white.opacity(0.4) : .cyan.opacity(0.8))
                                    Text(message.content).font(.system(size: 13)).lineSpacing(4).textSelection(.enabled).foregroundStyle(.white.opacity(0.9))
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(message.role == "user" ? .white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 11)).id(message.id)
                            }
                            StreamText(stream:model.stream).id("partial")
                        }.padding(20)
                    }.defaultScrollAnchor(.bottom).onChange(of: model.messages.last?.id) { _, _ in if let last = model.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                if !model.notice.isEmpty { Text(model.notice).font(.caption).foregroundStyle(.orange).padding(.horizontal, 20).padding(.bottom, 10).textSelection(.enabled) }
                if model.pending != nil {
                    HStack {
                        Text(volumePrompt).font(.caption)
                        Spacer()
                        Button("Cancel") { model.cancelPending() }
                        Button("Confirm") { model.confirm() }.tint(.cyan)
                    }.padding(12).background(.white.opacity(0.06)).padding(.horizontal, 16)
                }
                HStack(spacing: 10) {
                    TextField("Ask, or try a local command…", text: $model.input, axis: .vertical).lineLimit(1...3).textFieldStyle(.plain).font(.system(size: 13)).focused($inputFocused).onSubmit { model.submit() }.accessibilityLabel("Message FRIDAY")
                    Button { model.toggleListening() } label: { Image(systemName: model.state == .listening ? "stop.circle.fill" : "mic") }.disabled(model.busy).help("Push to talk: click to start, click to stop. Review transcript, then send.")
                        .accessibilityLabel(model.preparing ? "Cancel microphone startup" : model.state == .listening ? "Stop dictation" : "Start dictation")
                        .accessibilityValue(model.preparing ? "Preparing microphone" : model.state == .listening ? "Listening" : model.busy ? "Busy" : "Ready")
                        .accessibilityHint("Dictate a message for review before sending")
                    Button { if model.working { model.stopPressed() } else { model.submit() } } label: { Image(systemName: model.working ? "stop.circle.fill" : "arrow.up.circle.fill").font(.system(size: 23)).foregroundStyle(.cyan) }.disabled(!model.working && (model.input.isEmpty || model.pending != nil)).help(model.working ? "Stop" : "Send")
                        .accessibilityLabel(model.working ? "Stop response" : "Send message")
                }.buttonStyle(.plain).padding(14).background(.ultraThinMaterial,in:Capsule()).padding(.horizontal, 16).padding(.top, 10)
                HStack {
                    Text("⌃ ⌥ SPACE  ·  FRIDAY").font(.system(size: 9, design: .monospaced)).foregroundStyle(.white.opacity(0.35))
                    Spacer()
                    Button { model.muted.toggle() } label: { Image(systemName: model.muted ? "speaker.slash" : "speaker.wave.2") }.help(model.muted ? "Unmute spoken replies" : "Mute spoken replies")
                        .accessibilityLabel(model.muted ? "Unmute spoken replies" : "Mute spoken replies")
                    Button("Stop") { model.stopPressed() }.help("Interrupt speech or inference")
                }.font(.caption).buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).padding(18)
            }
        }
        .frame(width: 420, height: model.panelHeight)
        .background(Color(red: 0.025, green: 0.035, blue: 0.055))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.cyan.opacity(0.18), lineWidth: 1))
        .preferredColorScheme(.dark)
        .onAppear { inputFocused = true }
    }
}

struct FridaySettings: View {
    @ObservedObject var model: AssistantModel
    @AppStorage("provider") private var provider = ProviderKind.nvidia.rawValue
    @AppStorage("cloudConsent") private var cloudConsent = false
    @AppStorage("disableMic") var noMic = false
    @AppStorage("speechPause") var speechPause = 1.35
    @AppStorage("remoteSpeech") private var remoteSpeech = false
    @AppStorage("voiceID") private var voiceID = ""
    @AppStorage("greeting") private var greeting = "{time}, {address}."
    @State private var key = ""
    @State private var modelID = ""
    @State private var status = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage("noHistory") var noHistory = false
    @State private var exportHistory = false
    @State private var reset = false
    @State private var deleteConfirmation = false
    private var kind: ProviderKind { ProviderKind(rawValue: provider) ?? .nvidia }
    @AppStorage("addressMode") var mode = AddressMode.none.rawValue
    @AppStorage("personName") var person = ""
    @AppStorage("assistantName") var assistant = "FRIDAY"
    @AppStorage("personalityStyle") var style = Personality.style
    @AppStorage("addressGap") var gap = 2
    @AppStorage("orbMode") var orbMode = AmbientMode.floating.rawValue
    @AppStorage("orbRight") var right = true
    @AppStorage("orbOpacity") var opacity = 1.0
    @AppStorage("orbReduced") var reduced = false
    @AppStorage("orbSnap") var snapping = true
    @AppStorage("orbLocked") var locked = false
    @AppStorage("orbHideFull") var hideFull = false
    @AppStorage("orbMetrics") var metrics = false
    @AppStorage("orbSimple") var simple = false
    @AppStorage("orbSize") var diameter = 72.0
    @AppStorage("dim") var dim = true
    @AppStorage("autoSubmit") var automatic = true
    @AppStorage("sessionSeconds") var seconds = 20
    @AppStorage("freeAccess") var free = false
    @AppStorage("speed") var speed = 0.48
    @AppStorage("pitch") var pitch = 1.0
    @AppStorage("volume") var volume = 1.0
    @State private var section:String
    init(model:AssistantModel,section:String = "General") { self.model = model; _section = State(initialValue:section) }
    @State private var presence = ""
    @State private var test:Task<Void,Never>?
    @State private var endpoint = ""
    @State private var choices:[String] = []
    @AppStorage("completionBudget") var budget = 4096
    @State private var sentence = 0
    let examples = ["Good evening. I'm ready when you are.","Of course, sir. Opening Xcode.","Everything appears to be running smoothly.","It's getting rather late."]
    func checkKey() {
        let selected = kind
        Task { let result = await Task.detached { KeychainStore.presence(selected) }.value; if selected == kind { presence = result } }
    }
    func connect(discover:Bool = false) {
        let selected = kind
        let id = UserDefaults.standard.string(forKey:"model."+selected.rawValue) ?? selected.defaultModel
        model.connection = "Checking…"
        test = Task {
            defer { if !Task.isCancelled { test = nil } }
            do {
                let base = try selected.base().absoluteString
                let secret = try await Task.detached { try KeychainStore.read(selected) }.value
                try Task.checkCancellation()
                let client = CloudProvider(kind:selected,model:id,key:secret,baseOverride:base)
                if discover {
                    let found = try await client.models()
                    try Task.checkCancellation()
                    choices = found
                    model.connection = found.isEmpty ? "No models listed" : "Catalog available · select a model in Advanced"
                    return
                }
                let start = Date()
                _ = try await client.streamed(messages:[WireMessage(role:"user",content:"Reply with OK only.")],allowFreeRetry:free) { text in
                    if !text.isEmpty && model.connection == "Checking…" && !Task.isCancelled {
                        model.connection = "First token · " + String(Int(Date().timeIntervalSince(start)*1000)) + " ms"
                    }
                }
                if !Task.isCancelled { model.connection = "Connected · " + model.connection }
            } catch {
                if !Task.isCancelled { model.connection = (error as? URLError)?.code == .timedOut ? "Test timed out. Check your network or model." : (error as? ProviderError)?.localizedDescription ?? "Check your network, selected model and Keychain access." }
            }
        }
    }
    var body:some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:8) {
                Text("FRIDAY").tracking(3).font(.headline).padding(.bottom,14)
                ForEach(["General","Intelligence","Voice Studio","Personality","Privacy","Advanced"],id:\.self) { tab in
                    Button { section = tab; status = ""; key = ""; if tab == "Intelligence" { checkKey() } } label: {
                        Text(tab).frame(maxWidth:.infinity,alignment:.leading).padding(9).background(section == tab ? Color.cyan.opacity(0.18) : .clear,in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(15).frame(width:166)
            Form {
                switch section {
                case "General": general
                case "Intelligence": intelligence
                case "Voice Studio": voices
                case "Personality": personality
                case "Privacy": privacy
                default: advanced
                }
                if !status.isEmpty { Text(status).foregroundStyle(.cyan) }
            }.formStyle(.grouped)
        }.frame(width:740,height:620).preferredColorScheme(.dark)
        .onChange(of:[orbMode,String(right),String(diameter),String(hideFull),String(locked),String(metrics)]) { _,_ in
            NotificationCenter.default.post(name:Notification.Name("orbResize"),object:nil)
        }
        .onAppear { loadModel(); if section == "Intelligence" { checkKey() } }
        .onDisappear { key = ""; test?.cancel(); test = nil }
        .alert("Delete local history?",isPresented:$deleteConfirmation) { Button("Delete",role:.destructive){model.clearHistory();status=model.notice}; Button("Cancel",role:.cancel){} }
    }
    @AppStorage("sass") var sass = 7
    @AppStorage("warmth") var warmth = 8
    @AppStorage("professionalism") var professionalism = 9
    var personality:some View {
        Section("Personality") {
            TextField("Your name",text:$person)
            TextField("Assistant",text:$assistant)
            Picker("Address mode",selection:$mode) { ForEach(AddressMode.allCases,id:\.rawValue) { m in Text(m == .personal ? (person.nonempty ?? m.rawValue) : m.rawValue).tag(m.rawValue) } }
            Stepper("Leave at least \(gap) replies between addresses",value:$gap,in:1...10)
            Text("Contextual Mix uses Sir for work and commands, and your name for personal moments. Most replies omit both.").font(.caption)
            TextField("Greeting",text:$greeting)
            Text("Use {time} and {address} to personalise the greeting.").font(.caption)
            Stepper("Dry wit · \(sass)/10",value:$sass,in:0...10)
            Stepper("Warmth · \(warmth)/10",value:$warmth,in:0...10)
            Stepper("Professionalism · \(professionalism)/10",value:$professionalism,in:0...10)
            TextField("Conversation style",text:$style,axis:.vertical).lineLimit(3...8)
            Button("Restore defaults") { person=""; assistant="FRIDAY"; style=Personality.style; sass=7; warmth=8; professionalism=9; gap=2; mode=AddressMode.none.rawValue; greeting="{time}, {address}." }
        }
    }
    @AppStorage("kokoro") var neural = false
    @AppStorage("speechPeer") var peer = Data()
    @AppStorage("recognitionLocale") var recognitionLocale = "en-US"
    var voices:some View {
        Group {
            ElevenSettings(model:model)
            Section("Voice Studio") {
                Picker("Dictation",selection:$recognitionLocale) {
                    Text("English").tag("en-US")
                    Text("తెలుగు · subject to system support").tag("te-IN")
                }
                HStack {
                    Toggle("Kokoro · British English",isOn:$neural).disabled(peer.count != 32)
                    Button(peer.count == 32 ? "Pair again…" : "Pair local voice…") {
                        let panel = NSOpenPanel()
                        panel.message = "Choose FridayVoice.pub from your local FridayVoice folder."
                        if panel.runModal() == .OK, let url = panel.url, url.lastPathComponent == "FridayVoice.pub",
                           let bytes = try? Data(contentsOf:url), bytes.count == 32 {
                            model.interrupt()
                            peer = bytes
                            neural = true
                        }
                    }
                }
                Text("Optional local companion. Encrypted speech text stays on this Mac. Apple handles Telugu and takes over if the companion is unavailable. Pitch applies to Apple voices.").font(.caption)
                Picker("Apple voice",selection:$voiceID) {
                    Text("Automatic · enhanced Irish or British, then Irish").tag("")
                    ForEach(AppleOutput.voices,id:\.identifier) { v in Text(v.name+" · "+v.language+" · "+(v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : "Default")).tag(v.identifier) }
                }
                Text("Irish English · "+(AppleOutput.irish.map(\.name).joined(separator:", ").nonempty ?? "Using system fallback"))
                Slider(value:$speed,in:0.35...0.62) { Text("Speed") }
                Slider(value:$pitch,in:0.75...1.25) { Text("Pitch") }
                Slider(value:$volume,in:0...1) { Text("Volume") }
                Toggle("Mute",isOn:$model.muted)
                Picker("Sample",selection:$sentence) { ForEach(examples.indices,id:\.self) { i in Text(examples[i]).tag(i) } }
                HStack {
                    Button("Preview") { model.interrupt(); model.voice.speak(examples[sentence]) }.disabled(model.muted)
                        .accessibilityLabel("Preview selected voice sample")
                        .accessibilityValue(model.state == .speaking ? "Speaking" : "Ready")
                        .accessibilityHint(model.muted ? "Unmute spoken replies to preview" : "Speaks the selected sample sentence")
                    Button("Stop") { model.stopPressed() }
                        .accessibilityLabel("Stop voice preview or speech")
                    Button("Reset voice") { model.interrupt(); neural=false; peer=Data(); recognitionLocale="en-US"; speed=0.48; pitch=1; volume=1; voiceID=""; for word in AppleOutput.names { UserDefaults.standard.removeObject(forKey:"pron."+word) } }
                }
            }
            Section("Pronunciation · spell the sound") {
                ForEach(AppleOutput.names.indices,id:\.self) { i in Pronunciation(word:AppleOutput.names[i],sound:AppleOutput.sounds[i]) }
            }
        }
    }

    @ViewBuilder var general:some View {
        Section("General") {
            Picker("Ambient display",selection:$orbMode) {
                ForEach(AmbientMode.allCases,id:\.rawValue) { mode in Text(mode.rawValue).tag(mode.rawValue) }
            }
            if orbMode != AmbientMode.menu.rawValue {
                if orbMode == AmbientMode.dock.rawValue {
                    Picker("Screen edge",selection:$right) { Text("Left").tag(false); Text("Right").tag(true) }
                }
                Slider(value:$diameter,in:56...144,step:4) { Text("Orb · \(Int(diameter)) pt") }
                Slider(value:$opacity,in:0.3...1,step:0.05) { Text("Opacity · \(Int((opacity*100).rounded()))%") }
                Toggle("Dim when idle",isOn:$dim)
                Toggle("Reduce orb motion",isOn:$reduced)
                Toggle("Snap after dragging",isOn:$snapping)
                Toggle("Lock position",isOn:$locked)
                Toggle("Hide in full-screen Spaces",isOn:$hideFull)
                Text("Click to listen or finish. Drag to move. Right-click for actions.").font(.caption)
            }
            Text("Control–Option–Space opens chat. Use the sparkle menu to stop or open Settings.").font(.caption)
        }
        LocalSetup()
        Section("Conversation") {
            Button(automatic ? "Start hands-free conversation" : "Dictate and review") { model.presentChat?(); model.beginSession(automatic:automatic) }
            Text("Hands-free sends each turn after a pause. Say “stop listening” to end. Click the orb during a reply to interrupt and listen again. The mic button is for manual review.").font(.caption)
            Toggle("Hands-free for the panel session button",isOn:$automatic)
            Slider(value:$speechPause,in:0.8...3,step:0.05) { Text("Speech pause · \(speechPause,specifier:"%.2f") s") }
            Stepper("Inactivity · \(seconds) seconds",value:$seconds,in:10...30,step:5)
                Toggle("Launch at login", isOn: $launchAtLogin).onChange(of: launchAtLogin) { _, enabled in
                    do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; status = SMAppService.mainApp.status == .requiresApproval ? "Approve FRIDAY in System Settings → General → Login Items." : "Login preference updated." } catch { status = error.localizedDescription; launchAtLogin = SMAppService.mainApp.status == .enabled }
                }

        }
    }
    var intelligence:some View {
            Section("Cloud intelligence") {
                Picker("Provider", selection: $provider) { ForEach(ProviderKind.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }.onChange(of: provider) { _, _ in model.interrupt(); test?.cancel(); test=nil; cloudConsent=false; key = ""; loadModel(); status = ""; checkKey(); model.connection = "Not tested"; free=false }
                Toggle("Enable cloud chat", isOn: $cloudConsent).onChange(of:cloudConsent) { _,enabled in if !enabled { model.interrupt(); test?.cancel(); test=nil } }
                Text("When enabled, your personality instructions, preferred names, chat text and up to 16 recent chat messages go to the selected provider. Local command history stays on this Mac. No files or audio are sent to the inference provider.").font(.caption).foregroundStyle(.secondary)
                if kind == .compatible { Text("Saved server · "+(UserDefaults.standard.string(forKey:"compatibleBase") ?? "Set a base URL in Advanced first")) }
                if kind == .ollama { Text("Local server · 127.0.0.1:11434. Choose an installed local model. No download is started.") }
                else {
                SecureField("New API key (Keychain only)", text: $key)
                HStack {
                    Button("Save key") { do { _ = try kind.base(); let value = key.trimmingCharacters(in: .whitespacesAndNewlines); guard !value.isEmpty else { status = "Enter a key first."; return }; try KeychainStore.save(value, provider: kind); model.interrupt(); model.connection = "Not tested"; test?.cancel(); test=nil; key = ""; checkKey(); status = "Saved securely in Keychain." } catch { key = ""; status = error.localizedDescription } }
                    Button("Remove key") { do { try KeychainStore.save("", provider: kind); model.interrupt(); model.connection = "Disconnected"; test?.cancel(); test=nil; key = ""; checkKey(); status = "Key removed." } catch { status = error.localizedDescription } }
                }

                }
            Toggle("I’ve verified local or free access",isOn:$free).onChange(of:free){ _,v in if !v { model.interrupt(); test?.cancel(); test=nil } }
            if kind != .ollama { Text(presence) }
            Button("Discover models") { connect(discover:true) }.disabled(test != nil)
            Text("Discovery contacts the selected server with its saved key. A listing does not guarantee free access.").font(.caption)
            Text(model.connection)
            Button(test == nil ? "Test Connection" : "Cancel test") {
                if let test { test.cancel(); self.test=nil; model.connection="Cancelled" } else { connect() }
            }.disabled(!free)
            Text("Tests the saved model with a short, generic prompt. No history is included.").font(.caption)
        }
    }
    @ViewBuilder var advanced:some View {
        Section("Ambient diagnostics") {
            Toggle("Show display-link interval and interaction",isOn:$metrics)
            Toggle("Use plain static orb",isOn:$simple)
            Text("Local only. Timing shows callback intervals, not presented frames.").font(.caption)
        }
        Section("Advanced") {
                if kind == .compatible {
                    TextField("HTTPS base ending in /v1",text:$endpoint)
                    Button("Save endpoint") {
                        do {
                            let base = try kind.base(endpoint).absoluteString; cloudConsent=false
                            model.interrupt(); test?.cancel(); test=nil; free=false; choices=[]; key=""
                            UserDefaults.standard.set(base,forKey:"compatibleBase")
                            model.connection="Not tested"; checkKey(); status="Saved. Add a key for this endpoint under Intelligence."
                        } catch { status=error.localizedDescription }
                    }
                    Text("Keys are scoped by endpoint. Only the current message and personality are sent. Remove old keys before switching servers.").font(.caption)
                }
                if !choices.isEmpty { Menu("Choose discovered model") { ForEach(choices,id:\.self) { choice in Button(choice){modelID=choice} } } }
                TextField("Model ID", text: $modelID)
                Button("Save model") { let value = modelID.trimmingCharacters(in: .whitespacesAndNewlines); guard !value.isEmpty, kind != .openRouter || value == "openrouter/free" || value.hasSuffix(":free") else { status = "Choose openrouter/free or a :free model."; return }; model.interrupt(); test?.cancel(); test=nil; UserDefaults.standard.set(value, forKey: "model.\(kind.rawValue)"); free=false; model.connection="Not tested"; status = "Model saved. Confirm free access in Intelligence." }
                Stepper("Completion budget · \(budget) tokens",value:$budget,in:1024...16384,step:1024)
                Text("Higher limits allow longer responses. On confirmed free access, a completed stream without visible text may be retried once without streaming.").font(.caption)
                Text("NVIDIA default: nvidia/nemotron-3.5-lightning-30b-a3b. Use only free hosted access. Free quotas and availability are controlled by the provider; FRIDAY does not purchase credits or fall back to paid models.").font(.caption).foregroundStyle(.secondary)
            }

    }
    var privacy:some View {
        Section("Privacy") {
                Toggle("Disable microphone in FRIDAY",isOn:$noMic).onChange(of:noMic) { _,disabled in if disabled { model.stopPressed() } }
                Text(VoiceController.permissionSummary)
                Button("Check speech and microphone permissions") { Task { status = await VoiceController.requestPermissions() } }.disabled(noMic)
                Toggle("Allow Apple remote speech recognition if on-device is unavailable", isOn: $remoteSpeech).onChange(of:remoteSpeech) { _,_ in model.interrupt() }

            Toggle("Save conversations on this Mac",isOn:Binding(get:{!noHistory},set:{ enabled in
                noHistory = !enabled
                model.changeRetention()
            }))
            Text("Turning history off clears the current view. Previously saved messages remain until deleted. Relaunch to reload saved messages when enabled. No telemetry.")
            Button("Export selected messages…") { exportHistory = true }.disabled(model.messages.isEmpty)
                .sheet(isPresented:$exportHistory){ HistoryExport(messages:model.messages) }
            Button("Reset preferences…") { reset = true }
                .alert("Reset preferences and forget approved actions?",isPresented:$reset) {
                    Button("Reset",role:.destructive) {
                        model.stopPressed(); test?.cancel(); test=nil; key=""
                        let d = UserDefaults.standard
                        if let id = Bundle.main.bundleIdentifier {
                            for k in (d.persistentDomain(forName:id) ?? [:]).keys where !k.hasPrefix("NS") && !["welcomeDone","noHistory","disableMic","compatibleBase","elDay","elUsed"].contains(k) { d.removeObject(forKey:k) }
                        }
                        model.muted = false; model.connection = "Not tested"; loadModel()
                        status = "Preferences reset. History, microphone blocks, compatible server address and Keychain retained."
                    }
                    Button("Cancel",role:.cancel){}
                } message: { Text("Keeps history, keychain, compatible server address, login item and microphone block. Review Privacy and Intelligence separately.") }
            Text("Apple may receive audio only if local recognition is unavailable and this switch is on. Sessions require explicit activation. When enabled, history retains the latest 200 messages in SQLite.")
            Button("Delete local conversation history…",role:.destructive){deleteConfirmation=true}
        }
    }
    private func loadModel() { choices=[]; endpoint=UserDefaults.standard.string(forKey:"compatibleBase") ?? ""; modelID = UserDefaults.standard.string(forKey: "model.\(kind.rawValue)") ?? kind.defaultModel }
}

private final class Grip: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
private struct DragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) {}
}
private final class ImmediateButton: NSButton {
    var actionBlock: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc func invoke() { let start = CACurrentMediaTime(); actionBlock(); UIProbe.commit(toolTip == "Settings" ? "settings" : "button",start) }
}
private struct IconControl: NSViewRepresentable {
    let symbol: String
    let title: String
    let action: () -> Void
    func makeNSView(context: Context) -> ImmediateButton {
        let b = ImmediateButton()
        b.title = ""; b.isBordered = false; b.imagePosition = .imageOnly
        b.target = b; b.action = #selector(ImmediateButton.invoke)
        b.contentTintColor = .white
        return b
    }
    func updateNSView(_ b: ImmediateButton, context: Context) {
        b.actionBlock = action; b.toolTip = title; b.setAccessibilityLabel(title)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        b.setAccessibilityIdentifier(symbol)
    }
}

struct Studio: View {
    @ObservedObject var model: AssistantModel
    let demo: Bool
    @State private var selection: AssistantState = .idle
    @State private var playing = true
    @Environment(\.controlActiveState) private var focus
    var body: some View {
        let state = demo ? (model.previewState ?? selection) : model.state
        VStack(spacing:14) {
            HStack {
                Text("F R I D A Y").tracking(3)
                Spacer()
                Text(demo ? "OFFLINE PREVIEW" : "LIVE SESSION").foregroundStyle(state.tint)
            }.font(.system(size:12,weight:.medium,design:.monospaced))
            Spacer()
            Group { if demo { EnergyOrb(state:state,active:focus != .inactive,level:0.65) } else { MeterOrb(meter:model.meter,state:state,active:focus != .inactive) } }.aspectRatio(1,contentMode:.fit)
            Text(!demo && model.preparing ? "Preparing microphone…" : state.rawValue).font(.system(size:29,weight:.light)).foregroundStyle(state.tint)
                .accessibilityLabel(demo ? "Preview state: \(state.rawValue)" : model.preparing ? "Input status: Preparing microphone" : "Assistant status: \(state.rawValue)")
            if demo {
                HStack {
                    Button(playing ? "Pause" : "Play") { playing.toggle() }
                    Picker("Preview",selection:Binding(get:{state},set:{selection = $0; playing = false})) {
                        ForEach(AssistantState.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.frame(width:240)
                }
            } else {
                StreamText(stream:model.stream,fallback:model.messages.last?.content ?? model.greeting)
                HStack {
                    TextField("Ask FRIDAY",text:$model.input).onSubmit { model.submit() }
                    if model.pending != nil {
                        Button("Review in panel") { NSApp.keyWindow?.close() }
                    } else {
                        Button("Send") { model.submit() }.disabled(model.busy)
                        Button(model.state == .listening ? "Finish" : "Mic") { model.toggleListening() }.disabled(model.busy)
                            .accessibilityLabel(model.preparing ? "Cancel microphone startup" : model.state == .listening ? "Finish dictation" : "Start dictation")
                            .accessibilityValue(model.preparing ? "Preparing microphone" : model.state == .listening ? "Listening" : model.busy ? "Busy" : "Ready")
                    }
                    Button("Stop") { model.stopPressed() }
                }.buttonStyle(.plain).textFieldStyle(.plain).padding(16).background(.ultraThinMaterial,in:Capsule()).frame(maxWidth:570)
            }
            Spacer()
        }.padding(32).frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(RadialGradient(colors:[Color(red:0.04,green:0.085,blue:0.16),Color(red:0.009,green:0.017,blue:0.037)],center:.center,startRadius:0,endRadius:430))
        .preferredColorScheme(.dark)
        .task(id:playing) {
            guard demo && playing && !CommandLine.arguments.contains("--capture-tour") else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
                selection = AssistantState.allCases[(Int(selection.index)+1)%AssistantState.allCases.count]
            }
        }
    }
}

struct Pronunciation:View {
    let word:String
    @AppStorage var sound:String
    init(word:String,sound:String) { self.word=word; _sound=AppStorage(wrappedValue:sound,"pron."+word) }
    var body:some View { TextField(word,text:$sound) }
}
struct MeterOrb:View {
    @ObservedObject var meter:Meter
    let state:AssistantState
    let active:Bool
    var body:some View { EnergyOrb(state:state,active:active,level:meter.value) }
}
@MainActor final class OrbFeedback:ObservableObject {
    @Published var hover = false
    @Published var pressed = false
}

// Render the existing field once at the backing scale. Only the inner texture
// rotates. The transparent window and the controls have no animation transform.
struct IdleTexture:NSViewRepresentable {
    let size:CGFloat
    let motion:Bool
    @Environment(\.displayScale) var scale
    final class Host:NSView {
        let art = CALayer()
        var pixels:CGFloat = 0
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            art.bounds = bounds
            art.position = CGPoint(x:bounds.midX,y:bounds.midY)
            CATransaction.commit()
        }
    }
    func makeNSView(context:Context) -> Host {
        let host = Host()
        host.wantsLayer = true
        host.layer?.addSublayer(host.art)
        return host
    }
    func updateNSView(_ host:Host,context:Context) {
        let layer = host.art
        if size > 0 && (host.pixels != size*scale || layer.contentsScale != scale) {
            let renderer = ImageRenderer(content:CoreField(time:1,phase:0,level:0).frame(width:size,height:size).environment(\.colorScheme,.dark))
            renderer.scale = scale
            guard let texture = renderer.cgImage else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contentsScale = scale
            layer.contents = texture
            CATransaction.commit()
            host.pixels = size*scale
        }
        if !motion { layer.removeAllAnimations(); return }
        guard layer.animation(forKey:"orbit") == nil else { return }
        let rotation = CABasicAnimation(keyPath:"transform.rotation.z")
        rotation.byValue = 2*Double.pi
        rotation.duration = 38
        rotation.beginTime = layer.convertTime(CACurrentMediaTime(),from:nil)
        rotation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy:38)
        rotation.repeatCount = .infinity
        layer.add(rotation,forKey:"orbit")
        let pulse = CABasicAnimation(keyPath:"opacity")
        pulse.fromValue = 0.82
        pulse.toValue = 1
        pulse.duration = 2.4
        pulse.beginTime = rotation.beginTime
        pulse.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy:4.8)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
        layer.add(pulse,forKey:"breathing")
    }
}

struct Ambient:View {
    @ObservedObject var model:AssistantModel
    @ObservedObject var feedback:OrbFeedback
    @AppStorage("dim") var dim = true
    @AppStorage("orbOpacity") var opacity = 1.0
    @AppStorage("orbReduced") var reduced = false
    @AppStorage("orbSimple") var simple = false
    @Environment(\.accessibilityReduceMotion) var still
    var body:some View {
        let plain = simple || CommandLine.arguments.contains("--plain-orb")
        let idle = model.state == .idle
        let mic = model.state == .listening || model.preparing
        ZStack {
            Circle().fill(plain ? Color.teal : Color.black.opacity(0.92))
            Group { if !plain {
                if idle && !CommandLine.arguments.contains("--legacy-orb") {
                    GeometryReader { g in
                        IdleTexture(size:min(g.size.width,g.size.height),motion:model.orbVisible && !reduced && !still && !ProcessInfo.processInfo.isLowPowerModeEnabled)
                    }
                } else if reduced || still {
                    CoreField(time:1,phase:model.state.index,level:0)
                } else {
                    MeterOrb(meter:model.meter,state:model.state,active:model.orbVisible)
                }
            }
            }.animation(reduced || still ? nil : .easeInOut(duration:0.18),value:idle)
            if mic {
                Circle().stroke(.orange,lineWidth:3).padding(2)
                Image(systemName:"mic.fill").foregroundStyle(.orange)
            } else if feedback.hover {
                Image(systemName:model.working ? "stop.fill":"mic.fill")
            }
            if feedback.pressed { Circle().stroke(.white,lineWidth:2).padding(2) }
        }.foregroundStyle(.white).clipShape(Circle())
        .opacity(mic ? 1 : opacity * (dim && !feedback.hover && idle ? 0.78 : 1))
        .allowsHitTesting(false)
    }
}

struct LocalSetup:View {
    @State private var label = ""
    @State private var note = ""
    @State private var saved:[String] = []
    private var alias:String { label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() }
    private func reload() {
        saved = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("folder.") || $0.hasPrefix("shortcut.") }.sorted()
    }
    var body:some View {
        Section("Local actions") {
            TextField("Folder alias or exact Shortcut name",text:$label)
            Text("Use letters A–Z, numbers, spaces, underscores or hyphens. Only approve shortcuts you trust.").font(.caption)
            HStack {
                Button("Choose folder or project…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url {
                        do {
                            let data = try url.bookmarkData(options:[.withSecurityScope,.securityScopeAllowOnlyReadAccess],includingResourceValuesForKeys:nil,relativeTo:nil)
                            UserDefaults.standard.set(data,forKey:"folder."+alias)
                            note = "Try “open folder "+alias+"”"; reload()
                        } catch { note = "Could not remember this folder." }
                    }
                }
                Button("Approve Shortcut") {
                    UserDefaults.standard.set(label.trimmingCharacters(in:.whitespacesAndNewlines),forKey:"shortcut."+alias)
                    note = "Try “run shortcut "+alias+"”"; reload()
                }
            }.disabled(!CommandRouter.validLabel(alias))
            if !note.isEmpty { Text(note) }
            ForEach(saved,id:\.self) { item in HStack {
                Text(item); Spacer()
                Button("Forget") { UserDefaults.standard.removeObject(forKey:item); reload() }
            } }
        }.onAppear { reload() }
    }
}

struct Welcome:View {
    @ObservedObject var model:AssistantModel
    let settings:()->Void
    let done:(Bool)->Void
    @State var step = 0
    @AppStorage("personName") var name = ""
    @AppStorage("addressMode") var address = AddressMode.none.rawValue
    @AppStorage("orbMode") var mode = AmbientMode.floating.rawValue
    @AppStorage("voiceID") var voice = ""
    @State var result = ""
    let titles = ["Meet FRIDAY","What should I call you?","Choose a form of address","Hear a local voice","Connect an AI provider","Your microphone","Where should I appear?","Try a local command"]
    var body:some View {
        VStack(spacing:18) {
            HStack {
                Text("F R I D A Y").tracking(3)
                Spacer()
                Text("\(step+1) / 8")
            }.font(.caption.monospaced()).foregroundStyle(.cyan)
            ProgressView(value:Double(step+1),total:8).tint(.cyan)
            Spacer()
            EnergyOrb(state:model.state,active:true).frame(width:140,height:140)
            Text(titles[step]).font(.title.bold())
            Group {
                switch step {
                case 0: Text("Check your Mac, open apps and run approved actions. Start locally, without an account or a key.")
                case 1: TextField("Preferred name (optional)",text:$name).textFieldStyle(.roundedBorder)
                case 2: Picker("Address",selection:$address) { ForEach(AddressMode.allCases,id:\.rawValue){ Text($0.rawValue).tag($0.rawValue) } }
                case 3:
                    Picker("Voice",selection:$voice) {
                        Text("Automatic").tag("")
                        ForEach(AppleOutput.voices,id:\.identifier){ Text($0.name+" · "+$0.language).tag($0.identifier) }
                    }
                    Button(model.state == .speaking ? "Stop" : "Preview voice") { if model.state == .speaking { model.interrupt() } else { model.voice.speak("Hello. I'm ready when you are.") } }.disabled(model.muted)
                        .accessibilityLabel(model.state == .speaking ? "Stop voice preview" : "Preview selected local voice")
                case 4:
                    Text("Optional. Only enable a trusted local or free provider. Close Settings to return here.")
                    Button("Open Intelligence",action:settings)
                case 5:
                    Text(result.isEmpty ? "Optional. Grant permission now or wait until your first voice command. This step does not start recording." : result)
                    Button("Check permissions") { Task { result = await VoiceController.requestPermissions() } }
                case 6: Picker("Display",selection:$mode) { ForEach(AmbientMode.allCases,id:\.rawValue){ Text($0.rawValue).tag($0.rawValue) } }
                default: Text("Ask for the time, or press Control–Option–Space later to open chat. Settings are in the sparkle menu.")
                }
            }.frame(maxWidth:420).multilineTextAlignment(.center)
            Spacer()
            HStack {
                Button("Skip setup") { done(false) }
                Spacer()
                if step > 0 { Button("Back"){model.interrupt(); step -= 1} }
                Button(step == 7 ? "Ask for the time" : "Continue") {
                    if step == 7 { done(true) } else { model.interrupt(); step += 1 }
                }.buttonStyle(.borderedProminent).tint(.cyan).keyboardShortcut(.defaultAction)
            }
        }.padding(32).frame(width:600,height:560)
        .background(LinearGradient(colors:[Color(red:0.03,green:0.09,blue:0.16),.black],startPoint:.topLeading,endPoint:.bottomTrailing)).preferredColorScheme(.dark)
    }
}

struct HistoryExport:View {
    let messages:[ChatMessage]
    @Environment(\.dismiss) var dismiss
    @State private var selected:Set<UUID> = []
    @State private var error = ""
    var body:some View {
        VStack {
            Text("Select messages to save as plain text").font(.headline)
            List(messages,selection:$selected) { message in Text(message.role+" · "+message.content).lineLimit(2).tag(message.id) }
            Text(error)
            HStack {
                Button("Cancel"){dismiss()}
                Button("Save selected (\(selected.count))") {
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "FRIDAY.txt"
                    guard panel.runModal() == .OK,let url = panel.url else { return }
                    do {
                        try messages.filter{selected.contains($0.id)}.map{$0.role+": "+$0.content}.joined(separator:"\n\n").write(to:url,atomically:true,encoding:.utf8)
                        dismiss()
                    } catch { self.error = "Could not save this file." }
                }.disabled(selected.isEmpty)
            }
        }.padding().frame(width:510,height:430)
    }
}

import MetalKit

// Geometry stays on the GPU. SwiftUI only supplies semantic changes and audio level.
private struct MetalField:NSViewRepresentable {
    let pipeline:OrbPipeline
    let state:AssistantState
    let level:Double
    let fps:Int
    func makeNSView(context:Context)->OrbGPUView { OrbGPUView(pipeline) }
    func updateNSView(_ view:OrbGPUView,context:Context) {
        view.transition(to:Float(state.index))
        view.target = Float(level)
        view.preferredFramesPerSecond = fps
    }
    static func dismantleNSView(_ view:OrbGPUView, coordinator:()) { view.isPaused = true }
}

final class OrbPipeline:Sendable {
    let queue:any MTLCommandQueue
    let program:any MTLRenderPipelineState
    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source:Self.source,options:nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name:"field")
        d.fragmentFunction = lib.makeFunction(name:"light")
        let color = d.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.destinationRGBBlendFactor = .one
        color.destinationAlphaBlendFactor = .one
        guard let pipeline = try? device.makeRenderPipelineState(descriptor:d) else { return nil }
        queue = commands
        program = pipeline
    }
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 pos [[position]]; float4 tint; float2 local; float seed; };
    vertex Vertex field(uint v [[vertex_id]], uint j [[instance_id]], constant float4& p [[buffer(0)]],
                        constant uint& pass [[buffer(1)]], constant float4& motion [[buffer(2)]]) {
        float t=p.x, side=p.w;
        int s=int(p.y);
        float k=mix(1.,0.,motion.y);
        int old=int(motion.x);
        float think=(old==2)*k+(s==2)*motion.y, run=(old==3)*k+(s==3)*motion.y;
        float done=(old==5)*k+(s==5)*motion.y, cancel=(old==6)*k+(s==6)*motion.y;
        float fault=(old==7)*k+(s==7)*motion.y;
        float wave=(s==1||s==4) ? .15+p.z : 0.;
        float3 palette[]={float3(.1,.85,1),float3(.1,1,.8),float3(.7,.48,1),float3(1,.57,.1),
                          float3(.28,.72,1),float3(.2,1,.82),float3(.36,.34,1),float3(1,.16,.4),float3(.5)};
        float3 c=mix(palette[old],palette[s],motion.y), indigo=float3(.36,.34,1);
        float alpha=1, seed=0;
        float2 xy, local=0;
        uint n=side>360 ? 180:60, bands=side>360 ? 20:12;
        float2 corner=float2(v%2,v/2)*2-1;
        if(pass==0) {
            xy=local=corner;
            seed=.13+wave*.07+think*.08;
        } else if(pass==3) {
            float a=float(j)*2.39996+motion.z+t*.02+motion.w;
            xy=float2(cos(a),-sin(a))*.71*sqrt(float(j+1)/220)*(.96+.26*sin(a*3+t*.4));
            local=corner; xy+=corner*max(1.4/side,.003);
            alpha=.52;
        } else if(pass==4) {
            float a=float(j)*2.1+t*(j==1 ? -1:1)*(.6+run*2)+float(v/2)/64*(.65+run*2+done*1.4);
            xy=float2(cos(a),-sin(a))*(.71*(1.23+float(j)*.05)+(float(v%2)*2-1)*2/side);
            alpha=.65;
        } else {
            uint k=pass==1 ? j:j/(n/3), i=pass==1 ? v/2:(j%(n/3))*3+(3-k%3)%3;
            float b=float(k)*6.283185/bands,u=float(i)*6.283185/n;
            float a=u+motion.z;
            float dep=cos(b+2*u+t*.4), tilt=sin(b+t*.3)*.32+run*.55;
            float r=.88+.023*sin(t*1.5)-think*.17-cancel*.32+done*.1+.095*dep;
            r+=(sin(3*u+b+t*.7)*.15+cos(5*u-b+t*.4)*.08)*(.6+think);
            r+=wave*.19*sin(7*u-5*t+b)+fault*.075*sin(17*u+b+t*6)+.12*done*sin(b-t*3);
            xy=.71*float2(cos(a)*r+fault*sign(sin(a))*.14,-sin(a)*r*(1-tilt*tilt)-cos(a)*tilt*.42);
            if(pass==1) {
                if(k%3==0) c=indigo;
                xy+=float2(cos(a),-sin(a))*(float(v%2)*2-1)*max(1./side,.0013);
                alpha=.13;
            } else {
                uint h=(i+k*5)%4;
                if(h==1) c=indigo;
                if(h==2) c=float3(1);
                local=corner; xy+=corner*max(1.5/side,.0035)*(1.3+dep*.65);
                alpha=.65;
            }
        }
        return {float4(xy,0,1),float4(c*alpha,alpha),local,seed};
    }
    fragment float4 light(Vertex in [[stage_in]]) {
        float d=length(in.local);
        if(in.seed>0) {
            float glow=mix(.36,.05,smoothstep(0.,.4,d))+.13*smoothstep(.4,.7,d);
            float core=1-smoothstep(0.,in.seed,d);
            float alpha=min(1.,glow*(1-smoothstep(.7,1.,d))+core);
            return float4(mix(in.tint.rgb,float3(1),pow(core,3.))*alpha,alpha);
        }
        return in.tint*(1-smoothstep(.53,1.,d));
    }
    """
}

@MainActor final class OrbResources:ObservableObject {
    static let shared = OrbResources()
    @Published var pipeline:OrbPipeline?
    private init() {
        guard !CommandLine.arguments.contains("--canvas") else { return }
        Task {
            pipeline = await Task.detached(priority:.utility) { OrbPipeline() }.value
        }
    }
}

final class OrbGPUView:MTKView {
    let pipeline:OrbPipeline
    var target:Float = 0
    private var phase:Float = 0, previous:Float = 0, spin:Float = 0, drift:Float = 0
    private var changed = CACurrentMediaTime(), last = CACurrentMediaTime()
    func transition(to next:Float) {
        guard next != phase else { return }
        previous = phase
        phase = next
        changed = CACurrentMediaTime()
    }
    private var level:Float = 0
    private let epoch = CACurrentMediaTime()
    init(_ resource:OrbPipeline) {
        pipeline = resource
        super.init(frame:.zero,device:resource.queue.device)
        layer?.isOpaque = false
        clearColor = MTLClearColorMake(0,0,0,0)
    }
    required init(coder:NSCoder) { fatalError() }
    override var isOpaque:Bool { false }
    override func draw(_ rect:NSRect) {
        guard window?.occlusionState.contains(.visible) == true, drawableSize.width > 0,
              let buffer = pipeline.queue.makeCommandBuffer(), let descriptor = currentRenderPassDescriptor,
              let drawable = currentDrawable, let encoder = buffer.makeRenderCommandEncoder(descriptor:descriptor) else { return }
        level += (target-level)*0.25
        let side = Float(min(drawableSize.width,drawableSize.height))
        let now = CACurrentMediaTime()
        let dt = Float(min(now-last,0.05))
        last = now
        let rate:Float = phase == 2 ? 1.3 : phase == 3 ? 1 : phase == 6 ? -0.4 : 0.2
        spin += rate*dt
        drift += ((phase == 2 ? 1.5 : 0.2)-rate)*dt
        var motion = SIMD4<Float>(previous,min(1,Float(now-changed)/0.22),spin,drift)
        var p = SIMD4<Float>(Float(now-epoch),phase,level,side)
        encoder.setRenderPipelineState(pipeline.program)
        encoder.setVertexBytes(&p,length:16,index:0)
        encoder.setVertexBytes(&motion,length:16,index:2)
        let n = side > 360 ? 180:60, bands = side > 360 ? 20:12
        func strip(_ pass:UInt32,_ count:Int,_ instances:Int) {
            var pass = pass
            encoder.setVertexBytes(&pass,length:4,index:1)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:count,instanceCount:instances)
        }
        strip(0,4,1)
        strip(1,(n+1)*2,bands)
        strip(2,4,n/3*bands)
        strip(3,4,220)
        strip(4,130,3)
        encoder.endEncoding()
        #if WORKLOAD
        drawable.addPresentedHandler { d in
            let stamp = d.presentedTime
            Task { @MainActor in FrameClock.presented.append(stamp) }
        }
        #endif
        buffer.present(drawable)
        buffer.commit()
    }
}

private struct ElevenSettings:View {
    let model:AssistantModel
    @AppStorage("elStatus") var result = ""
    @AppStorage("elUsed") var used = 0
    @AppStorage("elDay") var day = 0
    @AppStorage("elVoice") var voice = ""
    @AppStorage("elModel") var engine = "eleven_flash_v2_5"
    @AppStorage("elConsent") var consent = false
    @AppStorage("elFree") var free = false
    @AppStorage("elLimit") var limit = 1000
    @AppStorage("elCustom") var custom = false
    @AppStorage("elStability") var stability = 0.5
    @AppStorage("elSimilarity") var similarity = 0.75
    @AppStorage("elSpeed") var rate = 1.0
    @AppStorage("elStyle") var style = 0.0
    @State private var secret = ""
    @State private var status = ""
    var body:some View {
        Section("ElevenLabs · optional cloud speech") {
            Text("When enabled, spoken reply text goes to ElevenLabs. No microphone audio or chat history is attached. Local voices take over if unavailable.").font(.caption)
            HStack {
                SecureField("ElevenLabs API key",text:$secret)
                Button("Save key") {
                    let value = secret.trimmingCharacters(in:.whitespacesAndNewlines)
                    secret = ""
                    guard !value.isEmpty else { return }
                    model.interrupt()
                    Task {
                        do {
                            try await Task.detached { try KeychainStore.save(value,account:"ElevenLabs.TTS") }.value
                            status = "Key saved in Keychain"
                        } catch { status = "Could not save key. Check Keychain access." }
                    }
                }.disabled(secret.isEmpty)
                Button("Remove") {
                    model.interrupt(); consent = false; free = false; secret = ""
                    do { try KeychainStore.save("",account:"ElevenLabs.TTS"); status = "Key removed" }
                    catch { status = "Keychain unavailable" }
                }
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
            TextField("Voice ID",text:$voice)
                .onChange(of:voice) { _,_ in model.interrupt(); result = "" }
            Picker("Model",selection:$engine) {
                Text("Flash v2.5 · fast").tag("eleven_flash_v2_5")
                Text("Multilingual v2 · expressive").tag("eleven_multilingual_v2")
            }
            .onChange(of:engine) { _,_ in model.interrupt(); result = "" }
            Toggle("I confirm free access with no paid overages",isOn:$free)
                .onChange(of:free) { _,ok in if !ok { consent = false; model.interrupt() } }
            Toggle("Enable ElevenLabs cloud speech",isOn:$consent)
                .disabled(!free || voice.isEmpty)
                .onChange(of:consent) { _,ok in if !ok { model.interrupt() } }
            Stepper("Local daily limit · \(limit) characters",value:$limit,in:0...10000,step:100)
            Text("Estimated today · \(day == ElevenService.today() ? used:0) / \(limit) characters, UTC. Failed requests may count. Test Voice uses up to \(ElevenOptions.sample.count) characters.").font(.caption)
            HStack {
                Button("Test Voice") {
                    model.interrupt()
                    result = "Checking free access and voice…"
                    model.voice.testVoice()
                }.disabled(!free || !consent || model.muted || voice.isEmpty)
                    .accessibilityLabel("Test ElevenLabs voice")
                    .accessibilityValue(result.isEmpty ? "Not tested" : result)
                Button("Stop") { model.interrupt(); result = "" }
                    .accessibilityLabel("Stop voice test")
                Text(result).font(.caption)
                    .accessibilityLabel(result.isEmpty ? "Voice test status: Not tested" : "Voice test status: \(result)")
            }
            Toggle("Adjust voice settings",isOn:$custom)
            if custom {
                Slider(value:$stability,in:0...1) { Text("Stability") }
                Slider(value:$similarity,in:0...1) { Text("Similarity") }
                Slider(value:$rate,in:0.7...1.2) { Text("Speed") }
                Slider(value:$style,in:0...1) { Text("Style if supported") }
            } else { Text("Using the voice’s provider defaults.").font(.caption) }
        }.task { status = await Task.detached { KeychainStore.presence(account:"ElevenLabs.TTS") }.value }
        .onDisappear { secret = "" }
    }
}
