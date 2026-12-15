// Draws the DMG window background (660×400 pt) at 1× and 2×.
// Usage: swift background.swift <out-dir>   → background.png, background@2x.png
import AppKit

let out = CommandLine.arguments[1]
let size = NSSize(width: 660, height: 400)
let accent = NSColor(srgbRed: 0.43, green: 0.36, blue: 1.0, alpha: 1)

for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1),
               ending: NSColor(srgbRed: 0.90, green: 0.90, blue: 0.93, alpha: 1))!
        .draw(in: NSRect(origin: .zero, size: size), angle: -90)
    // Arrow between the app (x 170) and Applications (x 490) icons, 190 pt from the top.
    let y = size.height - 190
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 265, y: y)); arrow.line(to: NSPoint(x: 385, y: y))
    arrow.move(to: NSPoint(x: 370, y: y + 14)); arrow.line(to: NSPoint(x: 389, y: y)); arrow.line(to: NSPoint(x: 370, y: y - 14))
    arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    accent.setStroke(); arrow.stroke()
    let style = NSMutableParagraphStyle(); style.alignment = .center
    func text(_ string: String, _ font: NSFont, _ color: NSColor, _ top: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        string.draw(in: NSRect(x: 0, y: size.height - top - 24, width: size.width, height: 24), withAttributes: attrs)
    }
    text("Install iptfy Player", .systemFont(ofSize: 18, weight: .semibold), NSColor(white: 0.12, alpha: 1), 34)
    text("Drag the app onto the Applications folder.", .systemFont(ofSize: 13), NSColor(white: 0.35, alpha: 1), 320)
    text("Your playlists, favorites and history are kept when you replace an older copy.", .systemFont(ofSize: 11), NSColor(white: 0.45, alpha: 1), 344)
    NSGraphicsContext.current = nil
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}
