// Renders Streamly's app icon (all macOS sizes) into the asset catalog.
// Usage: swift scripts/brand/make-icon.swift Streamly/Resources/Assets.xcassets/AppIcon.appiconset
// Original artwork: a rounded play triangle cut into five "stream" bands
// on an indigo squircle. Keep in sync with BrandMark.swift.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}


func render(_ pixels: Int) -> CGImage {
    let size = CGFloat(pixels)
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let unit = size / 1024
    // macOS icon grid: 824 pt body centered in 1024 with room for the shadow.
    let body = CGRect(x: 100 * unit, y: 100 * unit + 10 * unit, width: 824 * unit, height: 824 * unit)
    let radius = 185 * unit
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 28 * unit, color: rgb(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(0x1B1C3F))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let background = CGGradient(colorsSpace: nil, colors: [rgb(0x7A7DF7), rgb(0x4F46E5), rgb(0x1E1B4B)] as CFArray, locations: [0, 0.45, 1])!
    ctx.drawLinearGradient(background, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
    // Soft light from the top left.
    let glow = CGGradient(colorsSpace: nil, colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: body.minX + body.width * 0.25, y: body.maxY - body.height * 0.2), startRadius: 0,
                           endCenter: CGPoint(x: body.minX + body.width * 0.25, y: body.maxY - body.height * 0.2), endRadius: body.width * 0.8, options: [])

    // The mark: a rounded play triangle cut into five horizontal "stream"
    // bands (see BrandMark.swift for the same geometry in SwiftUI).
    let markHeight = body.height * 0.54
    let markWidth = markHeight * 0.92
    let markRect = CGRect(x: body.midX - markWidth * 0.40, y: body.midY - markHeight / 2, width: markWidth, height: markHeight)
    let triangle = roundedTriangle(in: markRect, radius: markHeight * 0.09)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6 * unit), blur: 16 * unit, color: rgb(0x0B0A2A, 0.40))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(triangle)
    ctx.clip()
    let gap = markHeight * 0.045
    let band = (markHeight - gap * 4) / 5
    for index in 0..<5 {
        let y = markRect.minY + CGFloat(index) * (band + gap)
        ctx.setFillColor(rgb(0xFFFFFF, index == 2 ? 1 : 0.94))
        ctx.fill(CGRect(x: markRect.minX - 2, y: y, width: markRect.width + 4, height: band))
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    // Subtle inner edge.
    ctx.addPath(shape)
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.12))
    ctx.setLineWidth(2 * unit)
    ctx.strokePath()
    ctx.restoreGState()
    return ctx.makeImage()!
}

func roundedTriangle(in rect: CGRect, radius: CGFloat) -> CGPath {
    let a = CGPoint(x: rect.minX, y: rect.maxY), b = CGPoint(x: rect.maxX, y: rect.midY), c = CGPoint(x: rect.minX, y: rect.minY)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2))
    path.addArc(tangent1End: a, tangent2End: b, radius: radius)
    path.addArc(tangent1End: b, tangent2End: c, radius: radius)
    path.addArc(tangent1End: c, tangent2End: a, radius: radius)
    path.closeSubpath()
    return path
}

func write(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest))
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        write(render(points * scale), to: output.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: output.appendingPathComponent("Contents.json"))
write(render(1024), to: output.appendingPathComponent("../../../../docs/screenshots/app-icon.png").standardizedFileURL)
print("icon written")
