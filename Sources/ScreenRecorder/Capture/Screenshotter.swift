import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Screenshotter {
    struct Result {
        let image: CGImage
        let scale: CGFloat
    }

    static func capture(_ target: CaptureTarget, showPointer: Bool, windowShadow: Bool = true) async throws -> Result {
        let content = try await ShareableContent.current()
        let config = SCStreamConfiguration()
        config.captureResolution = .best
        config.showsCursor = showPointer

        let filter: SCContentFilter
        let scale: CGFloat

        switch target {
        case .display(let id):
            let (displayFilter, display) = try ShareableContent.displayFilter(id, in: content)
            filter = displayFilter
            scale = CGFloat(filter.pointPixelScale)
            (config.width, config.height) = ShareableContent.pixelSize(
                points: CGSize(width: display.width, height: display.height), scale: scale)

        case .region(let selection):
            guard let screen = NSScreen.with(displayID: selection.displayID) else { throw CaptureError.displayNotFound }
            let (displayFilter, _) = try ShareableContent.displayFilter(selection.displayID, in: content)
            filter = displayFilter
            scale = CGFloat(filter.pointPixelScale)
            config.sourceRect = screen.captureRect(fromLocal: selection.rect)
            (config.width, config.height) = ShareableContent.pixelSize(points: selection.rect.size, scale: scale)

        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let info = SCShareableContent.info(for: filter)
            scale = CGFloat(info.pointPixelScale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = !windowShadow
            config.shouldBeOpaque = false
            (config.width, config.height) = ShareableContent.pixelSize(points: info.contentRect.size, scale: scale)
        }

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Result(image: image, scale: scale)
    }

    /// PNG data with the DPI set from the backing scale, so Retina captures open at their point size.
    static func pngData(_ result: Result) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * result.scale
        let props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        CGImageDestinationAddImage(dest, result.image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
