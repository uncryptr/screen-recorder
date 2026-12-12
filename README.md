<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="">
</p>

<h1 align="center">Screen Recorder</h1>

<p align="center">
  A modern drop-in replacement for the macOS screenshot toolbar.<br>
  Records straight to MP4, takes over Cmd+Shift+5 and Cmd+Shift+4, and annotates screenshots.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download the DMG</b></a> for macOS 26 on Apple silicon
</p>

![The toolbar with a selected area, as with Cmd+Shift+5](docs/toolbar.jpg)

The system toolbar only records MOV. This app has the same toolbar, modes and options, and saves recordings as MP4 (H.264 and AAC) that play everywhere, encoded with x264 while you record: about 1 to 2 Mbit/s for a Retina screen, 5 to 6 times smaller than the system's files at the same quality, with no conversion step after stopping.

On top of the system version:

- Press **Tab** while choosing a screenshot area to draw on it before saving: arrows, shapes, text, numbered steps, highlighter and pixelate.
- Click a window to set the selection to its frame, and drag the recorded area to a new place while recording.
- Recordings land in Downloads by default, screenshots wherever Save to points.

![Annotating a screenshot](docs/annotate.jpg)

## Install

1. Download `Screen-Recorder-<version>.dmg` from [Releases](../../releases/latest), open it and drag **Screen Recorder** to Applications. Opening the app straight from the disk image works too: it offers to move itself.
2. The app is not notarized by Apple, so macOS blocks the first launch. Open **System Settings > Privacy & Security**, scroll down to the message about Screen Recorder and click **Open Anyway**. Alternatively, in Terminal: `xattr -dr com.apple.quarantine "/Applications/Screen Recorder.app"`.
3. The app asks to turn off the system's screenshot shortcuts (Cmd+Shift+4, Ctrl+Cmd+Shift+4, Cmd+Shift+5). While they are on, macOS handles those keys itself. `scripts/restore-system-shortcut.sh` turns them back on.
4. The first time you open the toolbar, macOS asks for **Screen Recording** permission. Allow it under Privacy & Security > Screen & System Audio Recording, then press Cmd+Shift+5 again.

After that the app keeps itself running: it starts at login and is restarted if it crashes (see [Running in the background](#running-in-the-background)). To update, drag the new version to Applications and open it; it replaces the running copy.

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
| Select and move | V | Click a shape to select it and drag to move it. Its handles resize boxes, scale text, steps and pen strokes, and move the ends of lines and arrows (Shift keeps the proportions or snaps to 45 degrees). Delete removes it; color and width apply to the selection |
| Rectangle, Ellipse | R, E | Shift for a square or circle |
| Line, Arrow | L, A | Shift snaps to 45 degrees |
| Pen | P | Freehand |
| Highlighter | H | Marker-style box |
| Text | T | Click to type, Return to finish |
| Numbered step | S | Each click adds the next number |
| Pixelate | B | Hides what's under the box |

A shape you just drew stays selected, so its handles work right away with any tool. Seven colors and three stroke widths; tool, color and width are remembered. Cmd+Z and Shift+Cmd+Z undo and redo. **Save** (Return or Cmd+S) saves like any screenshot, **Copy** (Cmd+C) copies to the clipboard, Esc discards.

### The floating thumbnail

Click to open the file (Preview for screenshots, QuickTime Player for recordings), drag it into another app, swipe right to dismiss, or right-click for Show in Finder, Copy and Move to Trash.

### Differences from the system toolbar

- The file is saved right away, not when the thumbnail disappears.
- Clicking the thumbnail opens the file in Preview or QuickTime Player instead of the built-in markup and trim view.
- Clicking a window sets the selection to it, and the recorded area can be moved during a recording (see above).
- Options also has Open at Login and Quit, because the app has no Dock icon or menu.

## Running in the background

The app has no Dock icon. It writes a launch agent to `~/Library/LaunchAgents/local.screen-recorder.plist`, so launchd starts it at login and restarts it after a crash (errors go to `~/Library/Logs/Screen Recorder.log`). **Quit** in the Options menu stops it until the next login; **Options > Open at Login** removes the agent. macOS shows a one-time "App Background Activity" notice for it.

## Development

Building needs Xcode 26 (or its command line tools) and x264 from Homebrew. x264 is linked statically, so the built app doesn't need Homebrew.

```sh
brew install x264
scripts/setup-signing.sh    # once, see below
scripts/install.sh          # build, copy to ~/Applications and (re)start
scripts/make-dmg.sh         # build dist/Screen-Recorder-<version>.dmg
```

`swift build` makes a debug build. Run `.build/debug/ScreenRecorder` from a terminal that has Screen Recording permission to test without installing. Two hidden modes help during development:

```sh
.build/debug/ScreenRecorder --record-test 3 test.mp4 [--mic]   # record the main display, no UI
.build/debug/ScreenRecorder --readme-shots docs                 # render the README screenshots (debug builds only)
```

The screenshots are taken over a system wallpaper and include only the app's own windows, so nothing else on your screen ends up in them.

### Signing

macOS ties the Screen Recording permission to the app's code signature. Without a certificate every build is signed ad hoc with a new identity, and macOS asks for the permission again after each rebuild. `setup-signing.sh` creates a self-signed certificate "Screen Recorder Local Signing" in your login keychain (macOS asks for your password once to trust it); `build-app.sh` uses it when it exists. DMGs built with it keep the same identity across versions, so the permission survives updates. The certificate does not replace notarization, hence the Open Anyway step above.

### Layout

| Path | Contents |
| --- | --- |
| `Sources/ScreenRecorder/App` | Entry point, `AppController` (session flow), preferences, global hot key, system shortcut switch, launch agent, move to Applications |
| `Sources/ScreenRecorder/Toolbar` | The floating toolbar (SwiftUI in an `NSPanel`) and the Options menu |
| `Sources/ScreenRecorder/Annotate` | Annotation editor: shapes, canvas, tool bar |
| `Sources/ScreenRecorder/Overlay` | Selection overlay, Cmd+Shift+4 overlay, window and screen pickers, recording frame, countdown |
| `Sources/ScreenRecorder/Capture` | `Recorder` (SCStream frames into x264, AVAssetWriter for the MP4), `Screenshotter` (SCScreenshotManager), display helpers |
| `Sources/X264Encoder` | Small C wrapper around libx264 |
| `Sources/ScreenRecorder/Output` | File naming and save destinations, floating thumbnail |
| `Resources` | `Info.plist`, entitlements, app icon (`AppIcon.png` is the 1024 px source) |
| `scripts` | Build, install, DMG, signing and shortcut scripts; `make-icon.swift` redraws the icon |
| `docs` | README screenshots |

The app's own windows (toolbar, overlays, thumbnail) are excluded from every capture through the ScreenCaptureKit content filter, so they never show up in screenshots or recordings.

## Uninstall

```sh
launchctl bootout gui/$(id -u)/local.screen-recorder
rm ~/Library/LaunchAgents/local.screen-recorder.plist
scripts/restore-system-shortcut.sh   # or turn the shortcuts on in System Settings > Keyboard > Keyboard Shortcuts > Screenshots
rm -rf "/Applications/Screen Recorder.app" ~/Applications/"Screen Recorder.app"
defaults delete local.screen-recorder
```
