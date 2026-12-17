import SwiftUI
import AppKit
import Carbon
import Combine

final class FirstHost<Content: View>: NSHostingView<Content> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
@MainActor enum UIProbe {
    static let enabled = CommandLine.arguments.contains("--profile-ui")
    static var last:Double?
    static var samples:[Double] = []
    static func log(_ line:String) {
        guard enabled else { return }
        DispatchQueue.global(qos:.utility).async {
            if let f = fopen(NSTemporaryDirectory()+"friday031.txt","a") { fputs(line+"\n",f); fclose(f) }
        }
    }
    static func tick(_ state:AssistantState) {
        guard enabled, samples.count < 180 else { return }
        guard state != .idle && state != .offline else { last = nil; return }
        let now = CACurrentMediaTime()
        if let last, now-last > 0.005 { samples.append((now-last)*1000) }
        last = now
        if samples.count == 180 { log(samples.map{"frame "+String($0)}.joined(separator:"\n")) }
    }
    static func commit(_ label:String,_ start:Double) {
        guard enabled else { return }
        DispatchQueue.main.async {
            for w in NSApp.windows where w.isVisible {
                w.contentView?.layoutSubtreeIfNeeded()
                w.displayIfNeeded()
            }
            CATransaction.flush()
            log(label+" "+String((CACurrentMediaTime()-start)*1000))
        }
    }
}
final class FloatingPanel: NSPanel {
    override func sendEvent(_ event:NSEvent) {
        guard UIProbe.enabled, [.leftMouseUp,.keyDown,.scrollWheel].contains(event.type) else { super.sendEvent(event); return }
        let start = CACurrentMediaTime(), kind = event.type.rawValue
        super.sendEvent(event)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.contentView?.layoutSubtreeIfNeeded()
            self.displayIfNeeded()
            CATransaction.flush()
            let ms = (CACurrentMediaTime()-start)*1000
            let line = "event \(kind) \(ms)\n"
            DispatchQueue.global(qos:.utility).async {
                let path = NSTemporaryDirectory()+"friday031.txt"
                if let f = fopen(path,"a") { fputs(line,f); fclose(f) }
            }
        }
    }
 override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false } }

#if !ORB_CHECK
@main struct FridayApp: App {
    @NSApplicationDelegateAdaptor(FridayDelegate.self) var delegate
    var body: some Scene { Settings { EmptyView() } }
}
#endif
@MainActor final class FridayDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AssistantModel()
    private var statusItem: NSStatusItem!
    private var orb:AmbientPanel?
    private var ambientRequested = false
    private var presentationObserver:NSKeyValueObservation?
    private var panel: NSPanel!
    private var studio: NSWindow?
    private var cachedFocus:NSWindow?
    private var welcome:NSWindow?
    private var settingsWindow: NSWindow?
    private var micSubscription:AnyCancellable?
    private var expansionSubscription: AnyCancellable?
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey:"welcomeDone"), defaults.object(forKey:"addressMode") != nil,
           let legacy = Bundle.main.object(forInfoDictionaryKey:"LegacyProfile") as? [String:String] {
            if defaults.string(forKey:"personName")?.nonempty == nil { defaults.set(legacy["name"],forKey:"personName") }
            if defaults.string(forKey:"addressMode") == legacy["name"] { defaults.set(AddressMode.personal.rawValue,forKey:"addressMode") }
            let words = legacy.keys.filter{$0 != "name"}.sorted()
            defaults.set(words,forKey:"speechWords")
            for word in words where defaults.object(forKey:"pron."+word) == nil { defaults.set(legacy[word],forKey:"pron."+word) }
            defaults.set(true,forKey:"welcomeDone")
        }
        UserDefaults.standard.register(defaults:["addressMode":AddressMode.none.rawValue,"sessionSeconds":20,"orbRight":true,"orbSnap":true,"orbSize":72.0,"dim":true])
        model.presentChat = { [weak self] in self?.settingsWindow?.orderOut(nil); self?.showPanel() }
        model.ambient = { [weak self] in self?.showOrb() }
        NotificationCenter.default.addObserver(self,selector:#selector(adjustOrb),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(adjustOrb),name:Notification.Name("orbResize"),object:nil)
        presentationObserver = NSApp.observe(\.currentSystemPresentationOptions,options:[.new]) { [weak self] _,_ in
            Task { @MainActor [weak self] in
                guard UserDefaults.standard.bool(forKey:"orbHideFull") else { return }
                self?.adjustOrb()
            }
        }
        NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.model.stopPressed() }; return nil }
            return e
        }
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "FRIDAY")
        micSubscription = model.$state.map { $0 == .listening }.removeDuplicates().sink { [weak self] live in
            self?.statusItem.button?.image = NSImage(systemSymbolName:live ? "mic.fill" : "sparkle",accessibilityDescription:live ? "FRIDAY listening" : "FRIDAY")
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide FRIDAY  ⌃⌥Space", action: #selector(togglePanel), keyEquivalent: "")
        menu.addItem(withTitle:"Ambient orb",action:#selector(showOrb),keyEquivalent:"o")
        menu.addItem(withTitle:"Open conversation",action:#selector(openChat),keyEquivalent:"")
        menu.addItem(withTitle:"Start hands-free conversation",action:#selector(startSession),keyEquivalent:"")
        menu.addItem(withTitle:"Stop interaction",action:#selector(endSession),keyEquivalent:"")
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle:"Focus window",action:#selector(focusWindow),keyEquivalent:"")
        menu.addItem(withTitle:"Preview all states",action:#selector(preview),keyEquivalent:"")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit FRIDAY", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items { item.target = self }
        statusItem.menu = menu
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 650), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isFloatingPanel = true; panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isMovableByWindowBackground = false; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = FirstHost(rootView: ConversationView(model: model, settings: { [weak self] in self?.showSettings() }, hide: { [weak self] in self?.hidePanel() }))
        (panel.contentView as? FirstHost<ConversationView>)?.sizingOptions = []
        if let origin = UserDefaults.standard.string(forKey: "panelOrigin") {
            let point = NSPointFromString(origin)
            let frame = NSRect(origin: point, size: NSSize(width: 420, height: 650))
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(frame) }) { panel.setFrameOrigin(point) } else { panel.center() }
        } else { panel.center() }
        expansionSubscription = model.$messages.map { AssistantModel.height($0.count) }.removeDuplicates().receive(on:RunLoop.main).sink { [weak self] height in
            guard let self else { return }
            guard panel.frame.height != height else { return }
            let r = NSRect(x:panel.frame.minX,y:panel.frame.maxY-height,width:420,height:height)
            panel.setFrame(panel.constrainFrameRect(r,to:panel.screen),display:true,animate:false)
        }
        registerShortcut()
        AppleOutput.prepare()
        _ = OrbResources.shared
        Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(550))
            guard let self, !panel.isVisible, !model.working else { return }
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
        }
        // Split first layout across two quiet periods. Never warm during a conversation.
        Task(priority:.utility) { [weak self] in
            try? await Task.sleep(for:.seconds(2))
            guard let self, canWarmWindows else { return }
            prepareSettings()
            try? await Task.sleep(for:.seconds(1))
            guard canWarmWindows, cachedFocus == nil else { return }
            cachedFocus = makeStudio(false)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        if !defaults.bool(forKey:"welcomeDone") && !CommandLine.arguments.contains(where:{ ["--chat","--orb-demo","--focus","--smoke-test"].contains($0) }) {
            showWelcome()
            return
        }
        if CommandLine.arguments.contains("--chat") || CommandLine.arguments.contains("--smoke-test") { showPanel() } else { showOrb() }
        if CommandLine.arguments.contains("--voice-studio") {
            if defaults.object(forKey:"elVoice") == nil, let initial = ProcessInfo.processInfo.environment["FRIDAY_INITIAL_VOICE"] {
                defaults.set(initial,forKey:"elVoice")
            }
            prepareSettings(section:"Voice Studio")
            showSettings()
        }
        if CommandLine.arguments.contains("--orb-demo") { preview() }
        if CommandLine.arguments.contains("--focus") { focusWindow() }
        if CommandLine.arguments.contains("--smoke-test") {
            Task {
                if ProcessInfo.processInfo.environment["FRIDAY_TEST_LOCAL_CAPTURE"] == "1" {
                    await verifyVoiceSession()
                } else { await smokeTest() }
            }
        }
    }
    private func showWelcome() {
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:560),styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        w.isReleasedWhenClosed = false; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        w.contentView = NSHostingView(rootView:Welcome(model:model,settings:{ [weak self] in self?.settingsWindow?.close(); self?.settingsWindow = nil; self?.prepareSettings(section:"Intelligence"); self?.showSettings() },done:{ [weak self] tryTime in
            guard let self else { return }
            model.interrupt(); UserDefaults.standard.set(true,forKey:"welcomeDone")
            welcome?.close(); welcome = nil
            if tryTime { showPanel(); model.input = "What time is it?"; model.submit() } else { showOrb() }
        }))
        welcome = w; w.center(); NSApp.activate(ignoringOtherApps:true); w.makeKeyAndOrderFront(nil)
    }
    private func registerShortcut() {
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<FridayDelegate>.fromOpaque(userData).takeUnretainedValue().togglePanel() }
            return noErr
        }, 1, &spec, pointer, &hotKeyHandler)
        let id = EventHotKeyID(signature: 0x46524459, id: 1)
        let registered = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
        if installed != noErr || registered != noErr { model.notice = "Global shortcut unavailable, possibly already in use. Open FRIDAY from the menu bar." }
    }
    @objc private func togglePanel() {
        if let studio, studio.isVisible { studio.close() } else if panel.isVisible { hidePanel() } else { showPanel() }
        recordPanelState()
    }
    @objc private func openChat() { showPanel() }
    @objc private func startSession() { showPanel(); model.beginSession() }
    @objc private func endSession() { model.stopPressed() }
    @objc private func adjustOrb() {
        guard ambientRequested, let orb, let surface = orb.contentView as? OrbSurface else { return }
        if surface.isTracking {
            surface.deferredLayout = { [weak self] in self?.adjustOrb() }
            return
        }
        let hide = UserDefaults.standard.bool(forKey:"orbHideFull")
        if surface.mode == .menu || (hide && NSApp.currentSystemPresentationOptions.contains(.fullScreen)) {
            if model.preparing || model.state == .listening || model.session { model.stopPressed() }
            hideOrb()
            ambientRequested = true
            return
        }
        let behavior:NSWindow.CollectionBehavior = hide ? [.canJoinAllSpaces,.fullScreenNone] : [.canJoinAllSpaces,.fullScreenAuxiliary]
        if orb.collectionBehavior != behavior { orb.collectionBehavior = behavior }
        surface.restore()
        if !orb.isVisible { orb.orderFrontRegardless() }
        surface.configureProbe()
        model.orbVisible = orb.occlusionState.contains(.visible)
    }
    private func hideOrb() {
        ambientRequested = false
        (orb?.contentView as? OrbSurface)?.suspend()
        model.orbVisible = false
        orb?.orderOut(nil)
    }
    private func dismissStudio() {
        guard let studio else { return }
        self.studio = nil
        studio.delegate = nil
        studio.close()
        model.previewState = nil
    }
    @objc private func showOrb() {
        dismissStudio()
        if orb == nil {
            let w = AmbientPanel(contentRect:NSRect(x:0,y:0,width:72,height:72),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.level = .floating
            w.hidesOnDeactivate = false; w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            w.delegate = self
            w.isMovable = false; w.isFloatingPanel = true
            w.acceptsMouseMovedEvents = true
            w.contentView = OrbSurface(model,chat:{ [weak self] in self?.showPanel() },preferences:{ [weak self] in self?.showSettings() },focus:{ [weak self] in self?.focusWindow() }, hide:{ [weak self] in self?.hideOrb() })
            orb = w
        }
        panel.orderOut(nil)
        model.visible = false
        ambientRequested = true
        adjustOrb()
    }
    private func showPanel() { if let welcome { welcome.makeKeyAndOrderFront(nil); return }; dismissStudio(); hideOrb(); model.visible = true; panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showPanel(); return true }
    private func recordPanelState() {
        guard CommandLine.arguments.contains("--smoke-test") else { return }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("friday-panel-state.txt")
        try? "visible=\(panel.isVisible),expanded=\(panel.isVisible)".write(to: url, atomically: true, encoding: .utf8)
    }
    private func hidePanel() { hideOrb(); model.interrupt(); model.visible = false; panel.orderOut(nil) }
    @objc private func sleeping() { (orb?.contentView as? OrbSurface)?.cancelPress(); model.interrupt(); model.visible = false }
    private var canWarmWindows:Bool {
        model.orbVisible && model.state == .idle && !model.working && settingsWindow?.isVisible != true
    }
    private func prepareSettings(section:String = "General") {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 620), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "FRIDAY Settings"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: FridaySettings(model: model,section:section)); window.center()
            settingsWindow = window
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }
    @objc private func showSettings() {
        prepareSettings()
        settingsWindow?.level = .floating; settingsWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func preview() { presentStudio(true) }
    @objc private func focusWindow() { presentStudio(false) }
    private func presentStudio(_ demo: Bool) {
        dismissStudio(); hideOrb()
        if demo { model.interrupt() }
        panel.orderOut(nil); model.visible = false
        let w = demo ? makeStudio(true) : cachedFocus ?? makeStudio(false)
        if !demo { cachedFocus = w }
        studio = w; w.delegate = self; w.center(); NSApp.activate(ignoringOtherApps:true); w.makeKeyAndOrderFront(nil)
        if demo && CommandLine.arguments.contains("--capture-tour") { Task { await captureTour(w) } }
    }
    private func makeStudio(_ demo:Bool) -> NSWindow {
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:660,height:620),styleMask:[.titled,.resizable,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        w.isReleasedWhenClosed = false
        w.title = demo ? "FRIDAY • Preview" : "FRIDAY • Focus"
        w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        w.collectionBehavior = [.fullScreenPrimary]
        w.minSize = NSSize(width:500,height:480)
        w.contentView = NSHostingView(rootView:Studio(model:model,demo:demo))
        w.contentView?.layoutSubtreeIfNeeded()
        return w
    }
    // Only captures our own preview views. No system screen recording permission.
    private func captureTour(_ window: NSWindow) async {
        let dir = URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("FridayTour03")
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        func capture(_ w:NSWindow,_ name:String) {
            guard let v=w.contentView, let bitmap=v.bitmapImageRepForCachingDisplay(in:v.bounds) else { return }
            v.cacheDisplay(in:v.bounds,to:bitmap)
            try? bitmap.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(name+".png"))
        }
        var times:[Double] = []
        for i in 0..<(CommandLine.arguments.contains("--panels-only") ? 0 : 144) {
            guard window.isVisible else { return }
            let stage = AssistantState.allCases[i/16]
            if i%16 == 0 { model.previewState = stage }
            try? await Task.sleep(for:.milliseconds(95))
            times.append(CACurrentMediaTime())
            capture(window,String(format:"frame%03d",i))
            if i%16 == 10 { capture(window,stage.rawValue) }
        }
        try? times.map{String($0)}.joined(separator:"\n").write(to:dir.appendingPathComponent("timestamps.txt"),atomically:true,encoding:.utf8)
        model.previewState = nil
        window.close()
        panel.orderOut(nil)
        // Blank preview conversation avoids capturing any user history.
        let blank = AssistantModel(preview:true)
        let host = NSHostingView(rootView:ConversationView(model:blank,settings:{},hide:{}))
        let test = NSWindow(contentRect:NSRect(x:0,y:0,width:420,height:430),styleMask:.borderless,backing:.buffered,defer:false)
        test.isReleasedWhenClosed = false
        test.contentView = host
        test.orderFront(nil)
        try? await Task.sleep(for:.milliseconds(300))
        capture(test,"Panel")
        test.isOpaque = false; test.backgroundColor = .clear
        func extra<V:View>(_ view:V,_ name:String,_ width:CGFloat,_ height:CGFloat) async {
            test.contentView = NSHostingView(rootView:view)
            test.setContentSize(NSSize(width:width,height:height))
            try? await Task.sleep(for:.milliseconds(450))
            capture(test,name)
        }
        await extra(Ambient(model:blank,feedback:OrbFeedback()),"Ambient",72,72)
        blank.pending = .volume(30)
        await extra(ConversationView(model:blank,settings:{},hide:{}),"Confirmation",420,430)
        blank.pending = nil
        await extra(Studio(model:blank,demo:false),"Focus",660,620)
        for name in ["General","Intelligence","Voice Studio","Personality","Privacy","Advanced"] {
            await extra(FridaySettings(model:blank,section:name),name,740,620)
        }
        test.close()
        showOrb()
    }
    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === studio else { return }
        studio = nil; model.previewState = nil; model.interrupt(); showPanel()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func windowDidChangeOcclusionState(_ notification: Notification) { let visible = panel.isVisible && panel.occlusionState.contains(.visible)
        if visible != model.visible { model.visible = visible }
        let showing = ambientRequested && orb?.isVisible == true && orb?.occlusionState.contains(.visible) == true
        if showing != model.orbVisible { model.orbVisible = showing } }
    func windowDidMove(_ notification: Notification) { guard notification.object as? NSWindow === panel else { return }; UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "panelOrigin") }
    private var captureCheckDrained = false
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        model.interrupt()
        if captureCheckDrained { return .terminateNow }
        Task { await model.drain(); sender.reply(toApplicationShouldTerminate:true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        model.interrupt()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
    }
    // Explicit installed-build test only. Never submit a transcript or use remote recognition.
    private func verifyVoiceSession() async {
        let output = AppleOutput()
        output.localOnly = true
        let probe = AssistantModel(preview:true,voice:VoiceController(output:output))
        let path = URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("voice-check-\(ProcessInfo.processInfo.processIdentifier).txt")
        var rows = [VoiceController.permissionSummary]
        func record(_ row:String) {
            rows.append(row)
            try? rows.joined(separator:"\n").write(to:path,atomically:true,encoding:.utf8)
        }
        // Drain before entering AppKit's nested termination loop from a main-actor task.
        await model.drain()
        defer {
            probe.interrupt()
            record("finished")
            captureCheckDrained = true
            NSApp.terminate(nil)
        }
        guard !UserDefaults.standard.bool(forKey:"disableMic") else { record("disabled by preference"); return }
        record("checking permissions")
        _ = await VoiceController.requestPermissions()
        record(VoiceController.permissionSummary)
        var buffers = 0
        probe.voice.onTranscript = nil
        probe.voice.onLevel = { [weak probe] _ in
            if probe?.state == .listening { buffers += 1 }
        }
        for i in 0..<6 {
            if i == 3 {
                probe.voice.speak("Ready when you are.")
                try? await Task.sleep(for:.milliseconds(950))
                record("preview active=\(probe.voice.playing) neural=\(output.usedNeural)")
            }
            buffers = 0
            probe.beginSession()
            probe.voice.allowRemote = false
            for _ in 0..<100 where probe.preparing { try? await Task.sleep(for:.milliseconds(40)) }
            try? await Task.sleep(for:.milliseconds(480))
            let listening = probe.state == .listening
            let received = buffers
            let notice = probe.notice
            if i.isMultiple(of:2) { probe.interrupt() } else { probe.stopPressed() }
            try? await Task.sleep(for:.milliseconds(100))
            let stopped = !probe.working && !probe.session && probe.state != .listening
            record("cycle \(i+1) listening=\(listening) buffers=\(received) stopped=\(stopped) \(notice)")
            if !listening { break }
        }
    }
    // Explicit developer mode: read-only local diagnostics; no microphone, key or network requests.
    private func smokeTest() async {
        var lines = ["FRIDAY runtime smoke test", "bundle=\(Bundle.main.bundleIdentifier ?? "missing")", "panelVisible=\(panel.isVisible)"]
        for (name, command) in [("time", LocalCommand.time), ("date", .date), ("storage", .storage), ("battery", .battery)] {
            do { lines.append("\(name)=\(try await LocalActions().execute(command))") } catch { lines.append("\(name)=ERROR \(error.localizedDescription)") }
        }
        do {
            let store = try HistoryStore()
            lines.append("historyLoad=\(try await store.load().count) messages")
        } catch { lines.append("historyLoad=ERROR \(error.localizedDescription)") }
        lines.append("routerInjectionBlocked=\(CommandRouter.route("open xcode; rm -rf ~") == .blocked)")
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("friday-smoke.txt")
        try? lines.joined(separator: "\n").write(to: output, atomically: true, encoding: .utf8)
    }
}

// Pointer input belongs to the fixed AppKit content view, never the animation.
final class AmbientPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

@MainActor final class OrbSurface:NSView {
    let model:AssistantModel
    let chat, preferences, focus, hide: () -> Void
    let feedback = OrbFeedback()
    var isTracking:Bool { gesture.start != nil }
    private let defaults:UserDefaults
    private var gesture = OrbGesture()
    var deferredLayout:(()->Void)?
    private var tracking:NSTrackingArea?
    private var watchdog:Timer?
    private var link:CADisplayLink?
    private let badge = NSTextField(labelWithString:"")
    private var last = 0.0, refreshed = 0.0, longest = 0.0
    var mode:AmbientMode { AmbientMode(rawValue:defaults.string(forKey:"orbMode") ?? "") ?? .floating }
    var key:String { mode == .dock ? "orbDockOrigin" : "orbOrigin" }
    var locked:Bool { defaults.bool(forKey:"orbLocked") }

    init(_ model:AssistantModel,defaults:UserDefaults = .standard,chat:@escaping ()->Void,preferences:@escaping ()->Void,focus:@escaping ()->Void,hide:@escaping ()->Void) {
        self.defaults = defaults
        self.model = model; self.chat = chat; self.preferences = preferences; self.focus = focus; self.hide = hide
        super.init(frame:.zero)
        let content = NSHostingView(rootView:Ambient(model:model,feedback:feedback))
        content.sizingOptions = []; content.frame = bounds; content.autoresizingMask = [.width,.height]
        addSubview(content)
        badge.font = .monospacedSystemFont(ofSize:8,weight:.medium)
        badge.textColor = .white; badge.backgroundColor = .black; badge.drawsBackground = true
        badge.alignment = .center; badge.maximumNumberOfLines = 2
        badge.isHidden = true; addSubview(badge)
        setAccessibilityElement(true); setAccessibilityRole(.button)
        setAccessibilityLabel("FRIDAY. Listen, finish or interrupt. Right-click for actions.")
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        badge.frame = NSRect(x:bounds.midX-23,y:bounds.midY-12,width:46,height:24)
    }
    func configureProbe() {
        link?.invalidate(); link = nil
        badge.isHidden = !defaults.bool(forKey:"orbMetrics")
        guard !badge.isHidden else { return }
        last = 0; longest = 0
        link = displayLink(target:self,selector:#selector(sample(_:)))
        link?.add(to:.main,forMode:.common)
    }
    @objc private func sample(_ sender:CADisplayLink) {
        let t = CACurrentMediaTime()
        if last > 0 { longest = max(longest,t-last) }
        last = t
        guard t-refreshed > 0.25 else { return }
        let status = gesture.moving ? "Drag" : gesture.start != nil ? "Press" : feedback.hover ? "Hover" : "Rest"
        badge.stringValue = "\(Int(longest*1000)) ms\n\(status)"
        badge.isHidden = model.state == .listening || model.preparing
        refreshed = t; longest = 0
    }
    func suspend() {
        cancelPress()
        feedback.hover = false
        link?.invalidate(); link = nil
    }
    private func containsPoint(_ p:CGPoint) -> Bool {
        hypot(p.x-bounds.midX,p.y-bounds.midY) <= min(bounds.width,bounds.height)/2
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.activeAlways,.mouseEnteredAndExited,.mouseMoved,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); tracking = area
    }
    func hover(_ on:Bool) {
        if feedback.hover != on { feedback.hover = on; UIProbe.log(on ? "enter 1" : "exit 1") }
    }
    override func mouseMoved(with e:NSEvent) { hover(containsPoint(convert(e.locationInWindow,from:nil))) }
    override func mouseEntered(with e:NSEvent) { mouseMoved(with:e) }
    override func mouseExited(with e:NSEvent) { hover(false) }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func hitTest(_ point:NSPoint)->NSView? {
        containsPoint(convert(point,from:superview)) ? self : nil
    }
    private func screenPoint(_ e:NSEvent) -> CGPoint {
        // CGEvent preserves the screen coordinate sampled before a queued frame change.
        if let cg = e.cgEvent, let primary = NSScreen.screens.first {
            return CGPoint(x:cg.location.x,y:primary.frame.maxY-cg.location.y)
        }
        return e.window?.convertPoint(toScreen:e.locationInWindow) ?? e.locationInWindow
    }
    func cancelPress() {
        watchdog?.invalidate(); watchdog = nil
        gesture = OrbGesture()
        if feedback.pressed { feedback.pressed = false }
        if let layout = deferredLayout {
            deferredLayout = nil
            DispatchQueue.main.async { layout() }
        }
    }
    override func mouseDown(with e:NSEvent) {
        cancelPress()
        guard let window, containsPoint(convert(e.locationInWindow,from:nil)) else { return }
        gesture.begin(screenPoint(e),origin:window.frame.origin)
        feedback.pressed = true
        // Recover from a swallowed release. Never infer a click from polling.
        let timer = Timer(timeInterval:0.4,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.cancelPress() }
            }
        }
        watchdog = timer; RunLoop.main.add(timer,forMode:.common)
    }
    override func mouseDragged(with e:NSEvent) {
        let point = screenPoint(e)
        guard let origin = gesture.update(point), !locked else { return }
        place(origin,at:point,snap:false)
    }
    override func mouseUp(with e:NSEvent) {
        let point = screenPoint(e)
        let inside = containsPoint(convert(e.locationInWindow,from:nil))
        let origin = gesture.update(point)
        let result = gesture.finish(point,inside:inside)
        cancelPress()
        hover(inside)
        switch result {
        case .activate: _ = accessibilityPerformPress()
        case .move:
            guard let origin, !locked, let window else { return }
            place(origin,at:point,snap:defaults.bool(forKey:"orbSnap"))
            hover(containsPoint(convert(window.convertPoint(fromScreen:point),from:nil)))
            UIProbe.log("drag 1")
            let saved = NSStringFromPoint(window.frame.origin)
            if !CommandLine.arguments.contains("--orb-input-test") && defaults.string(forKey:key) != saved { defaults.set(saved,forKey:key) }
        case .cancel: break
        }
    }
    func restore() {
        guard let window,let main = NSScreen.main else { return }
        let size = min(144,max(56,defaults.double(forKey:"orbSize")))
        let point = defaults.string(forKey:key).map(NSPointFromString) ??
            CGPoint(x:main.visibleFrame.maxX-size-38,y:main.visibleFrame.minY+44)
        let center = CGPoint(x:point.x+size/2,y:point.y+size/2)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? main
        let origin = fitted(point,screen,size,false)
        let frame = NSRect(origin:origin,size:NSSize(width:size,height:size))
        if window.frame != frame {
            hover(false)
            window.setFrame(frame,display:true,animate:false)
        }
    }
    private func fitted(_ point:CGPoint,_ screen:NSScreen,_ size:CGFloat,_ snap:Bool)->CGPoint {
        OrbLayout.origin(point,size:size,screen:screen.visibleFrame,scale:screen.backingScaleFactor,
                         dockRight:mode == .dock ? defaults.bool(forKey:"orbRight") : nil,snap:snap)
    }
    private func place(_ origin:CGPoint,at pointer:CGPoint,snap:Bool) {
        guard let window,let screen = NSScreen.screens.first(where:{$0.frame.contains(pointer)}) ?? window.screen ?? NSScreen.main else { return }
        let target = fitted(origin,screen,bounds.width,snap)
        if window.frame.origin != target { window.setFrameOrigin(target) }
    }
    #if ORB_CHECK
    var activationOverride:(()->Void)?
    #endif
    override func accessibilityPerformPress()->Bool {
        #if ORB_CHECK
        if let activationOverride { activationOverride(); return true }
        #endif
        if CommandLine.arguments.contains("--orb-input-test") && !model.working && model.state != .listening {
            UIProbe.log("activation 1")
            return true
        }
        model.toggleListening()
        return true
    }
    override func rightMouseDown(with event:NSEvent) { cancelPress(); menuActions() }
    func menuActions() {
        // Menu tracking may consume the exit event as the pointer leaves the circle.
        hover(false)
        defer { hover(false) }
        let menu = NSMenu()
        for (idx,title) in ["Open conversation","Listen or finish","Start hands-free conversation","Stop","Settings…","Focus window","Hide"].enumerated() {
            let item = menu.addItem(withTitle:title,action:#selector(choose(_:)),keyEquivalent:"")
            item.target = self; item.tag = idx
        }
        menu.popUp(positioning:nil,at:NSPoint(x:bounds.midX,y:bounds.midY),in:self)
    }
    @objc func choose(_ item:NSMenuItem) {
        switch item.tag {
        case 0: let start = CACurrentMediaTime(); chat(); UIProbe.commit("chat",start)
        case 1: model.toggleListening()
        case 2: model.beginSession()
        case 3: model.stopPressed()
        case 4: preferences()
        case 5: let start = CACurrentMediaTime(); focus(); UIProbe.commit("focus",start)
        default: model.interrupt(); hide()
        }
    }
}
