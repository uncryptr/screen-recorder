// Renders Resources/AppIcon.icns: a dark rounded square with a dashed selection and a record dot.
// Run: swift scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()

/// Corner brackets plus dashes spread evenly along each side.
func dashedFrame(_ r: CGRect, radius: CGFloat, leg: CGFloat, dash: CGFloat, gap: CGFloat) -> [NSBezierPath] {
    var paths: [NSBezierPath] = []
    // Corners: arc with a straight leg on both sides. (center, start angle)
    let corners: [(CGPoint, CGFloat)] = [
        (CGPoint(x: r.minX + radius, y: r.minY + radius), 180),
        (CGPoint(x: r.maxX - radius, y: r.minY + radius), 270),
        (CGPoint(x: r.maxX - radius, y: r.maxY - radius), 0),
        (CGPoint(x: r.minX + radius, y: r.maxY - radius), 90),
    ]
    for (c, start) in corners {
        let path = NSBezierPath()
        path.appendArc(withCenter: c, radius: radius, startAngle: start, endAngle: start + 90)
        let a0 = start * .pi / 180, a1 = (start + 90) * .pi / 180
        let p0 = CGPoint(x: c.x + radius * cos(a0), y: c.y + radius * sin(a0))
        let p1 = CGPoint(x: c.x + radius * cos(a1), y: c.y + radius * sin(a1))
        // Tangent directions pointing away from the corner.
        let t0 = CGPoint(x: sin(a0), y: -cos(a0)), t1 = CGPoint(x: -sin(a1), y: cos(a1))
        let legs = NSBezierPath()
        legs.move(to: CGPoint(x: p0.x + t0.x * leg, y: p0.y + t0.y * leg))
        legs.line(to: p0)
        legs.append(path)
        legs.line(to: CGPoint(x: p1.x + t1.x * leg, y: p1.y + t1.y * leg))
        paths.append(legs)
    }
    // Sides: (start, direction, length) between the corner legs.
    let inset = radius + leg
    let sides: [(CGPoint, CGPoint, CGFloat)] = [
        (CGPoint(x: r.minX + inset, y: r.minY), CGPoint(x: 1, y: 0), r.width - 2 * inset),
        (CGPoint(x: r.maxX, y: r.minY + inset), CGPoint(x: 0, y: 1), r.height - 2 * inset),
        (CGPoint(x: r.maxX - inset, y: r.maxY), CGPoint(x: -1, y: 0), r.width - 2 * inset),
        (CGPoint(x: r.minX, y: r.maxY - inset), CGPoint(x: 0, y: -1), r.height - 2 * inset),
    ]
    for (start, dir, length) in sides {
        let n = max(1, Int(((length - gap) / (dash + gap)).rounded()))
        let g = (length - CGFloat(n) * dash) / CGFloat(n + 1)
        for i in 0..<n {
            let from = g + CGFloat(i) * (dash + g)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: start.x + dir.x * from, y: start.y + dir.y * from))
            path.line(to: CGPoint(x: start.x + dir.x * (from + dash), y: start.y + dir.y * (from + dash)))
            paths.append(path)
        }
    }
    return paths
}

func render(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(size) / 1024
    ctx.scaleBy(x: s, y: s)

    // Body on Apple's icon grid: 824 x 824 with a 100 px margin.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(srgbRed: 0.24, green: 0.24, blue: 0.25, alpha: 1),
                        NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)])!
        .draw(in: bodyPath, angle: -90)
    NSColor.white.withAlphaComponent(0.08).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183)
    rim.lineWidth = 4
    rim.stroke()

    // Dashed selection: solid corners, evenly spaced dashes in between, kept clear of the record dot.
    let center = CGPoint(x: 724, y: 322)
    NSGraphicsContext.saveGraphicsState()
    let clip = NSBezierPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    clip.appendOval(in: CGRect(x: center.x - 124, y: center.y - 124, width: 248, height: 248))
    clip.windingRule = .evenOdd
    clip.addClip()
    NSColor.white.withAlphaComponent(0.92).setStroke()
    for path in dashedFrame(CGRect(x: 242, y: 322, width: 540, height: 380), radius: 36, leg: 40, dash: 44, gap: 36) {
        path.lineWidth = 26
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()

    NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: center.x - 90, y: center.y - 90, width: 180, height: 180)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(size: base * scale).representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}
try render(size: 1024).representation(using: .png, properties: [:])!
    .write(to: root.appendingPathComponent("Resources/AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
print("Wrote Resources/AppIcon.icns")
