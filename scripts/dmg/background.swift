// Draws the disk image's window background: an arrow from the app to Applications and one line under them.
// Usage: swift background.swift <out.png> <out@2x.png>. The layout matches settings.py.
import AppKit

let size = NSSize(width: 640, height: 400)
let iconY: CGFloat = 150  // icon centres, from the top, as in settings.py
let textY: CGFloat = 290

func render(scale: CGFloat, to path: String) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(origin: .zero, size: size).fill()

    let y = size.height - iconY
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 272, y: y))
    arrow.line(to: NSPoint(x: 366, y: y))
    arrow.move(to: NSPoint(x: 358, y: y + 8))
    arrow.line(to: NSPoint(x: 366, y: y))
    arrow.line(to: NSPoint(x: 358, y: y - 8))
    arrow.lineWidth = 1.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(white: 0.74, alpha: 1).setStroke()
    arrow.stroke()

    let text = NSAttributedString(
        string: "Drag GiveMySpaceBack into Applications to install it",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.55, alpha: 1)])
    let box = text.size()
    text.draw(at: NSPoint(x: (size.width - box.width) / 2, y: size.height - textY - box.height / 2))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

render(scale: 1, to: CommandLine.arguments[1])
render(scale: 2, to: CommandLine.arguments[2])
