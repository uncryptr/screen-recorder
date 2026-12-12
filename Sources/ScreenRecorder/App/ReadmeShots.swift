#if DEBUG
import AppKit
import ScreenCaptureKit

/// Renders the screenshots in docs/ for the README: the toolbar with a selection and the annotation
/// editor, both over a system wallpaper. A wallpaper window covers the captured area, so nothing else
/// on the screen ends up in the images. Run: `.build/debug/ScreenRecorder --readme-shots docs`
@MainActor
enum ReadmeShots {
    private static let wallpaper = "/System/Library/Desktop Pictures/Sonoma.heic"

    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let screen = NSScreen.screens[0]
        let visible = screen.visibleFrame
        // The captured area: centered, from the bottom of the visible frame, where the toolbar sits.
        let size = CGSize(width: 1280, height: 720)
        let area = CGRect(x: (visible.midX - size.width / 2).rounded(), y: visible.minY, width: size.width, height: size.height)

        let backdrop = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.level = NSWindow.Level(rawValue: OverlayLevel.overlay.rawValue - 1)
        backdrop.isReleasedWhenClosed = false
        backdrop.contentView = WallpaperView(image: NSImage(contentsOfFile: wallpaper), screen: screen.frame, window: area)
        backdrop.orderFrontRegardless()

        let controller = AppController()
        controller.prefs.mode = .recordSelection
        controller.prefs.rememberSelection = true
        controller.prefs.timerSeconds = 0
        let local = CGRect(x: area.minX - screen.frame.minX + 250, y: area.minY - screen.frame.minY + 170,
                           width: area.width - 500, height: area.height - 290)
        controller.prefs.lastSelection = ScreenSelection(displayID: screen.displayID, rect: local)
        controller.showToolbar()

        after(1.5) {
            let toolbarShot = folder.appendingPathComponent("toolbar.jpg")
            capture(area, on: screen, to: toolbarShot) {
                let toolbarFrame = NSApp.windows.first { $0 is ToolbarPanel && $0.isVisible }?.frame ?? .zero
                controller.closeToolbar()
                after(0.5) {
                    annotate(shot: toolbarShot, area: area, toolbar: toolbarFrame, screen: screen, folder: folder, backdrop: backdrop)
                }
            }
        }
    }

    /// Opens the editor on the lower part of the toolbar shot, with a few shapes drawn and one selected.
    private static func annotate(shot: URL, area: CGRect, toolbar: CGRect, screen: NSScreen, folder: URL, backdrop: NSWindow) {
        // From the bottom of the area to a bit above the selection's lower edge.
        let crop = CGRect(x: toolbar.minX - 70, y: area.minY, width: toolbar.width + 140, height: 230)
        guard let full = NSImage(contentsOf: shot)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("capture failed"); exit(1)
        }
        let px = CGFloat(full.width) / area.width
        let pixelRect = CGRect(x: (crop.minX - area.minX) * px, y: (area.maxY - crop.maxY) * px,
                               width: crop.width * px, height: crop.height * px)
        guard let image = full.cropping(to: pixelRect.integral) else { print("crop failed"); exit(1) }

        let frame = CGRect(x: (area.midX - crop.width / 2).rounded(), y: (area.midY - crop.height / 2 + 50).rounded(),
                           width: crop.width, height: crop.height)
        let editor = AnnotationEditor(image: image, scale: px, frame: frame, screen: screen) { _ in }
        let red = AnnotationModel.palette[0], width: CGFloat = 4
        // The toolbar inside the image.
        let bar = CGRect(x: 70, y: toolbar.minY - area.minY, width: toolbar.width, height: toolbar.height)
        let recordButton = CGRect(x: bar.maxX - 81, y: bar.minY + 7, width: 75, height: bar.height - 14)
        let arrow = Annotation(kind: .arrow(CGPoint(x: recordButton.minX - 110, y: bar.maxY + 62),
                                           CGPoint(x: recordButton.midX - 6, y: recordButton.maxY + 10)),
                               color: red, width: width)
        let items = [
            Annotation(kind: .rectangle(recordButton.insetBy(dx: -5, dy: -5)), color: red, width: width),
            arrow,
            Annotation(kind: .text(CGPoint(x: recordButton.minX - 262, y: bar.maxY + 52), "Saves as MP4",
                                   Annotation.fontSize(for: width)), color: red, width: width),
            Annotation(kind: .step(CGPoint(x: bar.minX + 330, y: bar.maxY + 6), 1, Annotation.stepRadius(for: width)),
                       color: AnnotationModel.palette[4], width: width),
        ]
        editor.show()
        editor.preload(items, selecting: arrow.id)

        after(1.2) {
            capture(area, on: screen, to: folder.appendingPathComponent("annotate.jpg")) {
                editor.dismiss()
                backdrop.orderOut(nil)
                print("wrote \(folder.path)")
                exit(0)
            }
        }
    }

    private static func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }

    /// Captures `rect` (global Cocoa coordinates) without the pointer and writes a JPEG.
    private static func capture(_ rect: CGRect, on screen: NSScreen, to url: URL, then done: @escaping @MainActor () -> Void) {
        let displayID = screen.displayID
        let source = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                            width: rect.width, height: rect.height)
        let scale = screen.backingScaleFactor
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.current
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { exit(1) }
                let config = SCStreamConfiguration()
                config.sourceRect = source
                config.width = Int(rect.width * scale)
                config.height = Int(rect.height * scale)
                config.showsCursor = false
                // Only this app's windows: other apps' overlays (software cursors and the like) stay out.
                let pid = ProcessInfo.processInfo.processIdentifier
                let others = content.applications.filter { $0.processID != pid }
                let filter = SCContentFilter(display: display, excludingApplications: others, exceptingWindows: [])
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let rep = NSBitmapImageRep(cgImage: image)
                try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])?.write(to: url)
                done()
            } catch {
                print("capture failed: \(error)")
                exit(1)
            }
        }
    }
}

/// Draws the wallpaper as it would fill the whole screen, showing the part under this window.
private final class WallpaperView: NSView {
    private let image: NSImage?
    private let screen: CGRect
    private let windowFrame: CGRect

    init(image: NSImage?, screen: CGRect, window: CGRect) {
        self.image = image
        self.screen = screen
        windowFrame = window
        super.init(frame: CGRect(origin: .zero, size: window.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { NSColor.darkGray.setFill(); bounds.fill(); return }
        let scale = max(screen.width / image.size.width, screen.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: screen.midX - size.width / 2 - windowFrame.minX,
                             y: screen.midY - size.height / 2 - windowFrame.minY)
        image.draw(in: CGRect(origin: origin, size: size))
    }
}
#endif
