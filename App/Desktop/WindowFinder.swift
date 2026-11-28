import AppKit

struct WindowFinder {
    static func windows() -> [WindowContext] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw), bounds.width > 80, bounds.height > 60,
                  let id = info[kCGWindowNumber as String] as? UInt32 else { return nil }
            return WindowContext(windowID: id,
                appName: info[kCGWindowOwnerName as String] as? String ?? "Application",
                title: info[kCGWindowName as String] as? String ?? "", bounds: bounds, ownerPID: pid)
        }
    }
    static func appRect(_ bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: CGDisplayBounds(CGMainDisplayID()).height - bounds.maxY, width: bounds.width, height: bounds.height)
    }
    static func window(at point: NSPoint) -> WindowContext? {
        windows().first { appRect($0.bounds).contains(point) }
    }

}

@MainActor
final class DotDragView: NSView {
    let color: NSColor
    /// Reports the cursor while dragging (nil when the drag ends) so the target window can be outlined.
    var onHover: ((NSPoint?) -> Void)?
    var onDrop: ((NSPoint) -> Void)?
    var onClick: (() -> Void)?
    /// Double-click opens the agent's skill; a single click waits a beat to be sure it is not the first half of one.
    var onDoubleClick: (() -> Void)?
    private var pendingClick: DispatchWorkItem?
    private var didDrag = false
    private var downPoint = NSPoint.zero
    /// Full-screen perch: the robot hangs from the top edge.
    var upsideDown = false { didSet { if upsideDown != oldValue { needsDisplay = true } } }
    /// The expression on the robot's screen.
    var mood: RobotMood = .idle { didSet { if mood != oldValue { needsDisplay = true } } }
    private var ghost: NSPanel?
    private var ghostDot: DotDragView?
    private var animation: Task<Void, Never>?
    private let birth = Date()
    private var lastPoint = NSPoint.zero
    private var stretch: CGFloat = 1
    private var angle: CGFloat = 0
    private var isGhost = false

    init(color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
        setAccessibilityLabel("Draggable agent")
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidMoveToWindow() {
        animation?.cancel()
        guard window != nil else { return }
        animation = Task { [weak self] in
            var lively = true
            while !Task.isCancelled {
                // Smooth frames only while landing or springing back from a drag; slow
                // breathing and blinking read the same at 15 fps for a fraction of the CPU.
                do { try await Task.sleep(for: .milliseconds(lively ? 24 : 66)) } catch { return }
                guard let self else { return }
                lively = self.isGhost || abs(self.stretch - 1) > 0.01 || Date().timeIntervalSince(self.birth) < 1.2
                guard self.window?.occlusionState.contains(.visible) == true else { continue }
                self.stretch += (1 - self.stretch) * 0.12
                self.needsDisplay = true
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let time = Date().timeIntervalSince(birth)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let landing = reduced || isGhost ? 1 : 1 - exp(-time * 9) * cos(time * 19) * 0.24
        let breathe = reduced || isGhost ? 1 : 1 + sin(time * 2.4) * 0.025
        let blink = !isGhost && time.truncatingRemainder(dividingBy: 4.3) > 4.12
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: bounds.midX, yBy: bounds.midY)
        transform.rotate(byRadians: angle + (upsideDown && !isGhost ? .pi : 0))
        let sizeScale: CGFloat = isGhost ? 40.0 / 48 : min(bounds.width, bounds.height) / 48
        transform.scaleX(by: sizeScale, yBy: sizeScale)
        transform.scaleX(by: stretch * landing * breathe, yBy: landing / sqrt(stretch) / breathe)
        transform.concat()
        // Shell: a soft rounded head with ear caps, tinted faintly with the agent's colour.
        let shell = NSColor(srgbRed: 0.93, green: 0.92, blue: 1.0, alpha: 1).blended(withFraction: 0.12, of: color) ?? .white
        let trim = NSColor(srgbRed: 0.72, green: 0.70, blue: 0.96, alpha: 1).blended(withFraction: 0.25, of: color) ?? color
        trim.setFill()
        for x in [-21.5, 17.5] { NSBezierPath(roundedRect: NSRect(x: x, y: -6, width: 4, height: 12), xRadius: 2, yRadius: 2).fill() }
        let head = NSBezierPath(roundedRect: NSRect(x: -18.5, y: -18, width: 37, height: 36), xRadius: 14, yRadius: 14)
        shell.setFill(); head.fill()
        trim.withAlphaComponent(0.7).setStroke(); head.lineWidth = 1; head.stroke()
        // Screen: dark LED panel, red when something went wrong.
        let angry = mood == .error
        (angry ? NSColor(srgbRed: 0.30, green: 0.05, blue: 0.03, alpha: 1) : NSColor(srgbRed: 0.09, green: 0.07, blue: 0.30, alpha: 1)).setFill()
        NSBezierPath(roundedRect: NSRect(x: -15, y: -14.5, width: 30, height: 29), xRadius: 10.5, yRadius: 10.5).fill()
        // Eyes: two 4×6 pixel glyphs that change with the agent's state.
        var face = isGhost ? RobotMood.excited : mood
        if blink && (face == .idle || face == .working) { face = .blink }
        let glyph = face.glyph
        let lit = angry ? NSColor(srgbRed: 1.0, green: 0.78, blue: 0.62, alpha: 1) : (NSColor.white.blended(withFraction: 0.22, of: color) ?? .white)
        let glow = NSShadow(); glow.shadowBlurRadius = 3.5; glow.shadowOffset = .zero
        glow.shadowColor = (angry ? NSColor.systemOrange : color).withAlphaComponent(0.95)
        glow.set()
        lit.setFill()
        let pitch: CGFloat = 2.25, cell: CGFloat = 1.9
        // While working the eyes scan side to side, like reading the window.
        let scan: CGFloat = face == .working && !reduced ? (sin(time * 3.2) > 0.3 ? pitch : sin(time * 3.2) < -0.3 ? -pitch : 0) : 0
        for (side, originX) in [(0, -10.6), (1, 1.6)] {
            for (row, line) in glyph.enumerated() {
                let cells = Array(side == 0 ? line : String(line.reversed()))
                for (column, mark) in cells.enumerated() where mark == "#" {
                    NSBezierPath(rect: NSRect(x: originX + CGFloat(column) * pitch + scan, y: 4.6 - CGFloat(row) * pitch, width: cell, height: cell)).fill()
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onClick?(); return onClick != nil }
    override func mouseDown(with event: NSEvent) {
        didDrag = false
        lastPoint = NSEvent.mouseLocation; downPoint = lastPoint
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 110, height: 110), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.level = .statusBar; panel.ignoresMouseEvents = true
        let dot = DotDragView(color: color); dot.isGhost = true
        panel.contentView = dot
        ghost = panel; ghostDot = dot
    }
    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        // A click with a slight wobble is still a click; only a real move is a drag.
        guard didDrag || hypot(p.x - downPoint.x, p.y - downPoint.y) > 6 else { return }
        didDrag = true
        let dx = p.x - lastPoint.x, dy = p.y - lastPoint.y
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            ghostDot?.stretch = min(2.1, 1 + hypot(dx, dy) / 35)
            if hypot(dx, dy) > 1 { ghostDot?.angle = atan2(dy, dx) }
        }
        ghost?.setFrameOrigin(NSPoint(x: p.x - 55, y: p.y - 55))
        ghost?.orderFrontRegardless()
        lastPoint = p
        onHover?(p)
    }
    override func mouseUp(with event: NSEvent) {
        ghost?.close(); ghost = nil; ghostDot = nil
        onHover?(nil)
        // Defer: a drop can close the panel that is still dispatching this event.
        let point = NSEvent.mouseLocation, drop = onDrop, click = onClick, dragged = didDrag
        pendingClick?.cancel(); pendingClick = nil
        if dragged { DispatchQueue.main.async { drop?(point) }; return }
        if event.clickCount >= 2, let open = onDoubleClick { DispatchQueue.main.async { open() }; return }
        guard onDoubleClick != nil else { DispatchQueue.main.async { click?() }; return }
        let work = DispatchWorkItem { click?() }
        pendingClick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }
}

/// Pixel-eye expressions. Each glyph is the left eye, 4 columns by 6 rows; the right eye mirrors it.
enum RobotMood {
    case idle, blink, working, waiting, happy, error, excited
    var glyph: [String] {
        switch self {
        case .idle: [".##.", "####", "####", "####", "####", ".##."]
        case .blink: ["....", "....", "####", "####", "....", "...."]
        case .working: ["....", "####", "####", "####", "####", "...."]
        case .waiting: ["####", "#..#", "#.##", "#.##", "#..#", "####"]
        case .happy: ["....", ".##.", "#..#", "#..#", "....", "...."]
        case .error: ["#...", "##..", "###.", ".###", "..##", "...."]
        case .excited: ["#...", ".#..", "..#.", ".#..", "#...", "...."]
        }
    }
}
