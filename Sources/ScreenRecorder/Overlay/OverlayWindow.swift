import AppKit

enum OverlayLevel {
    /// Above the menu bar and Dock, below pop-up menus (so the Options menu still opens on top).
    static let overlay = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
    static let toolbar = NSWindow.Level(rawValue: overlay.rawValue + 1)
    static let thumbnail = toolbar
}

/// A borderless, transparent window that covers one screen.
///
/// It is a non-activating panel: it can become key and receive keys (Esc, Return, Tab, Space)
/// without the app becoming the active app. Activating from a global shortcut doesn't always work
/// (macOS may refuse it), and then keys would go to the app that was in front.
final class OverlayWindow: NSPanel {
    let screenRef: NSScreen

    init(screen: NSScreen, view: NSView) {
        screenRef = screen
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = OverlayLevel.overlay
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        contentView = view
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum Cursors {
    /// macOS shows a camera while picking a window or screen; there is no public cursor for it.
    static let camera: NSCursor = {
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return .crosshair }
        let size = CGSize(width: symbol.size.width + 4, height: symbol.size.height + 4)
        let image = NSImage(size: size, flipped: false) { rect in
            // White outline for contrast on dark backgrounds.
            let outline = symbol.tinted(.white)
            for dx in [-1.0, 0, 1] {
                for dy in [-1.0, 0, 1] {
                    outline.draw(in: CGRect(x: 2 + dx, y: 2 + dy, width: symbol.size.width, height: symbol.size.height))
                }
            }
            symbol.tinted(.black).draw(in: CGRect(x: 2, y: 2, width: symbol.size.width, height: symbol.size.height))
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: size.width / 2, y: size.height / 2))
    }()
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
