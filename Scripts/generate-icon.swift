import AppKit
// Original procedural vector artwork. No third-party image assets.
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let background = NSBezierPath(roundedRect: NSRect(x: 24, y: 24, width: 976, height: 976), xRadius: 218, yRadius: 218)
NSColor(red: 0.018, green: 0.028, blue: 0.055, alpha: 1).setFill(); background.fill()
let cyan = NSColor(red: 0.12, green: 0.89, blue: 1, alpha: 1)
for layer in (1...35).reversed() {
    let path = NSBezierPath()
    for i in 0...360 {
        let a = Double(i) * .pi / 180
        let radius = 260 + sin(a * 3 + Double(layer) * 0.02) * 18 + cos(a * 5) * 9
        let p = NSPoint(x: 512 + cos(a) * radius, y: 512 + sin(a) * radius * 0.88)
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close(); path.lineWidth = Double(layer) * 2
    cyan.withAlphaComponent(0.012).setStroke(); path.stroke()
}
for ring in 0..<4 {
    let path = NSBezierPath()
    for i in 0...360 {
        let a = Double(i) * .pi / 180
        let radius = 252 + Double(ring) * 9 + sin(a * 3 + Double(ring)) * 16
        let p = NSPoint(x: 512 + cos(a) * radius, y: 512 + sin(a) * radius * 0.88)
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close(); path.lineWidth = ring == 0 ? 5 : 2
    (ring % 2 == 0 ? cyan : NSColor.systemPurple).withAlphaComponent(0.85).setStroke(); path.stroke()
}
for i in 0..<140 {
    let a = Double(i) * 2.39996
    let radius = 245 * sqrt(Double(i + 1) / 141)
    let p = NSRect(x: 512 + cos(a) * radius, y: 512 + sin(a) * radius * 0.88, width: i % 4 == 0 ? 7 : 4, height: i % 4 == 0 ? 7 : 4)
    cyan.withAlphaComponent(0.4 + Double(i % 5) * 0.11).setFill(); NSBezierPath(ovalIn: p).fill()
}
NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 502, y: 502, width: 20, height: 20)).fill()
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
