<h1 align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt=""><br>
  Screen Recorder
</h1>

<p align="center">
  A modern drop-in replacement for the Mac's screenshot tool.<br>
  Same shortcuts, same toolbar, but videos are saved as MP4 and you can draw on screenshots.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> for Macs with an Apple chip (M1 or newer) and macOS Tahoe 26
</p>

![The toolbar with a selected area](docs/toolbar.jpg)

## Why use it

- **Videos that play everywhere.** The Mac's own recorder saves `.mov` files. This one saves `.mp4`, which works on Windows, phones, in browsers, chat apps and email. The files are also about five times smaller.
- **Draw on screenshots.** Add arrows, boxes, text and numbers, or blur out private details before you save.
- **Nothing new to learn.** It uses the same keyboard shortcuts and looks like the tool you already know.

![Drawing on a screenshot](docs/annotate.jpg)

## Install

1. Click **Download** above. On the page that opens, click the file `Screen-Recorder-....dmg` under **Assets**, then open it from your Downloads folder.
2. In the window that opens, drag **Screen Recorder** onto the **Applications** folder.
3. Open Screen Recorder from your Applications folder. The first time, macOS refuses to open it, because the app doesn't come from the App Store or a registered Apple developer. Click **Done**, then:
   - open **System Settings** and go to **Privacy & Security**,
   - scroll down to the message about Screen Recorder, click **Open Anyway** and confirm with your password or Touch ID.

   You only have to do this once.
4. The app asks to take over the screenshot shortcuts. Click **Turn Off System Shortcuts**. Otherwise the keys keep opening Apple's tool.
5. Press <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>5</kbd>. The first time, macOS asks whether Screen Recorder may record the screen. Click **Open System Settings**, switch on **Screen Recorder** and, if asked, click **Quit & Reopen**.

That's it. From now on the app starts by itself when you log in. It has no icon in the Dock.

## Take a screenshot

| Press | What happens |
| --- | --- |
| <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>4</kbd> | Drag over the area you want. The screenshot is taken when you let go. |
| <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>4</kbd>, then <kbd>Space</kbd> | Click a window to take a screenshot of just that window. |
| <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>5</kbd> | Opens the toolbar, where you choose the whole screen, a window or an area. |

Hold <kbd>Control</kbd> as well to copy the screenshot instead of saving it, so you can paste it straight into a chat or document. Press <kbd>Esc</kbd> to cancel.

A small preview appears in the bottom right corner. Click it to open the screenshot, or drag it into another app.

## Draw on a screenshot

While you are choosing the area, press <kbd>Tab</kbd>. When you let go, the screenshot stays on screen with a row of tools below it. In the toolbar, the pencil button does the same.

- Pick a tool, a color and a line thickness, then draw on the screenshot.
- The tools: arrow, box, circle, line, pen, highlighter, text, numbered steps and pixelate (to hide passwords or names).
- To change something you drew, choose the pointer tool on the left and click it. Drag it to move it, drag the white dots to make it bigger or smaller, or press <kbd>Delete</kbd> to remove it.
- <kbd>Command</kbd> <kbd>Z</kbd> undoes the last step.
- Click **Save** (or press <kbd>Return</kbd>) to save, **Copy** to copy it, or press <kbd>Esc</kbd> to throw it away.

## Record your screen

1. Press <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>5</kbd>.
2. In the toolbar, pick one of the three buttons with a small dot:
   - **Record Entire Screen**, then click **Record**.
   - **Record Selected Window**, then click the window you want. Recording starts right away and shows only that window, even if you move it or other windows cover it.
   - **Record Selected Portion**: drag the dashed frame into place (or click a window to fit the frame to it), then click **Record**.
3. To stop, click the stop button in the menu bar at the top of the screen.

To record your voice too, choose a microphone under **Options** before you start. While recording, you can drag the dashed frame to show a different part of the screen.

Under **Options**, **Frame Rate** and **Quality** change how videos are saved. 60 frames per second looks smoothest; 30 or fewer is enough for slides and documents. Lower quality makes smaller files (Medium about a third smaller than High, Low about half the size), but small text gets blurrier.

## Where your files go

Screenshots and recordings are saved in your **Downloads** folder. If you had picked a different folder for the Mac's own screenshots, that folder is used instead.

To change it, press <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>5</kbd>, click **Options** and choose a place under **Save to**, for example the Desktop. If you choose Clipboard, recordings still go to Downloads, because a video can't be pasted.

**Options** also has a timer (5 or 10 seconds before the capture starts) and settings for the preview and the mouse pointer.

## Questions

**macOS says the app can't be opened.**
Repeat step 3 of the installation: System Settings, Privacy & Security, Open Anyway.

**The shortcut still opens Apple's screenshot tool.**
Open Screen Recorder from the Applications folder again and click **Turn Off System Shortcuts** when it asks.

**The recording only shows my wallpaper, or the app keeps asking for permission.**
Open System Settings, Privacy & Security, Screen & System Audio Recording, and make sure Screen Recorder is switched on. Then open the app again.

**How do I update?**
Download the new version, drag it to Applications like the first time (replace the old one) and open it.

## Uninstall

1. Press <kbd>Shift</kbd> <kbd>Command</kbd> <kbd>5</kbd>, click **Options** and switch off **Open at Login**.
2. In the same menu, click **Quit Screen Recorder**.
3. Drag Screen Recorder from your Applications folder to the Trash.
4. To get Apple's screenshot shortcuts back, open System Settings, Keyboard, Keyboard Shortcuts, Screenshots, and switch them on again.
