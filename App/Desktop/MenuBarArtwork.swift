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

    /// Shown while Watch is recording: the same head in solid red with a pulsing halo, so it is obvious the screen is being observed.
    static func watching(phase: Bool) -> NSImage {
        NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            NSColor.systemRed.withAlphaComponent(phase ? 0.35 : 0.12).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 22, height: 18), xRadius: 8, yRadius: 8).fill()
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: NSRect(x: 4, y: 2, width: 14, height: 14), xRadius: 5.5, yRadius: 5.5).fill()
            NSColor.white.setFill()
            // Eyes look left and right in turn, as if reading the screen.
            let shift: CGFloat = phase ? 0.8 : -0.8
            for x in [7.0, 12.0] { NSBezierPath(roundedRect: NSRect(x: x + shift, y: 6, width: 3, height: 6), xRadius: 1, yRadius: 1).fill() }
            return true
        }
    }

    /// Shown while the recording is being turned into a skill.
    static let learning: NSImage = {
        NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            NSColor.systemOrange.setFill()
            NSBezierPath(roundedRect: NSRect(x: 4, y: 2, width: 14, height: 14), xRadius: 5.5, yRadius: 5.5).fill()
            NSColor.white.setFill()
            for x in [7.0, 12.0] { NSBezierPath(rect: NSRect(x: x, y: 8, width: 3, height: 2)).fill() }
            return true
        }
    }()
}
