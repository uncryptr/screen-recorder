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
    private var drag: Drag?
    /// Annotations when the current drag began, for its undo step.
    private var snapshot: [Annotation]?
    private lazy var lastTool = model.tool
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

    private var selected: Annotation? { annotations.first { $0.id == selectedID } }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: viewScale, y: viewScale)
        ctx.interpolationQuality = .high
        ctx.draw(base, in: CGRect(origin: .zero, size: imageSize))
        for annotation in annotations + (current.map { [$0] } ?? []) {
            AnnotationRenderer.draw(annotation, base: base, scale: pixelScale, imageSize: imageSize)
        }
        ctx.restoreGState()

        // Selection: a dashed box (not for lines) and handles, at screen size whatever the zoom.
        guard let selected else { return }
        if selected.handles.first?.0 != .start {
            let b = selected.bounds
            DashedOutline.draw(around: CGRect(x: b.minX * viewScale, y: b.minY * viewScale,
                                              width: b.width * viewScale, height: b.height * viewScale))
        }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 2
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        for (_, p) in selected.handles {
            let v = CGPoint(x: p.x * viewScale, y: p.y * viewScale)
            NSBezierPath(ovalIn: CGRect(x: v.x - 4.5, y: v.y - 4.5, width: 9, height: 9)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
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

    #if DEBUG
    /// For the README screenshots.
    func preload(_ items: [Annotation], selecting id: UUID?) {
        annotations = items
        selectedID = id
        changed()
    }
    #endif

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
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func select(_ id: UUID?) {
        selectedID = id
        // Show the selection's color and width in the tool bar.
        if let selected {
            if let index = AnnotationModel.palette.firstIndex(of: selected.color) { model.colorIndex = index }
            model.width = selected.width
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func modelChanged() {
        if model.tool != lastTool {
            lastTool = model.tool
            if model.tool != .select { selectedID = nil }
        }
        // Changing color or width applies to the selected annotation, like in most editors.
        if let id = selectedID, let index = annotations.firstIndex(where: { $0.id == id }) {
            var annotation = annotations[index]
            if annotation.width != model.width {
                annotation.width = model.width
                switch annotation.kind {
                case .text(let o, let s, _): annotation.kind = .text(o, s, Annotation.fontSize(for: model.width))
                case .step(let c, let n, _): annotation.kind = .step(c, n, Annotation.stepRadius(for: model.width))
                default: break
                }
            }
            annotation.color = model.color
            if annotation != annotations[index] {
                var new = annotations
                new[index] = annotation
                commit(new)
            }
        }
        textField?.textColor = model.color
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private var nextStepNumber: Int {
        let numbers = annotations.compactMap { a -> Int? in
            if case .step(_, let n, _) = a.kind { return n } else { return nil }
        }
        return (numbers.max() ?? 0) + 1
    }

    // MARK: Mouse

    private enum Drag {
        case create(start: CGPoint)
        case move(last: CGPoint)
        case handle(Annotation.Handle, original: Annotation)
    }

    /// Handles are grabbed within 8 screen points.
    private var handleTolerance: CGFloat { 8 / viewScale }

    override func resetCursorRects() {
        switch model.tool {
        case .select: addCursorRect(bounds, cursor: .arrow)
        case .text: addCursorRect(bounds, cursor: .iBeam)
        default: addCursorRect(bounds, cursor: .crosshair)
        }
        guard let selected else { return }
        let positions: [NSCursor.FrameResizePosition] = [.bottomLeft, .bottom, .bottomRight, .right, .topRight, .top, .topLeft, .left]
        for (handle, p) in selected.handles {
            let rect = CGRect(x: p.x * viewScale - 8, y: p.y * viewScale - 8, width: 16, height: 16)
            switch handle {
            case .box(let index): addCursorRect(rect, cursor: .frameResize(position: positions[index], directions: .all))
            case .start, .end: addCursorRect(rect, cursor: .crosshair)
            }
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
        snapshot = annotations
        let color = model.color, width = model.width

        // The selected shape's handles work in every tool.
        if let selected, let handle = selected.handle(at: p, tolerance: handleTolerance) {
            drag = .handle(handle, original: selected)
            return
        }

        switch model.tool {
        case .select:
            select(annotations.last(where: { $0.contains(p) })?.id)
            drag = selectedID == nil ? nil : .move(last: p)
            if selectedID != nil { NSCursor.closedHand.set() }
            return
        case .rectangle: current = Annotation(kind: .rectangle(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .ellipse: current = Annotation(kind: .ellipse(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .highlighter: current = Annotation(kind: .highlighter(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .pixelate: current = Annotation(kind: .pixelate(CGRect(origin: p, size: .zero)), color: color, width: width)
        case .line: current = Annotation(kind: .line(p, p), color: color, width: width)
        case .arrow: current = Annotation(kind: .arrow(p, p), color: color, width: width)
        case .pen: current = Annotation(kind: .pen([p]), color: color, width: width)
        case .step:
            let step = Annotation(kind: .step(p, nextStepNumber, Annotation.stepRadius(for: width)), color: color, width: width)
            commit(annotations + [step])
            select(step.id)
            return
        case .text:
            selectedID = nil
            beginTextEditing(at: p)
            return
        }
        selectedID = nil
        drag = .create(start: p)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        var p = imagePoint(event)
        p.x = min(max(p.x, 0), imageSize.width)
        p.y = min(max(p.y, 0), imageSize.height)
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .move(let last):
            guard let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
            annotations[index] = annotations[index].moved(by: CGSize(width: p.x - last.x, height: p.y - last.y))
            self.drag = .move(last: p)

        case .handle(let handle, let original):
            guard let index = annotations.firstIndex(where: { $0.id == original.id }) else { return }
            var target = p
            if shift, case .start = handle, case .line(_, let b) = original.kind { target = snapped(p, from: b) }
            if shift, case .start = handle, case .arrow(_, let b) = original.kind { target = snapped(p, from: b) }
            if shift, case .end = handle, case .line(let a, _) = original.kind { target = snapped(p, from: a) }
            if shift, case .end = handle, case .arrow(let a, _) = original.kind { target = snapped(p, from: a) }
            annotations[index] = original.dragging(handle, to: target, keepAspect: shift)

        case .create(let start):
            guard var annotation = current else { return }
            func box() -> CGRect {
                var w = p.x - start.x, h = p.y - start.y
                if shift { let side = max(abs(w), abs(h)); w = w < 0 ? -side : side; h = h < 0 ? -side : side }
                return CGRect(x: min(start.x, start.x + w), y: min(start.y, start.y + h), width: abs(w), height: abs(h))
            }
            let end = shift ? snapped(p, from: start) : p
            switch annotation.kind {
            case .rectangle: annotation.kind = .rectangle(box())
            case .ellipse: annotation.kind = .ellipse(box())
            case .highlighter: annotation.kind = .highlighter(box())
            case .pixelate: annotation.kind = .pixelate(box())
            case .line: annotation.kind = .line(start, end)
            case .arrow: annotation.kind = .arrow(start, end)
            case .pen(let points): annotation.kind = .pen(points + [p])
            default: break
            }
            current = annotation
        }
        needsDisplay = true
    }

    /// Snaps `p` to 45 degree steps around `origin`.
    private func snapped(_ p: CGPoint, from origin: CGPoint) -> CGPoint {
        let angle = (atan2(p.y - origin.y, p.x - origin.x) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(p.x - origin.x, p.y - origin.y)
        return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            current = nil
            snapshot = nil
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        switch drag {
        case .move, .handle:
            // One undo step for the whole drag, and none if nothing changed.
            if let snapshot, snapshot != annotations {
                undoStack.append(snapshot)
                redoStack.removeAll()
                changed()
            }
        case .create:
            guard let annotation = current else { return }
            let b = annotation.bounds
            let big = { if case .pen = annotation.kind { return true } else { return max(b.width, b.height) >= 3 } }()
            if big {
                commit(annotations + [annotation])
                // Keep the new shape selected so it can be adjusted right away.
                selectedID = annotation.id
            }
        case nil:
            break
        }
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
        let annotation = Annotation(kind: .text(origin, text, Annotation.fontSize(for: model.width)),
                                    color: model.color, width: model.width)
        commit(annotations + [annotation])
        select(annotation.id)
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
