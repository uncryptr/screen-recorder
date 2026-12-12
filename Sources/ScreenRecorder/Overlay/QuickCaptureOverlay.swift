import AppKit
import Carbon.HIToolbox

/// Cmd+Shift+4: drag a region and it is captured on release. Space switches to picking a window.
///
/// Tab switches between capturing right away and opening the capture in the annotation editor.
/// While dragging: Shift locks one edge, Option resizes around the start point, holding Space moves
/// the selection. In window mode, Option-click leaves out the window shadow. Esc cancels.
@MainActor
final class QuickCaptureOverlay {
    enum Result {
        case region(ScreenSelection)
        case window(CGWindowID, shadow: Bool)
    }

    var onFinish: ((Result, NSScreen) -> Void)?
    var onCancel: (() -> Void)?

    fileprivate struct DragState {
        let screen: NSScreen
        var anchor: CGPoint
        var current: CGPoint
        var lastMouse: CGPoint
        var shiftBase: CGPoint?
        var lockedAxis: NSLayoutConstraint.Orientation?

        /// The selection in the screen's local coordinates.
        var rect: CGRect {
            var p = current
            if let base = shiftBase, let axis = lockedAxis {
                if axis == .horizontal { p.y = base.y } else { p.x = base.x }
            }
            if NSEvent.modifierFlags.contains(.option) {
                let dx = abs(p.x - anchor.x), dy = abs(p.y - anchor.y)
                return CGRect(x: anchor.x - dx, y: anchor.y - dy, width: dx * 2, height: dy * 2)
                    .intersection(CGRect(origin: .zero, size: screen.frame.size))
            }
            return CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(p.x - anchor.x), height: abs(p.y - anchor.y))
        }
    }

    fileprivate private(set) var windowMode = false
    private(set) var annotate = false
    fileprivate private(set) var highlighted: WindowPicker.Candidate?
    fileprivate private(set) var drag: DragState?
    fileprivate private(set) var spaceHeld = false

    private var windows: [OverlayWindow] = []
    private var candidates: [WindowPicker.Candidate] = []

    init() {
        for screen in NSScreen.screens {
            windows.append(OverlayWindow(screen: screen, view: QuickCaptureView(overlay: self)))
        }
    }

    func show() {
        candidates = WindowPicker.onScreenWindows()
        windows.forEach { $0.orderFrontRegardless() }
        let key = windows.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? windows.first
        key?.makeKey()
        key?.makeFirstResponder(key?.contentView)
        updateCursor()
    }

    func close() {
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()
    }

    private func redraw() {
        windows.forEach { $0.contentView?.needsDisplay = true }
    }

    private func updateCursor() {
        (windowMode ? Cursors.camera : NSCursor.crosshair).set()
        windows.forEach { $0.invalidateCursorRects(for: $0.contentView!) }
    }

    // MARK: Events from the views

    fileprivate func mouseMoved() {
        if windowMode {
            let p = NSEvent.mouseLocation
            highlighted = candidates.first { $0.frame.contains(p) }
        }
        redraw()
    }

    fileprivate func mouseDown(on screen: NSScreen) {
        if windowMode {
            mouseMoved()
            if let highlighted {
                onFinish?(.window(highlighted.id, shadow: !NSEvent.modifierFlags.contains(.option)), screen)
            }
            return
        }
        let p = local(NSEvent.mouseLocation, on: screen)
        drag = DragState(screen: screen, anchor: p, current: p, lastMouse: p)
        redraw()
    }

    fileprivate func mouseDragged() {
        guard var state = drag else { return }
        let p = local(NSEvent.mouseLocation, on: state.screen)
        if spaceHeld {
            // Move the whole selection, keeping it on the screen.
            var dx = p.x - state.lastMouse.x, dy = p.y - state.lastMouse.y
            let r = state.rect, size = state.screen.frame.size
            dx = min(max(dx, -r.minX), size.width - r.maxX)
            dy = min(max(dy, -r.minY), size.height - r.maxY)
            state.anchor.x += dx; state.anchor.y += dy
            state.current.x += dx; state.current.y += dy
            if let base = state.shiftBase { state.shiftBase = CGPoint(x: base.x + dx, y: base.y + dy) }
        } else {
            state.current = p
            if let base = state.shiftBase, state.lockedAxis == nil, hypot(p.x - base.x, p.y - base.y) > 3 {
                state.lockedAxis = abs(p.x - base.x) >= abs(p.y - base.y) ? .horizontal : .vertical
            }
        }
        state.lastMouse = p
        drag = state
        redraw()
    }

    fileprivate func mouseUp() {
        guard let state = drag else { return }
        drag = nil
        let rect = state.rect.integral
        guard rect.width >= 2, rect.height >= 2 else { redraw(); return }
        onFinish?(.region(ScreenSelection(displayID: state.screen.displayID, rect: rect)), state.screen)
    }

    fileprivate func keyDown(_ event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape:
            onCancel?()
        case kVK_Tab:
            annotate.toggle()
            redraw()
        case kVK_Space:
            guard !event.isARepeat else { return }
            if drag != nil {
                spaceHeld = true
            } else {
                windowMode.toggle()
                highlighted = nil
                updateCursor()
                mouseMoved()
            }
        default:
            break
        }
    }

    fileprivate func keyUp(_ event: NSEvent) {
        if Int(event.keyCode) == kVK_Space { spaceHeld = false }
    }

    fileprivate func flagsChanged(_ event: NSEvent) {
        guard var state = drag else { return }
        if event.modifierFlags.contains(.shift) {
            if state.shiftBase == nil { state.shiftBase = state.current; state.lockedAxis = nil }
        } else {
            state.shiftBase = nil
            state.lockedAxis = nil
        }
        drag = state
        redraw()
    }

    private func local(_ global: CGPoint, on screen: NSScreen) -> CGPoint {
        let f = screen.frame
        return CGPoint(x: min(max(global.x - f.minX, 0), f.width), y: min(max(global.y - f.minY, 0), f.height))
    }
}

private final class QuickCaptureView: NSView {
    private weak var overlay: QuickCaptureOverlay?

    init(overlay: QuickCaptureOverlay) {
        self.overlay = overlay
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var screen: NSScreen? { (window as? OverlayWindow)?.screenRef }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: overlay?.windowMode == true ? Cursors.camera : .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        (overlay?.windowMode == true ? Cursors.camera : NSCursor.crosshair).set()
    }

    override func mouseMoved(with event: NSEvent) { overlay?.mouseMoved() }
    override func mouseDown(with event: NSEvent) { if let screen { overlay?.mouseDown(on: screen) } }
    override func mouseDragged(with event: NSEvent) { overlay?.mouseDragged() }
    override func mouseUp(with event: NSEvent) { overlay?.mouseUp() }
    override func keyDown(with event: NSEvent) { overlay?.keyDown(event) }
    override func keyUp(with event: NSEvent) { overlay?.keyUp(event) }
    override func flagsChanged(with event: NSEvent) { overlay?.flagsChanged(event) }

    override func draw(_ dirtyRect: NSRect) {
        // Almost invisible, so the window still receives every click.
        NSColor.black.withAlphaComponent(0.001).setFill()
        bounds.fill()
        guard let window, let screen else { return }

        if overlay?.annotate == true, NSMouseInRect(NSEvent.mouseLocation, window.frame, false) {
            drawBadge("Annotate", near: NSEvent.mouseLocation, in: window)
        }

        if overlay?.windowMode == true {
            if let highlighted = overlay?.highlighted {
                let local = highlighted.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
                NSColor.systemBlue.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: local, xRadius: 10, yRadius: 10).fill()
            }
            return
        }

        let mouse = NSEvent.mouseLocation
        if let drag = overlay?.drag {
            guard drag.screen == screen else { return }
            let rect = drag.rect
            NSColor(white: 0.55, alpha: 0.3).setFill()
            rect.fill()
            let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            NSColor(white: 1, alpha: 0.7).setStroke()
            border.stroke()
            drawLabel(["\(Int(rect.width))", "\(Int(rect.height))"], near: mouse, in: window)
        } else if NSMouseInRect(mouse, window.frame, false) {
            // Coordinates from the top-left corner of the screen, like the system crosshair.
            let x = Int(mouse.x - window.frame.minX)
            let y = Int(window.frame.maxY - mouse.y)
            drawLabel(["\(x)", "\(y)"], near: mouse, in: window)
        }
    }

    private func drawBadge(_ text: String, near global: CGPoint, in window: NSWindow) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var pill = CGRect(x: global.x - window.frame.minX + 12, y: global.y - window.frame.minY + 10,
                          width: size.width + 12, height: size.height + 4)
        if pill.maxX > bounds.width - 4 { pill.origin.x -= pill.width + 24 }
        if pill.maxY > bounds.height - 4 { pill.origin.y -= pill.height + 20 }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 2), withAttributes: attrs)
    }

    private func drawLabel(_ lines: [String], near global: CGPoint, in window: NSWindow) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
            .shadow: shadow,
        ]
        let text = lines.joined(separator: "\n") as NSString
        let size = text.size(withAttributes: attrs)
        var origin = CGPoint(x: global.x - window.frame.minX + 12, y: global.y - window.frame.minY - size.height - 10)
        if origin.x + size.width > bounds.width - 4 { origin.x -= size.width + 24 }
        if origin.y < 4 { origin.y += size.height + 20 }
        text.draw(at: origin, withAttributes: attrs)
    }
}
