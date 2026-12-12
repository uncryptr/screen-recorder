import AppKit

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select, rectangle, ellipse, line, arrow, pen, highlighter, text, step, pixelate

    var id: Self { self }

    var title: String {
        switch self {
        case .select: "Select and Move"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .arrow: "Arrow"
        case .pen: "Pen"
        case .highlighter: "Highlighter"
        case .text: "Text"
        case .step: "Numbered Step"
        case .pixelate: "Pixelate"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .pen: "scribble"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        case .pixelate: "checkerboard.rectangle"
        }
    }

    /// Single-key shortcut, shown in the tooltip.
    var key: String {
        switch self {
        case .select: "V"
        case .rectangle: "R"
        case .ellipse: "E"
        case .line: "L"
        case .arrow: "A"
        case .pen: "P"
        case .highlighter: "H"
        case .text: "T"
        case .step: "S"
        case .pixelate: "B"
        }
    }
}

/// One drawn element. Coordinates are in image points, origin bottom-left.
struct Annotation: Identifiable {
    enum Kind {
        case rectangle(CGRect)
        case ellipse(CGRect)
        case line(CGPoint, CGPoint)
        case arrow(CGPoint, CGPoint)
        case pen([CGPoint])
        case highlighter(CGRect)
        case text(CGPoint, String)
        case step(CGPoint, Int)
        case pixelate(CGRect)
    }

    let id = UUID()
    var kind: Kind
    var color: NSColor
    var width: CGFloat

    static func fontSize(for width: CGFloat) -> CGFloat { 10 + width * 3.5 }
    static func stepRadius(for width: CGFloat) -> CGFloat { 11 + width * 2 }

    var bounds: CGRect {
        switch kind {
        case .rectangle(let r), .ellipse(let r), .highlighter(let r), .pixelate(let r):
            return r
        case .line(let a, let b), .arrow(let a, let b):
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        case .pen(let points):
            let xs = points.map(\.x), ys = points.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .text(let origin, let string):
            let size = (string as NSString).size(withAttributes: AnnotationRenderer.textAttributes(color: color, width: width))
            return CGRect(origin: origin, size: size)
        case .step(let center, _):
            let r = Self.stepRadius(for: width)
            return CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        }
    }

    func contains(_ p: CGPoint) -> Bool {
        let slop = max(6, width * 2)
        switch kind {
        case .line(let a, let b), .arrow(let a, let b):
            return distance(from: p, toSegment: a, b) <= slop
        case .pen(let points):
            return zip(points, points.dropFirst()).contains { distance(from: p, toSegment: $0, $1) <= slop }
        case .rectangle(let r), .ellipse(let r):
            // Outlines only, so the shape doesn't block what's inside it.
            return r.insetBy(dx: -slop, dy: -slop).contains(p) && !r.insetBy(dx: slop, dy: slop).contains(p)
        default:
            return bounds.insetBy(dx: -4, dy: -4).contains(p)
        }
    }

    func moved(by d: CGSize) -> Annotation {
        var copy = self
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.width, y: p.y + d.height) }
        switch kind {
        case .rectangle(let r): copy.kind = .rectangle(r.offsetBy(dx: d.width, dy: d.height))
        case .ellipse(let r): copy.kind = .ellipse(r.offsetBy(dx: d.width, dy: d.height))
        case .highlighter(let r): copy.kind = .highlighter(r.offsetBy(dx: d.width, dy: d.height))
        case .pixelate(let r): copy.kind = .pixelate(r.offsetBy(dx: d.width, dy: d.height))
        case .line(let a, let b): copy.kind = .line(m(a), m(b))
        case .arrow(let a, let b): copy.kind = .arrow(m(a), m(b))
        case .pen(let points): copy.kind = .pen(points.map(m))
        case .text(let o, let s): copy.kind = .text(m(o), s)
        case .step(let c, let n): copy.kind = .step(m(c), n)
        }
        return copy
    }

    private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Draws annotations into the current graphics context (image point coordinates).
enum AnnotationRenderer {
    static func textAttributes(color: NSColor, width: CGFloat) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        return [
            .font: NSFont.systemFont(ofSize: Annotation.fontSize(for: width), weight: .semibold),
            .foregroundColor: color,
            .shadow: shadow,
        ]
    }

    /// `base` and `scale` are needed for pixelating; `imageSize` is the image size in points.
    static func draw(_ annotation: Annotation, base: CGImage, scale: CGFloat, imageSize: CGSize) {
        let color = annotation.color
        let width = annotation.width

        switch annotation.kind {
        case .rectangle(let r):
            let path = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2)
            path.lineWidth = width
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()

        case .ellipse(let r):
            let path = NSBezierPath(ovalIn: r)
            path.lineWidth = width
            color.setStroke()
            path.stroke()

        case .line(let a, let b):
            let path = NSBezierPath()
            path.move(to: a)
            path.line(to: b)
            path.lineWidth = width
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()

        case .arrow(let a, let b):
            drawArrow(from: a, to: b, color: color, width: width)

        case .pen(let points):
            guard let first = points.first else { return }
            let path = NSBezierPath()
            path.move(to: first)
            points.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()

        case .highlighter(let r):
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setBlendMode(.multiply)
            color.withAlphaComponent(0.55).setFill()
            r.fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()

        case .text(let origin, let string):
            (string as NSString).draw(at: origin, withAttributes: textAttributes(color: color, width: width))

        case .step(let center, let number):
            let radius = Annotation.stepRadius(for: width)
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: radius * 1.1, weight: .bold),
                .foregroundColor: color.contrastingTextColor,
            ]
            let text = "\(number)" as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attrs)

        case .pixelate(let r):
            drawPixelated(r, base: base, scale: scale, imageSize: imageSize)
        }
    }

    private static func drawArrow(from a: CGPoint, to b: CGPoint, color: NSColor, width: CGFloat) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0 else { return }
        let headLength = min(length, max(14, width * 4.5))
        let angle = atan2(b.y - a.y, b.x - a.x)
        let spread: CGFloat = .pi / 7
        let base = CGPoint(x: b.x - cos(angle) * headLength * 0.8, y: b.y - sin(angle) * headLength * 0.8)

        let shaft = NSBezierPath()
        shaft.move(to: a)
        shaft.line(to: base)
        shaft.lineWidth = width
        shaft.lineCapStyle = .round
        color.setStroke()
        shaft.stroke()

        let head = NSBezierPath()
        head.move(to: b)
        head.line(to: CGPoint(x: b.x - cos(angle - spread) * headLength, y: b.y - sin(angle - spread) * headLength))
        head.line(to: CGPoint(x: b.x - cos(angle + spread) * headLength, y: b.y - sin(angle + spread) * headLength))
        head.close()
        head.lineJoinStyle = .round
        head.lineWidth = max(1, width / 2)
        color.setFill()
        color.setStroke()
        head.fill()
        head.stroke()
    }

    private static func drawPixelated(_ r: CGRect, base: CGImage, scale: CGFloat, imageSize: CGSize) {
        let bounded = r.intersection(CGRect(origin: .zero, size: imageSize))
        guard bounded.width >= 1, bounded.height >= 1 else { return }
        // CGImage pixels are top-left based.
        let crop = CGRect(x: bounded.minX * scale, y: (imageSize.height - bounded.maxY) * scale,
                          width: bounded.width * scale, height: bounded.height * scale).integral
        guard let piece = base.cropping(to: crop) else { return }

        let block = max(4, min(bounded.width, bounded.height) / 10) * scale
        let w = max(1, Int(CGFloat(piece.width) / block)), h = max(1, Int(CGFloat(piece.height) / block))
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .medium
        small.draw(piece, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = small.makeImage(), let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.draw(pixels, in: bounded)
        ctx.restoreGState()
    }
}

extension NSColor {
    var contrastingTextColor: NSColor {
        guard let rgb = usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return luminance > 0.6 ? .black : .white
    }
}
