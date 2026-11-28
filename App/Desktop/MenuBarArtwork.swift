import AppKit

/// A template robot head that follows macOS menu-bar tint and accessibility contrast.
enum MenuBarArtwork {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 3, y: 1, width: 16, height: 16), xRadius: 6, yRadius: 6).fill()
            NSBezierPath(roundedRect: NSRect(x: 0.5, y: 6, width: 2, height: 6), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: NSRect(x: 19.5, y: 6, width: 2, height: 6), xRadius: 1, yRadius: 1).fill()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            for x in [6.5, 12.0] { NSBezierPath(roundedRect: NSRect(x: x, y: 5.5, width: 3.5, height: 7), xRadius: 1, yRadius: 1).fill() }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
