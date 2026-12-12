import AppKit
import AVFoundation

/// Names, stores and hands off finished captures according to the "Save to" option.
@MainActor
enum OutputHandler {
    enum Kind {
        case screenshot
        case recording

        var baseName: String { self == .screenshot ? "Screenshot" : "Screen Recording" }
        var fileExtension: String { self == .screenshot ? "png" : "mp4" }
        var viewerBundleID: String { self == .screenshot ? "com.apple.Preview" : "com.apple.QuickTimePlayerX" }
    }

    /// Scratch folder for recordings in progress and files that are only handed to another app.
    static var scratchFolder: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Screen Recorder", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// "Screen Recording 2026-12-12 at 14.23.45.mp4", like the system names them.
    static func fileName(for kind: Kind, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(kind.baseName) \(formatter.string(from: date)).\(kind.fileExtension)"
    }

    static func uniqueURL(in folder: URL, name: String) -> URL {
        var url = folder.appendingPathComponent(name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }

    /// Moves or writes the capture to its destination and returns where the file now lives.
    /// Recordings always end up as a file: with Clipboard, Mail, Messages or QuickTime Player they are
    /// saved to Downloads first and that file is handed on.
    static func deliver(file source: URL, kind: Kind, destination: SaveDestination, image: NSImage? = nil) throws -> URL {
        if let folder = destination.folderURL {
            return try move(source, to: folder)
        }
        var source = source
        if kind == .recording, let downloads = SaveDestination.downloads.folderURL {
            source = try move(source, to: downloads)
        }

        switch destination {
        case .clipboard:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if kind == .screenshot, let image {
                pasteboard.writeObjects([image])
            } else {
                pasteboard.writeObjects([source as NSURL])
            }
        case .mail:
            NSSharingService(named: .composeEmail)?.perform(withItems: [source])
        case .messages:
            NSSharingService(named: .composeMessage)?.perform(withItems: [source])
        case .openInApp:
            open(source, kind: kind)
        default:
            break
        }
        return source
    }

    private static func move(_ source: URL, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = uniqueURL(in: folder, name: source.lastPathComponent)
        try FileManager.default.moveItem(at: source, to: target)
        return target
    }

    static func open(_ url: URL, kind: Kind) {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: kind.viewerBundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    static func playShutterSound() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        NSSound(contentsOfFile: path, byReference: true)?.play()
    }

    static func posterFrame(for url: URL) async -> NSImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        return NSImage(cgImage: frame.image, size: .zero)
    }
}
