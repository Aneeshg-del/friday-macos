import AppKit
import SwiftUI

// Isolated AppKit replay. No microphone, Keychain, SQLite or real preferences.
@main struct OrbCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "orb-replay-"+UUID().uuidString
        let d = UserDefaults(suiteName:suite)!
        defer { d.removePersistentDomain(forName:suite) }
        d.set(72,forKey:"orbSize")
        let model = AssistantModel(preview:true)
        let window = AmbientPanel(contentRect:NSRect(x:0,y:0,width:72,height:72),
            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false; window.backgroundColor = .clear
        let view = OrbSurface(model,defaults:d,chat:{},preferences:{},focus:{},hide:{})
        var hits = 0
        view.activationOverride = { hits += 1 }
        window.contentView = view
        let screen = NSScreen.main!.visibleFrame
        let base = CGPoint(x:screen.midX.rounded(),y:screen.midY.rounded())
        d.set(NSStringFromPoint(base),forKey:"orbOrigin")
        view.restore()
        precondition(!window.canBecomeKey && !window.canBecomeMain)
        precondition(view.hitTest(CGPoint(x:1,y:1)) == nil)
        precondition(view.hitTest(CGPoint(x:36,y:36)) === view)
        func event(_ type:NSEvent.EventType,_ x:CGFloat = 36,_ y:CGFloat = 36) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
        }
        for _ in 0..<30 {
            view.mouseMoved(with:event(.mouseMoved))
            precondition(view.feedback.hover)
            view.mouseMoved(with:event(.mouseMoved,1,1))
            precondition(!view.feedback.hover && window.frame.origin == base)
        }
        for i in 1...50 {
            view.mouseDown(with:event(.leftMouseDown))
            view.mouseDragged(with:event(.leftMouseDragged,38,37))
            view.mouseUp(with:event(.leftMouseUp))
            precondition(hits == i && window.frame.origin == base)
            if i <= 30 {
                view.mouseDown(with:event(.leftMouseDown))
                view.mouseDragged(with:event(.leftMouseDragged,56))
                precondition(window.frame.minX == base.x+20)
                precondition(d.string(forKey:"orbOrigin") == NSStringFromPoint(base))
                view.mouseUp(with:event(.leftMouseUp))
                precondition(hits == i && window.frame.minX == base.x+20)
                d.set(NSStringFromPoint(base),forKey:"orbOrigin")
                view.restore()
            }
        }
        view.mouseDown(with:event(.leftMouseDown))
        view.cancelPress()
        view.mouseUp(with:event(.leftMouseUp))
        precondition(hits == 50)
        d.set(true,forKey:"orbLocked")
        view.mouseDown(with:event(.leftMouseDown))
        view.mouseDragged(with:event(.leftMouseDragged,60))
        view.mouseUp(with:event(.leftMouseUp,60))
        precondition(hits == 50 && window.frame.origin == base)
        d.set(AmbientMode.dock.rawValue,forKey:"orbMode")
        for i in 0..<60 {
            d.set(i%2 == 0,forKey:"orbRight")
            view.restore()
            precondition(window.frame.minX == (i%2 == 0 ? screen.maxX-72 : screen.minX))
        }
        print("PASS AppKit replay: 50 jitter clicks, 30 interleaved drags, 30 hover cycles, 60 dock changes, corner rejection, lock, cancellation, non-key panel")
    }
}
