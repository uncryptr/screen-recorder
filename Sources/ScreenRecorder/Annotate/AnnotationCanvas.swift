import AppKit
import Combine

/// Tool, color and stroke width of the editor; remembered between captures.
@MainActor
final class AnnotationModel: ObservableObject {
    static let palette: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1), // orange
        NSColor(srgbRed: 1.00, green: 0.84, blue: 0.00, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), // blue
        .white,
        .black,
    ]
    static let widths: [CGFloat] = [2, 4, 8]

    private let defaults = UserDefaults.standard

    @Published var tool: AnnotationTool {
        didSet { defaults.set(tool.rawValue, forKey: "annotateTool") }
    }
    @Published var colorIndex: Int {
        didSet { defaults.set(colorIndex, forKey: "annotateColor") }
    }
    @Published var width: CGFloat {
        didSet { defaults.set(Double(width), forKey: "annotateWidth") }
    }
    @Published var canUndo = false
    @Published var canRedo = false

    var color: NSColor { Self.palette[min(max(colorIndex, 0), Self.palette.count - 1)] }

    init() {
        tool = AnnotationTool(rawValue: defaults.string(forKey: "annotateTool") ?? "") ?? .arrow
        colorIndex = defaults.object(forKey: "annotateColor") as? Int ?? 0
        let w = defaults.double(forKey: "annotateWidth")
        width = Self.widths.contains(CGFloat(w)) ? CGFloat(w) : 4
    }
}

/// Shows the captured image and lets the user draw on it.
final class AnnotationCanvas: NSView, NSTextFieldDelegate {
    let base: CGImage
    let pixelScale: CGFloat
    let imageSize: CGSize
    private let model: AnnotationModel

    private(set) var annotations: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var current: Annotation?
    private var selectedID: UUID?
    private var dragStart: CGPoint?
    private var lastPoint: CGPoint?
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero
    private var observation: AnyCancellable?

    init(base: CGImage, pixelScale: CGFloat, model: AnnotationModel) {
        self.base = base
        self.pixelScale = pixelScale
        self.imageSize = CGSize(width: CGFloat(base.width) / pixelScale, height: CGFloat(base.height) / pixelScale)
        self.model = model
        super.init(frame: .zero)
        observation = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.modelChanged() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    var isEditingText: Bool { textField != nil }

    private var viewScale: CGFloat { bounds.width > 0 ? bounds.width / imageSize.width : 1 }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: viewScale, y: viewScale)
        ctx.interpolationQuality = .high
        ctx.draw(base, in: CGRect(origin: .zero, size: imageSize))
        for annotation in annotations + (current.map { [$0] } ?? []) {
            AnnotationRenderer.draw(annotation, base: base, scale: pixelScale, imageSize: imageSize)
        }
        if let selected = annotations.first(where: { $0.id == selectedID }) {
            DashedOutline.draw(around: selected.bounds.insetBy(dx: -4 - selected.width / 2, dy: -4 - selected.width / 2))
        }
        ctx.restoreGState()
    }

    /// The final image at full resolution.
    func render() -> CGImage? {
        let space = base.colorSpace?.model == .rgb ? base.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ctx.scaleBy(x: pixelScale, y: pixelScale)
        ctx.draw(base, in: CGRect(origin: .zero, size: imageSize))
        annotations.forEach { AnnotationRenderer.draw($0, base: base, scale: pixelScale, imageSize: imageSize) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Editing

    private func commit(_ new: [Annotation]) {
        undoStack.append(annotations)
        redoStack.removeAll()
        annotations = new
        changed()
    }

    func undo() {
        endTextEditing()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        changed()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        changed()
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        selectedID = nil
        commit(annotations.filter { $0.id != id })
    }

    private func changed() {
        if let id = selectedID, !annotations.contains(where: { $0.id == id }) { selectedID = nil }
        model.canUndo = !undoStack.isEmpty
        model.canRedo = !redoStack.isEmpty
        needsDisplay = true
    }

    private func modelChanged() {
        // Changing color or width applies to the selected annotation, like in most editors.
        if let id = selectedID, let index = annotations.firstIndex(where: { $0.id == id }),
           annotations[index].color != model.color || annotations[index].width != model.width {
            var new = annotations
            new[index].color = model.color
            new[index].width = model.width
            commit(new)
        }
        if model.tool != .select { selectedID = nil }
        textField?.textColor = model.color
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private var nextStepNumber: Int {
        let numbers = annotations.compactMap { a -> Int? in
            if case .step(_, let n) = a.kind { return n } else { return nil }
        }
        return (numbers.max() ?? 0) + 1
    }

    // MARK: Mouse

    override func resetCursorRects() {
        switch model.tool {
        case .select: addCursorRect(bounds, cursor: .arrow)
        case .text: addCursorRect(bounds, cursor: .iBeam)
        default: addCursorRect(bounds, cursor: .crosshair)
        }
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x / viewScale, y: p.y / viewScale)
    }

    override func mouseDown(with event: NSEvent) {
        if isEditingText {
            endTextEditing()
            if model.tool == .text { return }
        }
        let p = imagePoint(event)
        dragStart = p
        lastPoint = p
        let color = model.color, width = model.width

        switch model.tool {
        case .select:
            selectedID = annotations.last(where: { $0.contains(p) })?.id
            if let selected = annotations.first(where: { $0.id == selectedID }) {
                model.colorIndex = AnnotationModel.palette.firstIndex(of: selected.color) ?? model.colorIndex
                model.width = selected.width
            }
            if selectedID != nil { undoStack.append(annotations); redoStack.removeAll() }
        case .rectangle: current = Annotation(kind: .rectangle(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .ellipse: current = Annotation(kind: .ellipse(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .highlighter: current = Annotation(kind: .highlighter(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .pixelate: current = Annotation(kind: .pixelate(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .line: current = Annotation(kind: .line(p, p), color: color, width: width)
        case .arrow: current = Annotation(kind: .arrow(p, p), color: color, width: width)
        case .pen: current = Annotation(kind: .pen([p]), color: color, width: width)
        case .step:
            commit(annotations + [Annotation(kind: .step(p, nextStepNumber), color: color, width: width)])
        case .text:
            beginTextEditing(at: p)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        var p = imagePoint(event)
        p.x = min(max(p.x, 0), imageSize.width)
        p.y = min(max(p.y, 0), imageSize.height)
        let shift = event.modifierFlags.contains(.shift)

        if model.tool == .select {
            guard let id = selectedID, let last = lastPoint, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
            annotations[index] = annotations[index].moved(by: CGSize(width: p.x - last.x, height: p.y - last.y))
            lastPoint = p
            needsDisplay = true
            return
        }

        guard var annotation = current else { return }
        func box() -> CGRect {
            var w = p.x - start.x, h = p.y - start.y
            if shift { let side = max(abs(w), abs(h)); w = w < 0 ? -side : side; h = h < 0 ? -side : side }
            return CGRect(x: min(start.x, start.x + w), y: min(start.y, start.y + h), width: abs(w), height: abs(h))
        }
        func end() -> CGPoint {
            guard shift else { return p }
            // Snap to 45 degree steps.
            let angle = (atan2(p.y - start.y, p.x - start.x) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(p.x - start.x, p.y - start.y)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        }
        switch annotation.kind {
        case .rectangle: annotation.kind = .rectangle(box())
        case .ellipse: annotation.kind = .ellipse(box())
        case .highlighter: annotation.kind = .highlighter(box())
        case .pixelate: annotation.kind = .pixelate(box())
        case .line: annotation.kind = .line(start, end())
        case .arrow: annotation.kind = .arrow(start, end())
        case .pen(let points): annotation.kind = .pen(points + [p])
        default: break
        }
        current = annotation
        lastPoint = p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; lastPoint = nil; current = nil; needsDisplay = true }
        if model.tool == .select {
            // Nothing moved: drop the undo step mouseDown prepared.
            if let start = dragStart, let end = lastPoint, start == end, selectedID != nil { undoStack.removeLast() }
            changed()
            return
        }
        guard let annotation = current else { return }
        let b = annotation.bounds
        let big = { if case .pen = annotation.kind { return true } else { return max(b.width, b.height) >= 3 } }()
        if big { commit(annotations + [annotation]) }
    }

    // MARK: Text

    private func beginTextEditing(at p: CGPoint) {
        let fontSize = Annotation.fontSize(for: model.width) * viewScale
        let height = ceil(fontSize * 1.35)
        let field = NSTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = model.color
        field.delegate = self
        field.cell?.isScrollable = true
        let x = p.x * viewScale
        field.frame = CGRect(x: x - 2, y: p.y * viewScale - height / 2, width: max(120, bounds.width - x), height: height)
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
    }

    func endTextEditing() {
        guard let field = textField else { return }
        textField = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // NSTextField draws its text 2 pt in from the left and centered vertically.
        let font = field.font ?? .systemFont(ofSize: 12)
        let lineHeight = (text as NSString).size(withAttributes: [.font: font]).height
        let origin = CGPoint(x: (field.frame.minX + 2) / viewScale,
                             y: (field.frame.midY - lineHeight / 2) / viewScale)
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard !text.isEmpty else { return }
        commit(annotations + [Annotation(kind: .text(origin, text), color: model.color, width: model.width)])
    }

    func cancelTextEditing() {
        textField?.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        endTextEditing()
    }
}
