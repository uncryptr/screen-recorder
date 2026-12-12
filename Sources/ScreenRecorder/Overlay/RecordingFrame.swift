import AppKit

enum DashedOutline {
    /// White dashes over a dark line, so the outline stays visible on light and dark content.
    /// Drawn just outside `rect`, so it never covers recorded pixels.
    static func draw(around rect: CGRect) {
        let path = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
        path.lineWidth = 1
        NSColor.black.withAlphaComponent(0.5).setStroke()
        path.stroke()
        path.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.white.setStroke()
        path.stroke()
    }
}

/// The dashed outline around a region while it is being recorded. Dragging the outline moves
/// the recorded region; clicks inside it go through to the apps underneath.
@MainActor
final class RecordingFrame {
    /// Width of the grabbable band around the region.
    fileprivate static let band: CGFloat = 6

    var onMove: ((ScreenSelection) -> Void)?

    private let window: OverlayWindow
    private let screen: NSScreen
    private var selection: ScreenSelection

    init?(selection: ScreenSelection) {
        guard let screen = NSScreen.with(displayID: selection.displayID) else { return nil }
        self.screen = screen
        self.selection = selection
        let view = RecordingFrameView()
        window = OverlayWindow(screen: screen, view: view)
        window.setFrame(Self.windowFrame(for: selection.rect, on: screen), display: false)
        view.onDrag = { [weak self] delta in self?.drag(by: delta) }
    }

    func show() { window.orderFrontRegardless() }
    func close() { window.orderOut(nil) }

    private func drag(by delta: CGSize) {
        var rect = selection.rect
        rect.origin.x = min(max(0, rect.minX + delta.width), screen.frame.width - rect.width)
        rect.origin.y = min(max(0, rect.minY + delta.height), screen.frame.height - rect.height)
        rect = rect.integral
        guard rect != selection.rect else { return }
        selection.rect = rect
        window.setFrame(Self.windowFrame(for: rect, on: screen), display: true)
        onMove?(selection)
    }

    private static func windowFrame(for rect: CGRect, on screen: NSScreen) -> CGRect {
        rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY).insetBy(dx: -band, dy: -band)
    }
}

private final class RecordingFrameView: NSView {
    var onDrag: ((CGSize) -> Void)?
    private var lastMouse: CGPoint?

    private var innerRect: CGRect { bounds.insetBy(dx: RecordingFrame.band, dy: RecordingFrame.band) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // A barely visible band catches the mouse; the fully transparent inside lets clicks through.
        NSColor.black.withAlphaComponent(0.01).setFill()
        bounds.fill()
        NSColor.clear.setFill()
        innerRect.fill(using: .copy)
        DashedOutline.draw(around: innerRect)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: lastMouse == nil ? .openHand : .closedHand)
    }

    override func mouseDown(with event: NSEvent) {
        lastMouse = NSEvent.mouseLocation
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastMouse else { return }
        let now = NSEvent.mouseLocation
        lastMouse = now
        onDrag?(CGSize(width: now.x - last.x, height: now.y - last.y))
    }

    override func mouseUp(with event: NSEvent) {
        lastMouse = nil
        NSCursor.openHand.set()
        window?.invalidateCursorRects(for: self)
    }
}
