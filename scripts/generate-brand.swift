import AppKit
import CoreGraphics

// Original vector artwork: a keycap and a two-sail K.
// Run from the repository root with: swift scripts/generate-brand.swift
let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Data/Brand")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func gradient(_ ctx: CGContext, _ path: CGPath, _ a: UInt32, _ b: UInt32,
              _ start: CGPoint, _ end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let colors = [color(a), color(b)] as CFArray
    let fill = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(fill, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func sailPaths() -> [CGPath] {
    let mast = rounded(rect(290, 252, 92, 520), 46)
    let upper = CGMutablePath()
    upper.move(to: point(422, 535))
    upper.addQuadCurve(to: point(686, 770), control: point(536, 716))
    upper.addQuadCurve(to: point(724, 733), control: point(726, 781))
    upper.addQuadCurve(to: point(568, 535), control: point(679, 612))
    upper.addQuadCurve(to: point(422, 514), control: point(496, 502))
    upper.addQuadCurve(to: point(422, 535), control: point(405, 519))
    upper.closeSubpath()
    let lower = CGMutablePath()
    lower.move(to: point(423, 478))
    lower.addQuadCurve(to: point(584, 466), control: point(500, 494))
    lower.addQuadCurve(to: point(732, 286), control: point(682, 427))
    lower.addQuadCurve(to: point(698, 251), control: point(755, 245))
    lower.addQuadCurve(to: point(423, 456), control: point(540, 289))
    lower.addQuadCurve(to: point(423, 478), control: point(405, 474))
    lower.closeSubpath()
    return [mast, upper, lower]
}
func render(size: Int, template: Bool) throws -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    ctx.setAllowsAntialiasing(true); ctx.setShouldAntialias(true)
    if template {
        // Small monochrome logo for the native menu bar, with system tint.
        ctx.translateBy(x: -340, y: -340); ctx.scaleBy(x: 1.68, y: 1.68)
        for path in sailPaths() { ctx.setFillColor(color(0x000000)); ctx.addPath(path); ctx.fillPath() }
    } else {
        let outer = rounded(rect(94, 94, 836, 836), 188)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -19), blur: 45, color: color(0x091221, 0.35))
        ctx.addPath(outer); ctx.setFillColor(color(0x10213B)); ctx.fillPath()
        ctx.restoreGState()
        gradient(ctx, outer, 0x263F5F, 0x0B172C, point(150, 920), point(850, 90))
        let inner = rounded(rect(120, 132, 784, 772), 164)
        gradient(ctx, inner, 0x19314E, 0x0F2038, point(100, 905), point(880, 130))
        ctx.addPath(inner); ctx.setStrokeColor(color(0x93C5DF, 0.21)); ctx.setLineWidth(4); ctx.strokePath()
        let paths = sailPaths()
        gradient(ctx, paths[0], 0xF5FCFF, 0xB9D7EF, point(350, 770), point(350, 252))
        gradient(ctx, paths[1], 0xA6FFE9, 0x37D9BA, point(684, 770), point(440, 500))
        gradient(ctx, paths[2], 0x6CE1E2, 0x319BDD, point(425, 480), point(720, 245))
    }
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return bitmap.representation(using: .png, properties: [:])!
}
try render(size: 1024, template: false).write(to: output.appendingPathComponent("AppIcon.png"))
let iconset = output.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(size: size, template: false).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size: size * 2, template: false).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("AppIcon.icns").path]
try process.run(); process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("iconutil failed") }
try FileManager.default.removeItem(at: iconset)
try render(size: 72, template: true).write(to: output.appendingPathComponent("MenuIcon.png"))
