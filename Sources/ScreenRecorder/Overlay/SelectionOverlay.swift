import AppKit

/// Dims every screen and lets the user draw, move and resize one selection rectangle,
/// like "Capture/Record Selected Portion" in the system toolbar. Outside the selection, the window
/// under the pointer is highlighted and a click sets the selection to that window's frame.
@MainActor
final class SelectionOverlay {
    private(set) var selection: ScreenSelection? {
        didSet {
            views.forEach { $0.needsDisplay = true; $0.window?.invalidateCursorRects(for: $0) }
            onChange?(selection)
        }
    }

    var onChange: ((ScreenSelection?) -> Void)?
    var onConfirm: (() -> Void)?

    /// The window a click outside the selection would select.
    fileprivate var hovered: WindowPicker.Candidate? {
        didSet {
            guard hovered?.id != oldValue?.id else { return }
            views.forEach { $0.needsDisplay = true }
        }
    }

    private var candidates: [WindowPicker.Candidate] = []
    private var windows: [OverlayWindow] = []
    private var views: [SelectionView] { windows.compactMap { $0.contentView as? SelectionView } }

    init(selection: ScreenSelection?) {
        self.selection = selection
        for screen in NSScreen.screens {
            let view = SelectionView(displayID: screen.displayID, overlay: self)
            windows.append(OverlayWindow(screen: screen, view: view))
        }
    }

    func show() {
        candidates = WindowPicker.onScreenWindows()
        windows.forEach { $0.orderFrontRegardless() }
        if let id = selection?.displayID, let window = windows.first(where: { $0.screenRef.displayID == id }) {
            window.makeKey()
        } else {
            windows.first?.makeKey()
        }
    }

    func close() {
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()
    }

    fileprivate func update(_ new: ScreenSelection?) { selection = new }

    fileprivate func window(at global: CGPoint) -> WindowPicker.Candidate? {
        candidates.first { $0.frame.contains(global) }
    }
    fileprivate func confirm() { onConfirm?() }

    /// A centered default for when there is no remembered selection.
    static func defaultSelection(on screen: NSScreen) -> ScreenSelection {
        let size = CGSize(width: (screen.frame.width * 0.5).rounded(), height: (screen.frame.height * 0.5).rounded())
        let rect = CGRect(x: ((screen.frame.width - size.width) / 2).rounded(),
                          y: ((screen.frame.height - size.height) / 2).rounded(),
                          width: size.width, height: size.height)
        return ScreenSelection(displayID: screen.displayID, rect: rect)
    }

    /// Returns the selection clamped to its screen, or nil if that screen is gone or the rect is unusable.
    static func validated(_ selection: ScreenSelection?) -> ScreenSelection? {
        guard let selection, let screen = NSScreen.with(displayID: selection.displayID) else { return nil }
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let rect = selection.rect.intersection(bounds)
        guard rect.width >= SelectionView.minSize, rect.height >= SelectionView.minSize else { return nil }
        return ScreenSelection(displayID: selection.displayID, rect: rect.integral)
    }
}

private final class SelectionView: NSView {
    static let minSize: CGFloat = 10
    private static let handleRadius: CGFloat = 4.5
    private static let handleHitRadius: CGFloat = 9

    private enum Handle: CaseIterable {
        case bottomLeft, bottom, bottomRight, right, topRight, top, topLeft, left

        var cursorPosition: NSCursor.FrameResizePosition {
            switch self {
            case .bottomLeft: .bottomLeft
            case .bottom: .bottom
            case .bottomRight: .bottomRight
            case .right: .right
            case .topRight: .topRight
            case .top: .top
            case .topLeft: .topLeft
            case .left: .left
            }
        }

        func point(in r: CGRect) -> CGPoint {
            switch self {
            case .bottomLeft: CGPoint(x: r.minX, y: r.minY)
            case .bottom: CGPoint(x: r.midX, y: r.minY)
            case .bottomRight: CGPoint(x: r.maxX, y: r.minY)
            case .right: CGPoint(x: r.maxX, y: r.midY)
            case .topRight: CGPoint(x: r.maxX, y: r.maxY)
            case .top: CGPoint(x: r.midX, y: r.maxY)
            case .topLeft: CGPoint(x: r.minX, y: r.maxY)
            case .left: CGPoint(x: r.minX, y: r.midY)
            }
        }
    }

    private enum Drag {
        case create(start: CGPoint)
        case move(offset: CGSize)
        case resize(Handle, original: CGRect)
    }

    private let displayID: CGDirectDisplayID
    private weak var overlay: SelectionOverlay?
    private var drag: Drag?
    private var dragMoved = false
    private var selectionBeforeDrag: ScreenSelection?
    private var windowUnderClick: WindowPicker.Candidate?

    init(displayID: CGDirectDisplayID, overlay: SelectionOverlay) {
        self.displayID = displayID
        self.overlay = overlay
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var localRect: CGRect? {
        guard let selection = overlay?.selection, selection.displayID == displayID else { return nil }
        return selection.rect
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The hovered window's frame on this screen, in view coordinates.
    private var hoveredRect: CGRect? {
        guard let hovered = overlay?.hovered, let window else { return nil }
        let local = hovered.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY).intersection(bounds)
        return local.isEmpty ? nil : local
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()

        if drag == nil, let hoveredRect {
            NSColor.clear.setFill()
            hoveredRect.fill(using: .copy)
            NSColor.systemBlue.withAlphaComponent(0.18).setFill()
            hoveredRect.fill(using: .sourceOver)
            DashedOutline.draw(around: hoveredRect.insetBy(dx: 1, dy: 1))
        }

        guard let rect = localRect else { return }

        NSColor.clear.setFill()
        rect.fill(using: .copy)

        DashedOutline.draw(around: rect)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        for handle in Handle.allCases {
            let p = handle.point(in: rect)
            let r = Self.handleRadius
            NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        if drag != nil { drawSizeLabel(for: rect) }
    }

    private func drawSizeLabel(for rect: CGRect) {
        let scale = window?.backingScaleFactor ?? 2
        let text = "\(Int(rect.width * scale)) × \(Int(rect.height * scale))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var pill = CGRect(x: rect.midX - size.width / 2 - 7, y: rect.minY - size.height - 14,
                          width: size.width + 14, height: size.height + 6)
        if pill.minY < 4 { pill.origin.y = rect.minY + 8 }
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + 3), withAttributes: attrs)
    }

    // MARK: Cursors

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard let rect = localRect else { return }
        addCursorRect(rect, cursor: .openHand)
        let s = Self.handleHitRadius
        for handle in Handle.allCases {
            let p = handle.point(in: rect)
            addCursorRect(CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2),
                          cursor: .frameResize(position: handle.cursorPosition, directions: .all))
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let rect = localRect, rect.insetBy(dx: -Self.handleHitRadius, dy: -Self.handleHitRadius).contains(p) {
            overlay?.hovered = nil
        } else {
            overlay?.hovered = overlay?.window(at: NSEvent.mouseLocation)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let p = convert(event.locationInWindow, from: nil)
        selectionBeforeDrag = overlay?.selection
        dragMoved = false
        windowUnderClick = nil

        if let rect = localRect {
            if event.clickCount == 2, rect.contains(p) {
                overlay?.confirm()
                return
            }
            if let handle = Handle.allCases.first(where: { hypot(p.x - $0.point(in: rect).x, p.y - $0.point(in: rect).y) <= Self.handleHitRadius }) {
                drag = .resize(handle, original: rect)
                return
            }
            if rect.contains(p) {
                drag = .move(offset: CGSize(width: p.x - rect.minX, height: p.y - rect.minY))
                NSCursor.closedHand.set()
                return
            }
        }
        windowUnderClick = overlay?.hovered
        drag = .create(start: clamp(p))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = clamp(convert(event.locationInWindow, from: nil))
        var rect: CGRect

        switch drag {
        case .create(let start):
            // A small wobble while clicking a window shouldn't start a new rectangle.
            guard dragMoved || hypot(p.x - start.x, p.y - start.y) > 3 else { return }
            if !dragMoved { overlay?.hovered = nil }
            rect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))

        case .move(let offset):
            guard let current = localRect else { return }
            rect = current
            rect.origin.x = min(max(0, p.x - offset.width), bounds.width - rect.width)
            rect.origin.y = min(max(0, p.y - offset.height), bounds.height - rect.height)

        case .resize(let handle, let original):
            var minX = original.minX, maxX = original.maxX, minY = original.minY, maxY = original.maxY
            switch handle {
            case .left, .topLeft, .bottomLeft: minX = p.x
            case .right, .topRight, .bottomRight: maxX = p.x
            default: break
            }
            switch handle {
            case .bottom, .bottomLeft, .bottomRight: minY = p.y
            case .top, .topLeft, .topRight: maxY = p.y
            default: break
            }
            rect = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        }

        dragMoved = true
        overlay?.update(ScreenSelection(displayID: displayID, rect: rect.integral))
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
        guard let drag else { return }
        if case .create = drag, !dragMoved {
            // A click outside the selection: take the window under the pointer.
            if let window = windowUnderClick, let frame = hoveredFrame(of: window) {
                overlay?.update(ScreenSelection(displayID: displayID, rect: frame))
                overlay?.hovered = nil
            }
            return
        }
        if let rect = localRect, rect.width < Self.minSize || rect.height < Self.minSize {
            overlay?.update(selectionBeforeDrag)
        }
    }

    private func hoveredFrame(of candidate: WindowPicker.Candidate) -> CGRect? {
        guard let window else { return nil }
        let local = candidate.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY).intersection(bounds).integral
        return local.width >= Self.minSize && local.height >= Self.minSize ? local : nil
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }
}
