import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine
import ServiceManagement

struct MicrophoneOption: Identifiable, Hashable {
    let id: String
    let name: String
}

@MainActor
final class AppController: ObservableObject {
    enum Phase {
        case idle
        case choosing
        case countdown
        case starting
        case recording
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var hasSelection = false
    /// Screenshots open in the annotation editor first. Tab switches it; every session starts off.
    @Published var annotate = false
    @Published private(set) var microphones: [MicrophoneOption] = []
    @Published private(set) var launchAtLogin = BackgroundAgent.isEnabled

    let prefs = Preferences()

    private var toolbar: ToolbarPanel?
    private var selectionOverlay: SelectionOverlay?
    private var windowPicker: WindowPicker?
    private var screenPicker: ScreenPicker?
    private var countdown: CountdownPanel?
    private var recorder: Recorder?
    private var recordingScreen: NSScreen?
    private var statusItem: NSStatusItem?
    private var statusTimer: Timer?
    private var keyMonitor: Any?
    private var toolbarHotKey: HotKey?
    private var selectionHotKeys: [HotKey] = []
    private var quickCapture: QuickCaptureOverlay?
    private var recordingFrame: RecordingFrame?
    private var pendingRegion: ScreenSelection?
    private var regionUpdateInFlight = false
    private var stopHotKey: HotKey?
    private var modeObserver: AnyCancellable?
    private var selection: ScreenSelection?
    private var annotationEditor: AnnotationEditor?

    func start() {
        toolbarHotKey = HotKey(keyCode: kVK_ANSI_5, modifiers: cmdKey | shiftKey) { [weak self] in
            self?.hotKeyPressed()
        }
        selectionHotKeys = [
            HotKey(keyCode: kVK_ANSI_4, modifiers: cmdKey | shiftKey) { [weak self] in
                self?.startQuickCapture(toClipboard: false)
            },
            HotKey(keyCode: kVK_ANSI_4, modifiers: cmdKey | shiftKey | controlKey) { [weak self] in
                self?.startQuickCapture(toClipboard: true)
            },
        ].compactMap { $0 }
        modeObserver = prefs.$mode.dropFirst().sink { [weak self] mode in
            DispatchQueue.main.async { self?.modeChanged(to: mode) }
        }
        offerToDisableSystemShortcut()
    }

    // MARK: Toolbar

    func hotKeyPressed() {
        guard annotationEditor == nil else { return }
        switch phase {
        case .idle: showToolbar()
        case .choosing, .countdown: cancel()
        case .starting: break
        case .recording: toolbar == nil ? showRecordingToolbar() : closeToolbar()
        }
    }

    func showToolbar() {
        guard ensureScreenCapturePermission() else { return }
        phase = .choosing
        refreshMicrophones()

        let screen = NSScreen.underMouse ?? NSScreen.screens[0]
        selection = prefs.rememberSelection ? SelectionOverlay.validated(prefs.lastSelection) : nil
        if selection == nil, prefs.rememberSelection {
            selection = SelectionOverlay.defaultSelection(on: screen)
        }
        hasSelection = selection != nil
        annotate = false

        presentToolbar(on: screen)
        installKeyMonitor()
        applyMode(prefs.mode)
    }

    private func showRecordingToolbar() {
        presentToolbar(on: recordingScreen ?? NSScreen.underMouse ?? NSScreen.screens[0])
        installKeyMonitor()
    }

    private func presentToolbar(on screen: NSScreen) {
        toolbar?.orderOut(nil)
        let panel = ToolbarPanel(content: ToolbarView(prefs: prefs, controller: self), screen: screen)
        toolbar = panel
        NSApp.activate()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    /// The close button: ends the session, or only hides the toolbar while recording.
    func closeToolbar() {
        if phase == .recording {
            toolbar?.orderOut(nil)
            toolbar = nil
            removeKeyMonitor()
        } else {
            cancel()
        }
    }

    private func cancel() {
        countdown?.cancel()
        countdown = nil
        tearDownOverlays()
        toolbar?.orderOut(nil)
        toolbar = nil
        removeKeyMonitor()
        if phase != .recording && phase != .starting { phase = .idle }
    }

    private func modeChanged(to mode: CaptureMode) {
        guard phase == .choosing else { return }
        applyMode(mode)
    }

    private func applyMode(_ mode: CaptureMode) {
        tearDownOverlays()

        if mode.usesSelection {
            let overlay = SelectionOverlay(selection: selection)
            overlay.onChange = { [weak self] new in
                guard let self else { return }
                selection = new
                hasSelection = new != nil
                if prefs.rememberSelection, let new { prefs.lastSelection = new }
            }
            overlay.onConfirm = { [weak self] in self?.performCapture() }
            overlay.show()
            selectionOverlay = overlay
        } else if mode.picksWindow {
            let picker = WindowPicker(recording: mode.isRecording)
            picker.onPick = { [weak self] id, screen in self?.begin(.window(id), screen: screen) }
            picker.show()
            windowPicker = picker
        }

        toolbar?.orderFrontRegardless()
    }

    private func tearDownOverlays() {
        selectionOverlay?.close()
        selectionOverlay = nil
        windowPicker?.close()
        windowPicker = nil
        screenPicker?.close()
        screenPicker = nil
    }

    // MARK: Cmd+Shift+4

    /// Drag a region (or Space for a window) and capture it right away, without the toolbar.
    /// Control held at the shortcut or when releasing copies the screenshot to the clipboard.
    func startQuickCapture(toClipboard: Bool) {
        guard quickCapture == nil, annotationEditor == nil else { return }
        switch phase {
        case .countdown, .starting: return
        case .choosing: cancel()
        case .idle, .recording: break
        }
        guard ensureScreenCapturePermission() else { return }

        let overlay = QuickCaptureOverlay()
        overlay.onFinish = { [weak self] result, screen in
            guard let self else { return }
            endQuickCapture()
            let clipboard = toClipboard || NSEvent.modifierFlags.contains(.control)
            let annotate = overlay.annotate
            let destination = clipboard ? SaveDestination.clipboard : prefs.destination
            switch result {
            case .region(let selection):
                takeScreenshot(.region(selection), screen: screen, destination: destination,
                               showPointer: false, thumbnail: !clipboard, annotate: annotate)
            case .window(let id, let shadow):
                takeScreenshot(.window(id), screen: screen, destination: destination,
                               showPointer: false, windowShadow: shadow, thumbnail: !clipboard, annotate: annotate)
            }
        }
        overlay.onCancel = { [weak self] in self?.endQuickCapture() }
        quickCapture = overlay
        NSApp.activate()
        overlay.show()
    }

    private func endQuickCapture() {
        quickCapture?.close()
        quickCapture = nil
    }

    // MARK: Capture flow

    /// The Capture/Record button, Return, or a double-click into the selection.
    func performCapture() {
        guard phase == .choosing else { return }
        switch prefs.mode {
        case .screenshotScreen, .recordScreen:
            if NSScreen.screens.count > 1 {
                tearDownOverlays()
                let picker = ScreenPicker(recording: prefs.mode.isRecording)
                picker.onPick = { [weak self] screen in self?.begin(.display(screen.displayID), screen: screen) }
                picker.show()
                screenPicker = picker
                toolbar?.orderOut(nil)
            } else if let screen = NSScreen.screens.first {
                begin(.display(screen.displayID), screen: screen)
            }
        case .screenshotSelection, .recordSelection:
            guard let selection, let screen = NSScreen.with(displayID: selection.displayID) else { return }
            if prefs.rememberSelection { prefs.lastSelection = selection }
            begin(.region(selection), screen: screen)
        case .screenshotWindow, .recordWindow:
            break
        }
    }

    private func begin(_ target: CaptureTarget, screen: NSScreen) {
        let recording = prefs.mode.isRecording
        let annotate = self.annotate && !recording
        tearDownOverlays()
        toolbar?.orderOut(nil)
        toolbar = nil

        let run = { [weak self] in
            guard let self else { return }
            countdown = nil
            removeKeyMonitor()
            if recording {
                startRecording(target, screen: screen)
            } else {
                phase = .idle
                takeScreenshot(target, screen: screen, destination: prefs.destination, showPointer: prefs.showPointer,
                               annotate: annotate)
            }
        }

        guard prefs.timerSeconds > 0 else { run(); return }
        phase = .countdown
        let center: CGPoint = switch target {
        case .region(let s): CGPoint(x: screen.frame.minX + s.rect.midX, y: screen.frame.minY + s.rect.midY)
        default: CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        }
        let panel = CountdownPanel(centeredOn: center)
        countdown = panel
        panel.start(seconds: prefs.timerSeconds, completion: run)
    }

    private func takeScreenshot(_ target: CaptureTarget, screen: NSScreen, destination: SaveDestination,
                                showPointer: Bool, windowShadow: Bool = true, thumbnail: Bool = true,
                                annotate: Bool = false) {
        Task {
            let result: Screenshotter.Result
            do {
                result = try await Screenshotter.capture(target, showPointer: showPointer, windowShadow: windowShadow)
            } catch {
                showError("The screenshot could not be taken.", error)
                return
            }
            OutputHandler.playShutterSound()
            guard annotate else {
                deliverScreenshot(result, screen: screen, destination: destination, thumbnail: thumbnail)
                return
            }
            var region: CGRect?
            if case .region(let selection) = target {
                region = selection.rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
            }
            let pointSize = CGSize(width: CGFloat(result.image.width) / result.scale,
                                   height: CGFloat(result.image.height) / result.scale)
            let editor = AnnotationEditor(
                image: result.image, scale: result.scale,
                frame: AnnotationEditor.frame(for: pointSize, on: screen, region: region), screen: screen
            ) { [weak self] outcome in
                guard let self else { return }
                annotationEditor = nil
                switch outcome {
                case .save(let image):
                    deliverScreenshot(.init(image: image, scale: result.scale), screen: screen,
                                      destination: destination, thumbnail: thumbnail)
                case .copy(let image):
                    deliverScreenshot(.init(image: image, scale: result.scale), screen: screen,
                                      destination: .clipboard, thumbnail: false)
                case .cancel:
                    break
                }
            }
            annotationEditor = editor
            editor.show()
        }
    }

    private func deliverScreenshot(_ result: Screenshotter.Result, screen: NSScreen, destination: SaveDestination,
                                   thumbnail: Bool) {
        do {
            guard let data = Screenshotter.pngData(result) else { return }
            let temp = OutputHandler.scratchFolder.appendingPathComponent(OutputHandler.fileName(for: .screenshot))
            try data.write(to: temp)
            let image = NSImage(cgImage: result.image,
                                size: CGSize(width: CGFloat(result.image.width) / result.scale,
                                             height: CGFloat(result.image.height) / result.scale))
            let url = try OutputHandler.deliver(file: temp, kind: .screenshot, destination: destination, image: image)
            if thumbnail, prefs.showThumbnail {
                ThumbnailPanel.show(image: image, fileURL: url, kind: .screenshot, on: screen)
            }
        } catch {
            showError("The screenshot could not be saved.", error)
        }
    }

    private func startRecording(_ target: CaptureTarget, screen: NSScreen) {
        phase = .starting
        Task {
            let micID = await usableMicrophoneID()
            let url = OutputHandler.scratchFolder.appendingPathComponent(OutputHandler.fileName(for: .recording))
            let recorder = Recorder(options: .init(target: target, microphoneID: micID, showClicks: prefs.showClicks,
                                                   frameRate: Int32(prefs.frameRate), crf: prefs.videoQuality.crf),
                                    outputURL: url)
            recorder.onUnexpectedStop = { [weak self, weak recorder] _ in
                guard let self, let recorder, self.recorder === recorder else { return }
                self.endRecordingUI()
                self.deliverRecording(recorder)
            }
            do {
                try await recorder.start()
            } catch {
                phase = .idle
                showError("The recording could not be started.", error)
                return
            }
            self.recorder = recorder
            recordingScreen = screen
            recordingStartedAt = Date()
            phase = .recording
            showStatusItem()
            if case .region(let selection) = target { showRecordingFrame(selection) }
            stopHotKey = HotKey(keyCode: kVK_Escape, modifiers: cmdKey | controlKey) { [weak self] in
                self?.stopRecording()
            }
        }
    }

    func stopRecording() {
        guard phase == .recording, let recorder else { return }
        endRecordingUI()
        Task {
            do {
                try await recorder.stop()
            } catch {
                showError("The recording could not be finished.", error)
            }
            deliverRecording(recorder)
        }
    }

    private func endRecordingUI() {
        recordingFrame?.close()
        recordingFrame = nil
        pendingRegion = nil
        toolbar?.orderOut(nil)
        toolbar = nil
        removeKeyMonitor()
        removeStatusItem()
        stopHotKey = nil
        phase = .idle
        recordingStartedAt = nil
    }

    private func deliverRecording(_ recorder: Recorder) {
        if self.recorder === recorder { self.recorder = nil }
        let screen = recordingScreen ?? NSScreen.screens[0]
        let source = recorder.outputURL
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        Task {
            let poster = await OutputHandler.posterFrame(for: source)
            do {
                let url = try OutputHandler.deliver(file: source, kind: .recording, destination: prefs.destination)
                if prefs.showThumbnail, let poster {
                    ThumbnailPanel.show(image: poster, fileURL: url, kind: .recording, on: screen)
                }
            } catch {
                showError("The recording could not be saved.", error)
            }
        }
    }

    // MARK: Moving the recorded region

    private func showRecordingFrame(_ selection: ScreenSelection) {
        guard let frame = RecordingFrame(selection: selection) else { return }
        frame.onMove = { [weak self] new in self?.moveRecordedRegion(to: new) }
        frame.show()
        recordingFrame = frame
    }

    /// Follows the dragged frame. Only one stream update runs at a time; the latest position wins.
    private func moveRecordedRegion(to selection: ScreenSelection) {
        if prefs.rememberSelection { prefs.lastSelection = selection }
        pendingRegion = selection
        guard !regionUpdateInFlight, let recorder else { return }
        regionUpdateInFlight = true
        Task {
            while let next = pendingRegion {
                pendingRegion = nil
                await recorder.move(to: next)
            }
            regionUpdateInFlight = false
        }
    }

    // MARK: Menu bar item while recording

    private func showStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: "Stop Recording")
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.toolTip = "Stop Recording (Ctrl+Cmd+Esc)"
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
        updateStatusTitle()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatusTitle() }
        }
    }

    private func updateStatusTitle() {
        guard let start = recordingStartedAt else { return }
        statusItem?.button?.title = " " + elapsedString(from: start, to: Date())
    }

    private func removeStatusItem() {
        statusTimer?.invalidate()
        statusTimer = nil
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    @objc private func statusItemClicked() { stopRecording() }

    // MARK: Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape:
                closeToolbar()
                return nil
            case kVK_Tab where phase == .choosing && !prefs.mode.isRecording:
                annotate.toggle()
                return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                performCapture()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: Options

    func chooseOtherLocation() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where to save screenshots and recordings."
        panel.level = NSWindow.Level(rawValue: OverlayLevel.toolbar.rawValue + 1)
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            prefs.chooseFolder(url)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try BackgroundAgent.setEnabled(enabled)
        } catch {
            showError("Open at Login could not be changed.", error)
        }
        refreshLaunchAtLogin()
    }

    func refreshLaunchAtLogin() {
        launchAtLogin = BackgroundAgent.isEnabled
    }

    private func refreshMicrophones() {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                       mediaType: .audio, position: .unspecified)
        microphones = session.devices.map { MicrophoneOption(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The chosen microphone if it is still connected and we may use it, nil otherwise.
    private func usableMicrophoneID() async -> String? {
        guard let id = prefs.microphoneID, microphones.contains(where: { $0.id == id }) else { return nil }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return id
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio) ? id : nil
        default: return nil
        }
    }

    // MARK: Permissions and errors

    private func ensureScreenCapturePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        return false
    }

    private func offerToDisableSystemShortcut() {
        let enabled = SystemShortcut.enabledOnes
        guard !enabled.isEmpty, !UserDefaults.standard.bool(forKey: "skipShortcutPrompt") else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "macOS still uses the screenshot shortcuts"
        alert.informativeText = "While the system shortcuts for screenshots (Cmd+Shift+4, Cmd+Shift+5) are on, macOS handles those keys itself and Screen Recorder can't receive them. Turn them off? You can turn them back on in System Settings > Keyboard > Keyboard Shortcuts > Screenshots."
        alert.addButton(withTitle: "Turn Off System Shortcuts")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: "skipShortcutPrompt") }
        guard response == .alertFirstButtonReturn else { return }
        do {
            try SystemShortcut.setEnabled(false, enabled)
        } catch {
            showError("The system shortcuts could not be turned off.", error)
        }
    }

    private func showError(_ message: String, _ error: Error) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
