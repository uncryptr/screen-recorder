import AppKit

/// The floating thumbnail in the bottom-right corner after a capture. Click opens the file,
/// drag drops it somewhere else, swipe right or wait 5 seconds to dismiss, right-click for more.
@MainActor
final class ThumbnailPanel: NSPanel {
    private static var current: ThumbnailPanel?

    private let fileURL: URL
    private let kind: OutputHandler.Kind
    private var dismissTimer: Timer?
    private var restingFrame: CGRect = .zero

    static func show(image: NSImage, fileURL: URL, kind: OutputHandler.Kind, on screen: NSScreen) {
        current?.dismiss(animated: false)
        let panel = ThumbnailPanel(image: image, fileURL: fileURL, kind: kind, screen: screen)
        current = panel
        panel.present()
    }

    private init(image: NSImage, fileURL: URL, kind: OutputHandler.Kind, screen: NSScreen) {
        self.fileURL = fileURL
        self.kind = kind

        let maxSide: CGFloat = 180
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : CGSize(width: 16, height: 10)
        let factor = min(maxSide / size.width, maxSide / size.height)
        let thumbSize = CGSize(width: max(60, (size.width * factor).rounded()), height: max(40, (size.height * factor).rounded()))
        let visible = screen.visibleFrame
        restingFrame = CGRect(x: visible.maxX - thumbSize.width - 20, y: visible.minY + 20,
                              width: thumbSize.width, height: thumbSize.height)

        super.init(contentRect: restingFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = OverlayLevel.thumbnail
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false

        let view = ThumbnailView(image: image, fileURL: fileURL)
        view.frame = CGRect(origin: .zero, size: thumbSize)
        view.onClick = { [weak self] in self?.openFile() }
        view.onSwipeAway = { [weak self] in self?.dismiss(animated: true) }
        view.onHoverChange = { [weak self] hovering in
            if hovering { self?.dismissTimer?.invalidate() } else { self?.scheduleDismiss() }
        }
        view.onDragEnded = { [weak self] in self?.dismiss(animated: false) }
        view.menuProvider = { [weak self] in self?.contextMenu() }
        contentView = view
    }

    private func present() {
        var start = restingFrame
        start.origin.x += restingFrame.width + 40
        setFrame(start, display: false)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(restingFrame, display: true)
        }
        scheduleDismiss()
    }

    private func scheduleDismiss() {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(animated: true) }
        }
    }

    func dismiss(animated: Bool) {
        dismissTimer?.invalidate()
        if Self.current === self { Self.current = nil }
        guard animated else { orderOut(nil); return }
        var end = frame
        end.origin.x += frame.width + 40
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().setFrame(end, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.orderOut(nil) }
        })
    }

    private func openFile() {
        dismiss(animated: false)
        OutputHandler.open(fileURL, kind: kind)
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(menuOpen), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show in Finder", action: #selector(menuReveal), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy", action: #selector(menuCopy), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Move to Trash", action: #selector(menuTrash), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Close", action: #selector(menuClose), keyEquivalent: "").target = self
        return menu
    }

    @objc private func menuOpen() { openFile() }
    @objc private func menuReveal() { dismiss(animated: false); NSWorkspace.shared.activateFileViewerSelecting([fileURL]) }
    @objc private func menuClose() { dismiss(animated: true) }
    @objc private func menuCopy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([fileURL as NSURL])
    }
    @objc private func menuTrash() {
        dismiss(animated: true)
        try? FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
    }
}

private final class ThumbnailView: NSView, NSDraggingSource {
    var onClick: (() -> Void)?
    var onSwipeAway: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var onDragEnded: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private let image: NSImage
    private let fileURL: URL
    private var mouseDownPoint: CGPoint?
    private var swipeDistance: CGFloat = 0

    init(image: NSImage, fileURL: URL) {
        self.image = image
        self.fileURL = fileURL
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        toolTip = fileURL.lastPathComponent
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        subviews.first?.frame = bounds
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChange?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { mouseDownPoint = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        mouseDownPoint = nil
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownPoint != nil { onClick?() }
        mouseDownPoint = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        if event.phase == .began { swipeDistance = 0 }
        swipeDistance += event.scrollingDeltaX
        if abs(swipeDistance) > 30 {
            swipeDistance = 0
            onSwipeAway?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onDragEnded?() }
    }
}
