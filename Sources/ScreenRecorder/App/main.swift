import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            if AppLocation.moveToApplicationsIfWanted() { return }
            BackgroundAgent.resolveInstances {
                BackgroundAgent.setUp()
                let controller = AppController()
                controller.start()
                self.controller = controller
            }
        }
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the toolbar, like the Screenshot app.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { controller?.hotKeyPressed() }
        return false
    }
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--record-test") {
    // Diagnostic: `ScreenRecorder --record-test <seconds> <output.mp4> [--mic] [--window] [--fps n] [--crf n]`
    // records the main display, or with --window the frontmost normal window.
    let seconds = arguments.count > index + 1 ? Double(arguments[index + 1]) ?? 3 : 3
    let path = arguments.count > index + 2 ? arguments[index + 2] : "record-test.mp4"
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.removeItem(at: url)
    let mic = arguments.contains("--mic") ? AVCaptureDeviceDefaults.defaultMicrophoneID() : nil
    Task {
        do {
            let target: CaptureTarget = if arguments.contains("--window"), let window = await WindowPicker.onScreenWindows().first {
                .window(window.id)
            } else {
                .display(CGMainDisplayID())
            }
            func value(_ flag: String) -> String? {
                arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            }
            let recorder = Recorder(options: .init(target: target, microphoneID: mic, showClicks: false,
                                                   frameRate: Int32(value("--fps") ?? "") ?? 60,
                                                   crf: Float(value("--crf") ?? "") ?? 18),
                                    outputURL: url)
            try await recorder.start()
            try await Task.sleep(for: .seconds(seconds))
            try await recorder.stop()
            print("wrote \(url.path)")
            exit(0)
        } catch {
            FileHandle.standardError.write("record-test failed: \(error)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.run()
} else if let index = arguments.firstIndex(of: "--readme-shots") {
    #if DEBUG
    // Development: renders the README screenshots into the given folder.
    let folder = URL(fileURLWithPath: arguments.count > index + 1 ? arguments[index + 1] : "docs")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    DispatchQueue.main.async { MainActor.assumeIsolated { ReadmeShots.run(into: folder) } }
    app.run()
    #endif
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
