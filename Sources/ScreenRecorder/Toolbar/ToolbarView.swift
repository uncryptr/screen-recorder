import SwiftUI

struct ToolbarView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var controller: AppController

    var body: some View {
        HStack(spacing: 2) {
            ToolbarIconButton(symbol: "xmark.circle.fill", help: "Close", size: 17, dimmed: true) {
                controller.closeToolbar()
            }
            .padding(.trailing, 2)

            if controller.phase == .recording {
                ToolbarDivider()
                recordingControls
            } else {
                ToolbarDivider()
                ForEach([CaptureMode.screenshotScreen, .screenshotWindow, .screenshotSelection], id: \.self, content: modeButton)
                ToolbarIconButton(symbol: "pencil.tip.crop.circle", help: "Annotate After Capture (Tab)",
                                  size: 18, width: 36, selected: controller.annotate && !prefs.mode.isRecording) {
                    controller.annotate.toggle()
                }
                .disabled(prefs.mode.isRecording)
                .opacity(prefs.mode.isRecording ? 0.35 : 1)
                ToolbarDivider()
                ForEach([CaptureMode.recordScreen, .recordWindow, .recordSelection], id: \.self, content: modeButton)
                ToolbarDivider()
                OptionsMenu(prefs: prefs, controller: controller)
                if !prefs.mode.picksWindow {
                    captureButton
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .toolbarBackground()
        .environment(\.colorScheme, .dark)
    }

    private func modeButton(_ mode: CaptureMode) -> some View {
        ToolbarIconButton(symbol: mode.symbol, help: mode.title, selected: prefs.mode == mode) {
            prefs.mode = mode
        }
    }

    private var captureButton: some View {
        ToolbarTextButton(title: prefs.mode.isRecording ? "Record" : "Capture") {
            controller.performCapture()
        }
        .disabled(prefs.mode.usesSelection && !controller.hasSelection)
        .opacity(prefs.mode.usesSelection && !controller.hasSelection ? 0.45 : 1)
        .padding(.leading, 4)
    }

    private var recordingControls: some View {
        Button {
            controller.stopRecording()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "stop.circle")
                    .font(.system(size: 17))
                Text("Stop Recording")
                    .font(.system(size: 13, weight: .medium))
                if let start = controller.recordingStartedAt {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        Text(elapsedString(from: start, to: context.date))
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}

func elapsedString(from start: Date, to now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(start)))
    let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

struct ToolbarIconButton: View {
    /// SF Symbols has no window with a record badge; this name draws one.
    static let windowRecordSymbol = "macwindow.badge.record"

    let symbol: String
    let help: String
    var size: CGFloat = 20
    var width: CGFloat = 42
    var selected = false
    var dimmed = false
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.toolbarTooltip) private var tooltip

    @ViewBuilder private var icon: some View {
        if symbol == Self.windowRecordSymbol {
            // Like the system's .badge.record symbols: the window is cut away around the badge.
            let badge = size * 0.64
            Image(systemName: "macwindow")
                .mask {
                    Rectangle()
                        .overlay(alignment: .bottomTrailing) {
                            Circle()
                                .frame(width: badge + 3, height: badge + 3)
                                .offset(x: badge * 0.24 + 1.5, y: badge * 0.2 + 1.5)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "record.circle")
                        .font(.system(size: badge, weight: .bold))
                        .offset(x: badge * 0.24, y: badge * 0.2)
                }
        } else {
            Image(systemName: symbol)
        }
    }

    var body: some View {
        Button {
            tooltip?.hide()
            action()
        } label: {
            icon
                .font(.system(size: size, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(dimmed ? Color.white.opacity(hovering ? 0.85 : 0.55) : .white)
                .frame(width: dimmed ? 30 : width, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(selected ? 0.2 : (hovering && !dimmed ? 0.08 : 0)))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .toolbarTooltip(help)
    }
}

struct ToolbarTextButton: View {
    let title: String
    var prominent = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(prominent ? 0.16 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}

struct ToolbarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 6)
    }
}

private struct OptionsMenu: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var controller: AppController

    var body: some View {
        Menu {
            Section("Save to") {
                Picker("Save to", selection: $prefs.destination) {
                    Text("Desktop").tag(SaveDestination.desktop)
                    Text("Documents").tag(SaveDestination.documents)
                    Text("Downloads").tag(SaveDestination.downloads)
                    Text("Clipboard").tag(SaveDestination.clipboard)
                    Text("Mail").tag(SaveDestination.mail)
                    Text("Messages").tag(SaveDestination.messages)
                    Text(prefs.mode.isRecording ? "QuickTime Player" : "Preview").tag(SaveDestination.openInApp)
                    ForEach(prefs.recentFolders, id: \.self) { folder in
                        Text(FileManager.default.displayName(atPath: folder.path)).tag(SaveDestination.folder(folder))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button("Other Location...") { controller.chooseOtherLocation() }
            }

            Section("Timer") {
                Picker("Timer", selection: $prefs.timerSeconds) {
                    Text("None").tag(0)
                    Text("5 Seconds").tag(5)
                    Text("10 Seconds").tag(10)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            if prefs.mode.isRecording {
                Section("Microphone") {
                    Picker("Microphone", selection: $prefs.microphoneID) {
                        Text("None").tag(String?.none)
                        ForEach(controller.microphones) { mic in
                            Text(mic.name).tag(String?.some(mic.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Video") {
                    Picker("Frame Rate", selection: $prefs.frameRate) {
                        ForEach(Preferences.frameRates, id: \.self) { fps in
                            Text("\(fps) fps").tag(fps)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("Quality", selection: $prefs.videoQuality) {
                        ForEach(VideoQuality.allCases, id: \.self) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }

            Section("Options") {
                Toggle("Show Floating Thumbnail", isOn: $prefs.showThumbnail)
                Toggle("Remember Last Selection", isOn: $prefs.rememberSelection)
                if prefs.mode.isRecording {
                    Toggle("Show Mouse Clicks", isOn: $prefs.showClicks)
                } else {
                    Toggle("Show Mouse Pointer", isOn: $prefs.showPointer)
                }
            }

            Divider()
            Toggle("Open at Login", isOn: Binding(get: { controller.launchAtLogin },
                                                  set: { controller.setLaunchAtLogin($0) }))
            Button("Quit Screen Recorder") { NSApp.terminate(nil) }
        } label: {
            HStack(spacing: 3) {
                Text("Options")
                    .font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

extension View {
    @ViewBuilder
    func toolbarBackground() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: 14))
        } else {
            self
                .background(VisualEffectBackground())
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.12)))
        }
    }
}
