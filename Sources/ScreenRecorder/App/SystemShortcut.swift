import Foundation

/// The system's own screenshot shortcuts this app takes over (symbolic hot keys in
/// com.apple.symbolichotkeys). While one is on, macOS handles the key itself and our hot key never fires.
enum SystemShortcut: String, CaseIterable {
    /// Cmd+Shift+5, "Screenshot and recording options".
    case toolbar = "184"
    /// Cmd+Shift+4, "Save picture of selected area as a file".
    case selectionToFile = "30"
    /// Ctrl+Cmd+Shift+4, "Copy picture of selected area to the clipboard".
    case selectionToClipboard = "31"

    /// Character code, virtual key code and modifier mask of the stock binding.
    private var parameters: [Int] {
        switch self {
        case .toolbar: [53, 23, 0x120000]
        case .selectionToFile: [52, 21, 0x120000]
        case .selectionToClipboard: [52, 21, 0x160000]
        }
    }

    var isEnabled: Bool {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
              let entry = all[rawValue] as? [String: Any] else {
            return true // absent means the default, which is on
        }
        return (entry["enabled"] as? Bool) ?? true
    }

    static var enabledOnes: [SystemShortcut] { allCases.filter(\.isEnabled) }

    static func setEnabled(_ enabled: Bool, _ shortcuts: [SystemShortcut]) throws {
        for shortcut in shortcuts {
            let params = shortcut.parameters.map { "<integer>\($0)</integer>" }.joined()
            let value = "<dict><key>enabled</key><\(enabled ? "true" : "false")/><key>value</key><dict>"
                + "<key>parameters</key><array>\(params)</array><key>type</key><string>standard</string></dict></dict>"
            try run("/usr/bin/defaults", ["write", "com.apple.symbolichotkeys", "AppleSymbolicHotKeys", "-dict-add", shortcut.rawValue, value])
        }
        try run("/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings", ["-u"])
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
    }
}
