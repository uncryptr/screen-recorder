import AppKit

/// "Capture Selected Window": highlights the window under the pointer, click captures it.
@MainActor
final class WindowPicker {
    struct Candidate {
        let id: CGWindowID
        /// Global Cocoa coordinates.
        let frame: CGRect
    }

    var onPick: ((CGWindowID, NSScreen) -> Void)?

    private var windows: [OverlayWindow] = []
    private var candidates: [Candidate] = []
    fileprivate var highlighted: Candidate? {
        didSet { windows.forEach { $0.contentView?.needsDisplay = true } }
    }

    /// The camera pointer for screenshots; recording uses the normal pointer.
    init(recording: Bool = false) {
        let cursor = recording ? NSCursor.arrow : Cursors.camera
        for screen in NSScreen.screens {
            windows.append(OverlayWindow(screen: screen, view: WindowPickerView(picker: self, cursor: cursor)))
        }
    }

    func show() {
        candidates = Self.onScreenWindows()
        windows.forEach { $0.orderFrontRegardless() }
        windows.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })?.makeKey()
        mouseMoved(to: NSEvent.mouseLocation)
    }

    func close() {
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()
    }

    fileprivate func mouseMoved(to point: CGPoint) {
        highlighted = candidates.first { $0.frame.contains(point) }
    }

    fileprivate func click(at point: CGPoint, on screen: NSScreen) {
        mouseMoved(to: point)
        if let highlighted { onPick?(highlighted.id, screen) }
    }

    /// Normal app windows, front to back, in global Cocoa coordinates.
    static func onScreenWindows() -> [Candidate] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0

        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 20, bounds.height > 20 else { return nil }
            // CG window bounds are top-left based relative to the primary display.
            let frame = CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            return Candidate(id: id, frame: frame)
        }
    }
}

private final class WindowPickerView: NSView {
    private weak var picker: WindowPicker?
    private let cursor: NSCursor

    init(picker: WindowPicker, cursor: NSCursor) {
        self.picker = picker
        self.cursor = cursor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func mouseMoved(with event: NSEvent) {
        picker?.mouseMoved(to: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        guard let screen = (window as? OverlayWindow)?.screenRef else { return }
        picker?.click(at: NSEvent.mouseLocation, on: screen)
    }

    override func draw(_ dirtyRect: NSRect) {
        // An almost invisible fill so the window receives clicks everywhere.
        NSColor.black.withAlphaComponent(0.001).setFill()
        bounds.fill()
        guard let highlighted = picker?.highlighted, let window else { return }
        let local = highlighted.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        NSColor.systemBlue.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: local, xRadius: 10, yRadius: 10).fill()
    }
}

/// "Entire Screen" with more than one display: the user clicks the screen to capture or record.
@MainActor
final class ScreenPicker {
    var onPick: ((NSScreen) -> Void)?
    private var windows: [OverlayWindow] = []

    init(recording: Bool) {
        let label = recording ? "Click to record this screen." : "Click to capture this screen."
        for screen in NSScreen.screens {
            let view = ScreenPickerView(label: label)
            view.onClick = { [weak self] in self?.onPick?(screen) }
            windows.append(OverlayWindow(screen: screen, view: view))
        }
    }

    func show() {
        windows.forEach { $0.orderFrontRegardless() }
        windows.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })?.makeKey()
    }

    func close() {
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()
    }
}

private final class ScreenPickerView: NSView {
    var onClick: (() -> Void)?
    private let label: String
    private var hovering = false { didSet { needsDisplay = true } }

    init(label: String) {
        self.label = label
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
        if let window { hovering = NSMouseInRect(NSEvent.mouseLocation, window.frame, false) }
    }

    override func cursorUpdate(with event: NSEvent) { Cursors.camera.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Cursors.camera) }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(hovering ? 0.0 : 0.001).setFill()
        bounds.fill()
        guard hovering else { return }
        NSColor.systemBlue.withAlphaComponent(0.18).setFill()
        bounds.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 16, y: bounds.midY - size.height / 2 - 9,
                          width: size.width + 32, height: size.height + 18)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
        (label as NSString).draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 9), withAttributes: attrs)
    }
}

/// The big number counting down when a timer is set.
@MainActor
final class CountdownPanel {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?

    init(centeredOn point: CGPoint) {
        let size = CGSize(width: 120, height: 120)
        panel = NSPanel(contentRect: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                            width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = OverlayLevel.toolbar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false

        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 24
        background.layer?.masksToBounds = true
        background.appearance = NSAppearance(named: .darkAqua)

        label.font = .monospacedDigitSystemFont(ofSize: 64, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = CGRect(x: 0, y: (size.height - 78) / 2, width: size.width, height: 78)
        background.addSubview(label)
        panel.contentView = background
    }

    func start(seconds: Int, completion: @escaping () -> Void) {
        var remaining = seconds
        label.stringValue = "\(remaining)"
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                remaining -= 1
                if remaining <= 0 {
                    timer.invalidate()
                    self?.panel.orderOut(nil)
                    completion()
                } else {
                    self?.label.stringValue = "\(remaining)"
                }
            }
        }
    }

    func cancel() {
        timer?.invalidate()
        panel.orderOut(nil)
    }
}
