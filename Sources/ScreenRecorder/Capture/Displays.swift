import AppKit
import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func with(displayID: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == displayID }
    }

    /// The screen the mouse pointer is on.
    static var underMouse: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main
    }

    /// Converts a rect in this screen's local Cocoa coordinates (origin bottom-left) into the
    /// display-local, top-left based coordinates ScreenCaptureKit uses for `sourceRect`.
    func captureRect(fromLocal rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: frame.height - rect.maxY, width: rect.width, height: rect.height)
    }
}

enum CaptureTarget {
    case display(CGDirectDisplayID)
    case region(ScreenSelection)
    case window(CGWindowID)

    var displayID: CGDirectDisplayID? {
        switch self {
        case .display(let id): id
        case .region(let selection): selection.displayID
        case .window: nil
        }
    }
}

enum CaptureError: LocalizedError {
    case displayNotFound
    case windowNotFound

    var errorDescription: String? {
        switch self {
        case .displayNotFound: "The display is no longer available."
        case .windowNotFound: "The window is no longer available."
        }
    }
}

enum ShareableContent {
    static func current() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// A filter for one display that leaves out this app's own windows (toolbar, overlays, thumbnail).
    static func displayFilter(_ displayID: CGDirectDisplayID, in content: SCShareableContent) throws -> (SCContentFilter, SCDisplay) {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let own = content.applications.filter { $0.processID == pid }
        return (SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), display)
    }

    /// Pixel size for a capture of `points`, rounded down to even numbers (the H.264 encoder needs them).
    static func pixelSize(points: CGSize, scale: CGFloat) -> (Int, Int) {
        let w = max(2, Int(points.width * scale) & ~1)
        let h = max(2, Int(points.height * scale) & ~1)
        return (w, h)
    }
}
