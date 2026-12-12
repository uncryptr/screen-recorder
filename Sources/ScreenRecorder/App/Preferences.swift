import AppKit
import Combine

enum CaptureMode: String, CaseIterable {
    case screenshotScreen
    case screenshotWindow
    case screenshotSelection
    case recordScreen
    case recordWindow
    case recordSelection

    var isRecording: Bool { self == .recordScreen || self == .recordWindow || self == .recordSelection }
    var usesSelection: Bool { self == .screenshotSelection || self == .recordSelection }
    /// Click a window to start; there is no Capture/Record button.
    var picksWindow: Bool { self == .screenshotWindow || self == .recordWindow }

    var title: String {
        switch self {
        case .screenshotScreen: "Capture Entire Screen"
        case .screenshotWindow: "Capture Selected Window"
        case .screenshotSelection: "Capture Selected Portion"
        case .recordScreen: "Record Entire Screen"
        case .recordWindow: "Record Selected Window"
        case .recordSelection: "Record Selected Portion"
        }
    }

    var symbol: String {
        switch self {
        case .screenshotScreen: "rectangle.inset.filled"
        case .screenshotWindow: "macwindow"
        case .screenshotSelection: "rectangle.dashed"
        case .recordScreen: "rectangle.inset.filled.badge.record"
        case .recordWindow: ToolbarIconButton.windowRecordSymbol
        case .recordSelection: "rectangle.dashed.badge.record"
        }
    }
}

/// x264 constant quality for recordings. Lower CRF means sharper and larger.
enum VideoQuality: String, CaseIterable {
    case high, medium, low

    var title: String {
        switch self {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }

    /// On screen content, Medium makes files about 30% smaller than High, Low about half the size.
    var crf: Float {
        switch self {
        case .high: 18
        case .medium: 23
        case .low: 28
        }
    }
}

enum SaveDestination: Hashable {
    case desktop
    case documents
    case downloads
    case clipboard
    case mail
    case messages
    case openInApp
    case folder(URL)

    var storageValue: String {
        switch self {
        case .desktop: "desktop"
        case .documents: "documents"
        case .downloads: "downloads"
        case .clipboard: "clipboard"
        case .mail: "mail"
        case .messages: "messages"
        case .openInApp: "preview"
        case .folder(let url): "folder:" + url.path
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "desktop": self = .desktop
        case "documents": self = .documents
        case "downloads": self = .downloads
        case "clipboard": self = .clipboard
        case "mail": self = .mail
        case "messages": self = .messages
        case "preview": self = .openInApp
        default:
            guard storageValue.hasPrefix("folder:") else { return nil }
            self = .folder(URL(fileURLWithPath: String(storageValue.dropFirst("folder:".count)), isDirectory: true))
        }
    }

    /// The folder files end up in, or nil when the file is only a temporary hand-off.
    var folderURL: URL? {
        let fm = FileManager.default
        switch self {
        case .desktop: return fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        case .documents: return fm.urls(for: .documentDirectory, in: .userDomainMask).first
        case .downloads: return fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
        case .folder(let url): return url
        default: return nil
        }
    }
}

/// A selection rectangle in the coordinate space of one display (Cocoa, origin bottom-left of that screen).
struct ScreenSelection: Equatable {
    var displayID: CGDirectDisplayID
    var rect: CGRect
}

/// User options, persisted in UserDefaults. Mirrors the Options menu of the macOS screenshot toolbar.
@MainActor
final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var mode: CaptureMode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    @Published var destination: SaveDestination { didSet { defaults.set(destination.storageValue, forKey: "destination") } }
    @Published var recentFolders: [URL] { didSet { defaults.set(recentFolders.map(\.path), forKey: "recentFolders") } }
    @Published var timerSeconds: Int { didSet { defaults.set(timerSeconds, forKey: "timerSeconds") } }
    /// AVCaptureDevice.uniqueID of the microphone, nil for none.
    @Published var microphoneID: String? { didSet { defaults.set(microphoneID, forKey: "microphoneID") } }
    @Published var showThumbnail: Bool { didSet { defaults.set(showThumbnail, forKey: "showThumbnail") } }
    @Published var rememberSelection: Bool { didSet { defaults.set(rememberSelection, forKey: "rememberSelection") } }
    @Published var showPointer: Bool { didSet { defaults.set(showPointer, forKey: "showPointer") } }
    @Published var showClicks: Bool { didSet { defaults.set(showClicks, forKey: "showClicks") } }
    /// Most frames per second a recording gets; frames where nothing changed are left out anyway.
    @Published var frameRate: Int { didSet { defaults.set(frameRate, forKey: "frameRate") } }
    @Published var videoQuality: VideoQuality { didSet { defaults.set(videoQuality.rawValue, forKey: "videoQuality") } }

    static let frameRates = [60, 30, 24, 15]

    var lastSelection: ScreenSelection? {
        get {
            guard let id = defaults.object(forKey: "selectionDisplay") as? UInt32,
                  let str = defaults.string(forKey: "selectionRect") else { return nil }
            return ScreenSelection(displayID: id, rect: NSRectFromString(str))
        }
        set {
            if let newValue {
                defaults.set(newValue.displayID, forKey: "selectionDisplay")
                defaults.set(NSStringFromRect(newValue.rect), forKey: "selectionRect")
            } else {
                defaults.removeObject(forKey: "selectionDisplay")
                defaults.removeObject(forKey: "selectionRect")
            }
        }
    }

    init() {
        Self.seedFromSystemScreenshotSettings()
        let d = UserDefaults.standard
        mode = CaptureMode(rawValue: d.string(forKey: "mode") ?? "") ?? .recordSelection
        destination = SaveDestination(storageValue: d.string(forKey: "destination") ?? "") ?? .downloads
        recentFolders = (d.stringArray(forKey: "recentFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
        timerSeconds = d.integer(forKey: "timerSeconds")
        microphoneID = d.string(forKey: "microphoneID")
        showThumbnail = d.object(forKey: "showThumbnail") as? Bool ?? true
        rememberSelection = d.object(forKey: "rememberSelection") as? Bool ?? true
        showPointer = d.bool(forKey: "showPointer")
        showClicks = d.bool(forKey: "showClicks")
        let fps = d.integer(forKey: "frameRate")
        frameRate = Self.frameRates.contains(fps) ? fps : 60
        videoQuality = VideoQuality(rawValue: d.string(forKey: "videoQuality") ?? "") ?? .high
    }

    func chooseFolder(_ url: URL) {
        destination = .folder(url)
        recentFolders = Array(([url] + recentFolders.filter { $0 != url }).prefix(3))
    }

    /// On first launch, take over what the user had set in the system screenshot toolbar.
    private static func seedFromSystemScreenshotSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "seeded") else { return }
        d.set(true, forKey: "seeded")
        guard let system = UserDefaults(suiteName: "com.apple.screencapture") else { return }

        switch system.string(forKey: "target") {
        case "clipboard": d.set("clipboard", forKey: "destination")
        case "mail": d.set("mail", forKey: "destination")
        case "messages": d.set("messages", forKey: "destination")
        case "preview": d.set("preview", forKey: "destination")
        default:
            if let location = system.string(forKey: "location") {
                let path = (location as NSString).expandingTildeInPath
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                if url.standardizedFileURL != desktop?.standardizedFileURL {
                    d.set("folder:" + url.path, forKey: "destination")
                    d.set([url.path], forKey: "recentFolders")
                }
            }
        }

        let video = system.bool(forKey: "video")
        let mode: CaptureMode = switch system.string(forKey: "style") {
        case "window": .screenshotWindow
        case "display": video ? .recordScreen : .screenshotScreen
        default: video ? .recordSelection : .screenshotSelection
        }
        d.set(mode.rawValue, forKey: "mode")
        if let showThumbnail = system.object(forKey: "show-thumbnail") as? Bool {
            d.set(showThumbnail, forKey: "showThumbnail")
        }
        if let pointer = system.object(forKey: "showsCursor") as? Bool {
            d.set(pointer, forKey: "showPointer")
        }
        if let clicks = system.object(forKey: "showsClicks") as? Bool {
            d.set(clicks, forKey: "showClicks")
        }
    }
}
