// Renders the app icon (a framed e-ink picture on a paper-white squircle) into an .iconset.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: 824/1024 body with shadow room.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset * 1.15, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSGradient(starting: NSColor(calibratedRed: 0.27, green: 0.30, blue: 0.34, alpha: 1),
               ending: NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 1))!
        .draw(in: squircle, angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Frame + paper-white mat.
    let fw = body.width * 0.56, fh = body.width * 0.68
    let frame = NSRect(x: body.midX - fw / 2, y: body.midY - fh / 2, width: fw, height: fh)
    NSColor(calibratedWhite: 0.07, alpha: 1).setFill()
    NSBezierPath(roundedRect: frame, xRadius: s * 0.012, yRadius: s * 0.012).fill()
    let mat = frame.insetBy(dx: fw * 0.07, dy: fw * 0.07)
    NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.91, alpha: 1).setFill()
    NSBezierPath(rect: mat).fill()

    // A tiny Spectra-6 style landscape picture.
    let pic = mat.insetBy(dx: mat.width * 0.12, dy: mat.width * 0.12)
    NSColor(calibratedRed: 0.22, green: 0.42, blue: 0.75, alpha: 1).setFill()
    NSBezierPath(rect: pic).fill()
    NSColor(calibratedRed: 0.96, green: 0.80, blue: 0.20, alpha: 1).setFill()
    let sun = pic.width * 0.2
    NSBezierPath(ovalIn: NSRect(x: pic.maxX - sun * 1.6, y: pic.maxY - sun * 1.6, width: sun, height: sun)).fill()
    let hill = NSBezierPath()
    hill.move(to: NSPoint(x: pic.minX, y: pic.minY))
    hill.line(to: NSPoint(x: pic.minX, y: pic.minY + pic.height * 0.35))
    hill.curve(to: NSPoint(x: pic.maxX, y: pic.minY + pic.height * 0.25),
               controlPoint1: NSPoint(x: pic.minX + pic.width * 0.35, y: pic.minY + pic.height * 0.65),
               controlPoint2: NSPoint(x: pic.minX + pic.width * 0.6, y: pic.minY + pic.height * 0.1))
    hill.line(to: NSPoint(x: pic.maxX, y: pic.minY))
    hill.close()
    NSColor(calibratedRed: 0.20, green: 0.55, blue: 0.30, alpha: 1).setFill()
    hill.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
