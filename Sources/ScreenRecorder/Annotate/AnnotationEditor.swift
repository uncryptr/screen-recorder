import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Shows a capture frozen in place with drawing tools, like ShareX's region annotation.
/// Return or Save keeps it, Cmd+C copies it, Esc throws it away.
@MainActor
final class AnnotationEditor {
    enum Outcome {
        case save(CGImage)
        case copy(CGImage)
        case cancel
    }

    private let model = AnnotationModel()
    private let canvas: AnnotationCanvas
    private let canvasWindow: OverlayWindow
    private var dimWindows: [OverlayWindow] = []
    private var toolbar: ToolbarPanel?
    private var keyMonitor: Any?
    private let screen: NSScreen
    private let frame: CGRect
    private var completion: ((Outcome) -> Void)?

    /// `frame` is where the image is shown, in global coordinates.
    init(image: CGImage, scale: CGFloat, frame: CGRect, screen: NSScreen, completion: @escaping (Outcome) -> Void) {
        self.screen = screen
        self.frame = frame
        self.completion = completion
        canvas = AnnotationCanvas(base: image, pixelScale: scale, model: model)
        canvasWindow = OverlayWindow(screen: screen, view: canvas)
        canvasWindow.setFrame(frame, display: false)
        canvasWindow.hasShadow = true

        for screen in NSScreen.screens {
            dimWindows.append(OverlayWindow(screen: screen, view: DimView()))
        }
    }

    /// Where to show a capture of `pointSize`: its own place for a region, otherwise centered and
    /// scaled down to fit the screen.
    static func frame(for pointSize: CGSize, on screen: NSScreen, region: CGRect?) -> CGRect {
        if let region { return region }
        let area = screen.visibleFrame.insetBy(dx: 60, dy: 80)
        let factor = min(1, area.width / pointSize.width, area.height / pointSize.height)
        let size = CGSize(width: (pointSize.width * factor).rounded(), height: (pointSize.height * factor).rounded())
        return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    func show() {
        dimWindows.forEach { $0.orderFrontRegardless() }
        canvasWindow.orderFrontRegardless()
        NSApp.activate()
        canvasWindow.makeKey()
        canvasWindow.makeFirstResponder(canvas)

        let view = AnnotationToolbarView(
            model: model,
            undo: { [weak self] in self?.canvas.undo() },
            redo: { [weak self] in self?.canvas.redo() },
            cancel: { [weak self] in self?.finish(.cancel) },
            copy: { [weak self] in self?.finishWithImage(copy: true) },
            save: { [weak self] in self?.finishWithImage(copy: false) })
        let panel = ToolbarPanel(content: view, screen: screen, anchor: frame)
        panel.orderFrontRegardless()
        toolbar = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) ?? event
        }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = Int(event.keyCode)

        if canvas.isEditingText {
            if key == kVK_Escape { canvas.cancelTextEditing(); return nil }
            return event
        }
        switch key {
        case kVK_Escape:
            finish(.cancel)
            return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            finishWithImage(copy: false)
            return nil
        case kVK_Delete, kVK_ForwardDelete:
            canvas.deleteSelected()
            return nil
        default:
            break
        }
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch chars {
            case "z": canvas.undo(); return nil
            case "c": finishWithImage(copy: true); return nil
            case "s": finishWithImage(copy: false); return nil
            default: return event
            }
        }
        if flags == [.command, .shift], chars == "z" { canvas.redo(); return nil }
        if flags.isEmpty, let tool = AnnotationTool.allCases.first(where: { $0.key.lowercased() == chars }) {
            model.tool = tool
            return nil
        }
        return event
    }

    #if DEBUG
    /// For the README screenshots.
    func preload(_ items: [Annotation], selecting id: UUID?) { canvas.preload(items, selecting: id) }
    func dismiss() { finish(.cancel) }
    #endif

    private func finishWithImage(copy: Bool) {
        canvas.endTextEditing()
        guard let image = canvas.render() else { finish(.cancel); return }
        finish(copy ? .copy(image) : .save(image))
    }

    private func finish(_ outcome: Outcome) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        toolbar?.orderOut(nil)
        toolbar = nil
        canvasWindow.orderOut(nil)
        canvasWindow.contentView = nil
        dimWindows.forEach { $0.orderOut(nil); $0.contentView = nil }
        dimWindows.removeAll()
        let completion = self.completion
        self.completion = nil
        completion?(outcome)
    }
}

/// Darkens everything around the editor and swallows clicks there.
private final class DimView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
}

struct AnnotationToolbarView: View {
    @ObservedObject var model: AnnotationModel
    let undo: () -> Void
    let redo: () -> Void
    let cancel: () -> Void
    let copy: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ToolbarIconButton(symbol: "xmark.circle.fill", help: "Cancel (Esc)", size: 17, dimmed: true, action: cancel)
                .padding(.trailing, 2)
            ToolbarDivider()
            ForEach(AnnotationTool.allCases) { tool in
                ToolbarIconButton(symbol: tool.symbol, help: "\(tool.title) (\(tool.key))", size: 16, width: 34,
                                  selected: model.tool == tool) {
                    model.tool = tool
                }
            }
            ToolbarDivider()
            HStack(spacing: 6) {
                ForEach(AnnotationModel.palette.indices, id: \.self) { index in
                    ColorSwatch(color: Color(nsColor: AnnotationModel.palette[index]),
                                selected: model.colorIndex == index) {
                        model.colorIndex = index
                    }
                }
            }
            .padding(.horizontal, 4)
            ToolbarDivider()
            ForEach(AnnotationModel.widths, id: \.self) { width in
                WidthButton(width: width, selected: model.width == width) { model.width = width }
            }
            ToolbarDivider()
            ToolbarIconButton(symbol: "arrow.uturn.backward", help: "Undo (Cmd+Z)", size: 15, width: 32, action: undo)
                .disabled(!model.canUndo)
                .opacity(model.canUndo ? 1 : 0.35)
            ToolbarIconButton(symbol: "arrow.uturn.forward", help: "Redo (Shift+Cmd+Z)", size: 15, width: 32, action: redo)
                .disabled(!model.canRedo)
                .opacity(model.canRedo ? 1 : 0.35)
            ToolbarDivider()
            ToolbarTextButton(title: "Copy", prominent: false, action: copy)
                .toolbarTooltip("Copy to Clipboard (Cmd+C)")
            ToolbarTextButton(title: "Save", action: save)
                .toolbarTooltip("Save (Return)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .toolbarBackground()
        .environment(\.colorScheme, .dark)
    }
}

private struct ColorSwatch: View {
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct WidthButton: View {
    let width: CGFloat
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color.white)
                .frame(width: 3 + width, height: 3 + width)
                .frame(width: 28, height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(selected ? 0.2 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .toolbarTooltip(width == 2 ? "Thin" : width == 4 ? "Medium" : "Thick")
    }
}
