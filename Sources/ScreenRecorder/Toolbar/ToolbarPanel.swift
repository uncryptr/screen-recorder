import AppKit
import SwiftUI

/// The floating toolbar at the bottom of the screen.
@MainActor
final class ToolbarPanel: NSPanel {
    private let hosting: SizeReportingHostingView<AnyView>
    private let tooltips = TooltipController()
    private var screenRef: NSScreen

    init(content: some View, screen: NSScreen) {
        screenRef = screen
        hosting = SizeReportingHostingView(rootView: AnyView(content.environment(\.toolbarTooltip, tooltips)))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = OverlayLevel.toolbar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        appearance = NSAppearance(named: .darkAqua)

        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.onSizeChange = { [weak self] in self?.fitToContent(keepCenter: true) }
        contentView = hosting
        tooltips.hostView = hosting
        fitToContent(keepCenter: false)
    }

    override var canBecomeKey: Bool { true }

    override func orderOut(_ sender: Any?) {
        tooltips.hide()
        super.orderOut(sender)
    }

    private func fitToContent(keepCenter: Bool) {
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        var frame = self.frame
        if keepCenter, frame.width > 0 {
            frame.origin.x = frame.midX - size.width / 2
        } else {
            let visible = screenRef.visibleFrame
            frame.origin = CGPoint(x: (visible.midX - size.width / 2).rounded(), y: visible.minY + 28)
        }
        frame.size = size
        setFrame(frame.integral, display: true)
    }
}

final class SizeReportingHostingView<Content: View>: NSHostingView<Content> {
    var onSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in self?.onSizeChange?() }
    }
}
