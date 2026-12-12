# Screen Recorder

A replacement for the macOS screenshot tools (Cmd+Shift+5 and Cmd+Shift+4) that saves screen recordings as MP4 instead of MOV. It has the same toolbar, modes and options as the system version, and screenshots work too, so it can take over the shortcuts completely.

Recordings are encoded with x264 while recording (`veryfast`, CRF 18) and written as MP4 (H.264 High, AAC audio from the microphone). That is 5 to 6 times smaller than the system recorder's files at the same quality, with no step after stopping: about 1 to 2 Mbit/s for a Retina screen instead of 3 to 9. It uses one to two CPU cores while the screen changes.

## Requirements

- macOS 26 on Apple silicon
- Xcode 26 or later, or the matching command line tools, to build
- x264 from Homebrew to build (`brew install x264`); it is linked statically, so the built app doesn't need it

## Install

```sh
scripts/setup-signing.sh   # once, optional but recommended (see below)
scripts/install.sh         # builds, copies to ~/Applications and starts the app
```

On first launch:

1. The app asks to turn off the system's screenshot shortcuts (Cmd+Shift+4, Ctrl+Cmd+Shift+4, Cmd+Shift+5). While they are on, macOS handles those keys itself and this app never sees them. `scripts/restore-system-shortcut.sh` turns them back on.
2. The first time you open the toolbar, macOS asks for **Screen Recording** permission. Allow it in System Settings > Privacy & Security > Screen & System Audio Recording, then reopen the app.
3. Nothing else: the app keeps itself running. It writes a launch agent to `~/Library/LaunchAgents/local.screen-recorder.plist`, so it starts at login and is restarted if it ever crashes (errors go to `~/Library/Logs/Screen Recorder.log`). **Quit** stops it until the next login; **Options > Open at Login** removes the agent. macOS shows a one-time "App Background Activity" notice for it.

### Why setup-signing.sh

macOS ties the Screen Recording permission to the app's code signature. Without a certificate, every build is signed ad hoc with a new identity, and macOS asks for the permission again after each rebuild. `setup-signing.sh` creates a self-signed certificate "Screen Recorder Local Signing" in your login keychain (macOS asks for your password once to trust it). `build-app.sh` uses it automatically when it exists.

## Usage

| Key | Action |
| --- | --- |
| Cmd+Shift+5 | Open or close the toolbar. While recording: show the toolbar with the stop button |
| Cmd+Shift+4 | Drag a region to take a screenshot right away (see below) |
| Ctrl+Cmd+Shift+4 | The same, copied to the clipboard |
| Return | Capture or start recording |
| Esc | Close the toolbar, cancel the timer |
| Ctrl+Cmd+Esc | Stop recording |

While recording, a stop button with the elapsed time sits in the menu bar.

Toolbar modes, from left to right: capture entire screen, capture selected window, capture selected portion, record entire screen, record selected portion. With more than one display, the entire screen modes ask you to click the screen you want.

The selection can be drawn, moved and resized with the handles; double-click inside it to start. The size in pixels shows while you drag. Outside the selection, the window under the pointer is highlighted: click to set the selection to that window's frame, or drag to draw your own.

While a selected portion is recorded, a dashed outline marks it. Drag the outline to move the recorded area; the video keeps its size. Clicks inside the outline go to the apps underneath.

### Cmd+Shift+4

Drag a region and it is captured on release, saved like the toolbar's screenshots (same Save to option, thumbnail, file name). The pointer shows its coordinates, the drag its size in points.

- Space: switch between region and window. In window mode, click a window to capture it; Option-click leaves out its shadow.
- While dragging: Shift locks one edge, Option resizes around the start point, holding Space moves the selection.
- Hold Control when releasing to copy to the clipboard instead.
- Esc cancels.

Options:

- **Save to**: Desktop, Documents, Downloads (the default), Clipboard, Mail, Messages, Preview or QuickTime Player, or any folder (the last three are listed). Recordings are always kept as a file: with Clipboard, Mail, Messages or QuickTime Player they go to Downloads and that file is copied or handed on
- **Timer**: none, 5 or 10 seconds
- **Microphone** (recording modes): none or any connected input
- **Show Floating Thumbnail**, **Remember Last Selection**, **Show Mouse Pointer** (screenshots) or **Show Mouse Clicks** (recordings)
- **Open at Login** (on by default, see above), **Quit**

On first launch the app takes over your settings from the system toolbar (save location, last mode, thumbnail, pointer and clicks).

Files are named like the system's: `Screenshot 2026-12-12 at 14.23.45.png`, `Screen Recording 2026-12-12 at 14.23.45.mp4`. Screenshots are PNGs with the display's DPI, so Retina captures open at their actual size.

### Annotating screenshots

Screenshots have two modes. By default they are saved right away. Press **Tab** while choosing a region or window (Cmd+Shift+4, or a screenshot mode of the toolbar, where the pencil button does the same) to annotate instead: the capture stays on screen with a tool bar next to it. Every new capture starts in the default mode.

| Tool | Key | |
| --- | --- | --- |
| Select and move | V | Click a shape to select it, drag to move, Delete removes it. Color and width apply to the selection |
| Rectangle, Ellipse | R, E | Shift for a square or circle |
| Line, Arrow | L, A | Shift snaps to 45 degrees |
| Pen | P | Freehand |
| Highlighter | H | Marker-style box |
| Text | T | Click to type, Return to finish |
| Numbered step | S | Each click adds the next number |
| Pixelate | B | Hides what's under the box |

Seven colors and three stroke widths; tool, color and width are remembered. Cmd+Z and Shift+Cmd+Z undo and redo. **Save** (Return or Cmd+S) saves like any screenshot, **Copy** (Cmd+C) copies to the clipboard, Esc discards.

### The floating thumbnail

Click to open the file (Preview for screenshots, QuickTime Player for recordings), drag it into another app, swipe right to dismiss, or right-click for Show in Finder, Copy and Move to Trash.

### Differences from the system toolbar

- The file is saved right away, not when the thumbnail disappears.
- Clicking the thumbnail opens the file in Preview or QuickTime Player instead of the built-in markup and trim view.
- Clicking a window sets the selection to it, and the recorded area can be moved during a recording (see above).
- Options also has Open at Login and Quit, because the app has no Dock icon or menu.

## Development

```sh
swift build                 # debug build
scripts/build-app.sh        # release .app in build/ (arm64)
```

Run `.build/debug/ScreenRecorder` from a terminal that has Screen Recording permission to test without installing. To check the recording pipeline without the UI:

```sh
.build/debug/ScreenRecorder --record-test 3 test.mp4 [--mic]
ffprobe test.mp4
```

### Layout

| Path | Contents |
| --- | --- |
| `Sources/ScreenRecorder/App` | Entry point, `AppController` (session flow), preferences, global hot key, system shortcut switch |
| `Sources/ScreenRecorder/Toolbar` | The floating toolbar (SwiftUI in an `NSPanel`) and the Options menu |
| `Sources/ScreenRecorder/Annotate` | Annotation editor: shapes, canvas, tool bar |
| `Sources/ScreenRecorder/Overlay` | Selection overlay, Cmd+Shift+4 overlay, window and screen pickers, recording frame, countdown |
| `Sources/ScreenRecorder/Capture` | `Recorder` (SCStream frames into x264, AVAssetWriter for the MP4), `Screenshotter` (SCScreenshotManager), display helpers |
| `Sources/X264Encoder` | Small C wrapper around libx264 |
| `Sources/ScreenRecorder/Output` | File naming and save destinations, floating thumbnail |
| `Resources` | `Info.plist`, entitlements, app icon (`AppIcon.png` is the 1024 px source) |
| `scripts` | Build, install, signing and shortcut scripts; `make-icon.swift` redraws the icon |

The app's own windows (toolbar, overlays, thumbnail) are excluded from every capture through the ScreenCaptureKit content filter, so they never show up in screenshots or recordings.

## Uninstall

```sh
launchctl bootout gui/$(id -u)/local.screen-recorder
rm ~/Library/LaunchAgents/local.screen-recorder.plist
scripts/restore-system-shortcut.sh
rm -rf ~/Applications/"Screen Recorder.app"
defaults delete local.screen-recorder
```
