import AppKit
import SwiftUI

/// Tooltips for the toolbar. AppKit only shows `.help` tooltips in the key window, and the toolbar
/// usually isn't key (the selection overlay is), so the toolbar draws its own above the button.
@MainActor
final class TooltipController {
    weak var hostView: NSView?

    private var panel: NSPanel?
    private var pending: DispatchWorkItem?
    private var visibleText: String?

    /// `rect` is in the hosting view's coordinate space; nil text hides the tooltip.
    func hover(_ text: String?, rect: CGRect) {
        pending?.cancel()
        guard let text else { hide(); return }
        let wasVisible = visibleText != nil
        let work = DispatchWorkItem { [weak self] in self?.show(text, rect: rect) }
        pending = work
        // Moving from one button to the next switches right away, like system tooltips.
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasVisible ? 0 : 0.6), execute: work)
    }

    func hide() {
        pending?.cancel()
        panel?.orderOut(nil)
        visibleText = nil
    }

    private func show(_ text: String, rect: CGRect) {
        guard let hostView, let window = hostView.window, window.isVisible else { return }
        let anchor = window.convertToScreen(hostView.convert(rect, to: nil))

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .labelColor
        label.sizeToFit()
        let size = CGSize(width: ceil(label.frame.width) + 14, height: ceil(label.frame.height) + 6)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let background = panel.contentView!
        background.subviews.forEach { $0.removeFromSuperview() }
        label.frame.origin = CGPoint(x: 7, y: 3)
        background.addSubview(label)

        var origin = CGPoint(x: (anchor.midX - size.width / 2).rounded(), y: window.frame.maxY + 6)
        if let screen = window.screen {
            origin.x = min(max(origin.x, screen.frame.minX + 4), screen.frame.maxX - size.width - 4)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        visibleText = text
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: OverlayLevel.toolbar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        let background = NSVisualEffectView()
        background.material = .toolTip
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 5
        background.layer?.masksToBounds = true
        panel.contentView = background
        return panel
    }
}

extension EnvironmentValues {
    @Entry var toolbarTooltip: TooltipController? = nil
}

private struct TooltipModifier: ViewModifier {
    let text: String
    @Environment(\.toolbarTooltip) private var tooltip
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onHover { inside in tooltip?.hover(inside ? text : nil, rect: frame) }
            .accessibilityHint(text)
    }
}

extension View {
    func toolbarTooltip(_ text: String) -> some View {
        modifier(TooltipModifier(text: text))
    }
}
