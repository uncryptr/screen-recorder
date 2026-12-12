import AppKit

/// Started from the disk image (or from a quarantined copy macOS moved to a temporary place), the app
/// offers to move itself to Applications first. The launch agent needs a lasting path.
@MainActor
enum AppLocation {
    static var isTemporary: Bool {
        let path = Bundle.main.bundleURL.path
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// Returns true when the app moved itself and a new copy is starting; this one should then quit.
    static func moveToApplicationsIfWanted() -> Bool {
        guard isTemporary else { return false }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Move Screen Recorder to Applications?"
        alert.informativeText = "It is running from the disk image. In the Applications folder it can start at login and keep running in the background."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        do {
            let destination = try copyToApplications()
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error { NSAlert(error: error).runModal() }
                    NSApp.terminate(nil)
                }
            }
            return true
        } catch {
            let failure = NSAlert()
            failure.messageText = "Screen Recorder could not be moved."
            failure.informativeText = "\(error.localizedDescription)\n\nDrag it to the Applications folder in Finder instead."
            failure.runModal()
            return false
        }
    }

    private static func copyToApplications() throws -> URL {
        let fm = FileManager.default
        let name = Bundle.main.bundleURL.lastPathComponent
        var folder = URL(fileURLWithPath: "/Applications")
        if !fm.isWritableFile(atPath: folder.path) {
            folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destination = folder.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) {
            try fm.trashItem(at: destination, resultingItemURL: nil)
        }
        try fm.copyItem(at: Bundle.main.bundleURL, to: destination)
        // The person already chose to open this copy; without this, Gatekeeper would ask again.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", destination.path]
        try? xattr.run()
        xattr.waitUntilExit()
        return destination
    }
}
