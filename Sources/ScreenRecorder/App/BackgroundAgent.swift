import AppKit
import ServiceManagement

/// Keeps the app running with a launch agent in ~/Library/LaunchAgents: launchd starts it at login
/// and restarts it after a crash. Quit ends it until the next login.
@MainActor
enum BackgroundAgent {
    static let label = "local.screen-recorder"
    private static let quitNotification = Notification.Name("local.screen-recorder.quit")

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    private static var domain: String { "gui/\(getuid())" }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// True when launchd started this process through the agent.
    static var launchedByAgent: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    /// Makes sure only one instance runs. The agent's instance takes over from one that was opened by
    /// hand, and so does a newer or moved copy opened by hand (an update); any other second instance
    /// quits. Calls `ready` once this instance may take the hot keys.
    static func resolveInstances(ready: @escaping () -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: quitNotification, object: nil, queue: .main) { note in
            guard (note.object as? String) != String(ProcessInfo.processInfo.processIdentifier) else { return }
            NSApp.terminate(nil)
        }

        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard !others.isEmpty else { ready(); return }
        guard launchedByAgent || others.contains(where: isOutdated) else { exit(0) }

        DistributedNotificationCenter.default().postNotificationName(
            quitNotification, object: String(ProcessInfo.processInfo.processIdentifier), deliverImmediately: true)
        // Wait for the old instance to let go of the hot keys.
        func poll(_ attempt: Int) {
            if others.allSatisfy(\.isTerminated) || attempt > 40 {
                ready()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll(attempt + 1) }
            }
        }
        poll(0)
    }

    /// True when `other` runs from another place or started before this copy's executable was written.
    private static func isOutdated(_ other: NSRunningApplication) -> Bool {
        if other.bundleURL?.resolvingSymlinksInPath() != Bundle.main.bundleURL.resolvingSymlinksInPath() { return true }
        guard let path = Bundle.main.executablePath,
              let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              let launched = other.launchDate else { return false }
        return launched < modified
    }

    /// Called on every launch. Writes the agent for this copy of the app; when the app was opened by
    /// hand, loads it, and the agent's instance then takes over.
    static func setUp() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "agentWanted") == nil {
            defaults.set(true, forKey: "agentWanted")
        }
        removeEarlierLoginItems()
        // Not from the disk image: the agent would point at a path that goes away.
        guard defaults.bool(forKey: "agentWanted"), !AppLocation.isTemporary else { return }
        try? writePlist()
        if !launchedByAgent { load() }
    }

    static func setEnabled(_ enabled: Bool) throws {
        UserDefaults.standard.set(enabled, forKey: "agentWanted")
        if enabled {
            try writePlist()
            if !launchedByAgent { load() }
        } else if isEnabled {
            // Only the file goes; the running instance stays until Quit or logout.
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    private static func writePlist() throws {
        guard let executable = Bundle.main.executablePath else { return }
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Screen Recorder.log")
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            // Restart after a crash, but not after Quit.
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? label],
            "StandardErrorPath": logs.path,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? Data(contentsOf: plistURL)) != data { try data.write(to: plistURL) }
    }

    /// (Re)loads the agent into launchd, which starts it right away.
    private static func load() {
        launchctl(["bootout", "\(domain)/\(label)"])
        launchctl(["bootstrap", domain, plistURL.path])
    }

    /// Earlier versions used a login item or an SMAppService agent; both would start a second instance.
    private static func removeEarlierLoginItems() {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        let old = SMAppService.agent(plistName: "local.screen-recorder.agent.plist")
        if old.status != .notRegistered && old.status != .notFound { try? old.unregister() }
    }

    @discardableResult
    private static func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
