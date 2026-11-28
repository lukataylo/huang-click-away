import SwiftUI

/// A clear panel avoids the opaque system popover behind the agent shelf.
@MainActor
final class StatusBarController: NSObject, NSApplicationDelegate {
    private let app = AppController()
    private var item: NSStatusItem?
    private var shelf: CompanionPanel?
    private var clickMonitor: Any?
    private var iconTimer: Timer?
    private var iconPhase = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: 25)
        item.button?.image = MenuBarArtwork.image
        item.button?.toolTip = "Click Away"
        item.button?.target = self
        item.button?.action = #selector(toggleShelf)
        self.item = item
        let shelf = CompanionPanel(contentRect: CGRect(x: 0, y: 0, width: 178, height: 118), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        shelf.backgroundColor = .clear; shelf.isOpaque = false; shelf.hasShadow = true
        shelf.level = .popUpMenu; shelf.isReleasedWhenClosed = false
        shelf.contentView = NSHostingView(rootView: RosterView(app: app))
        self.shelf = shelf
        app.onAttachment = { [weak shelf] in shelf?.orderOut(nil) }
        app.onRosterChange = { [weak self] in self?.layoutShelf() }
        // The menu bar icon mirrors the Watch state even when the shelf is closed.
        iconTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let button = self.item?.button else { return }
                self.iconPhase.toggle()
                if self.app.watching {
                    button.image = MenuBarArtwork.watching(phase: self.iconPhase)
                    button.toolTip = "Click Away is watching your screen · click to stop"
                } else if self.app.learning {
                    if button.image !== MenuBarArtwork.learning { button.image = MenuBarArtwork.learning }
                    button.toolTip = "Click Away is writing a skill from what it saw"
                } else if button.image !== MenuBarArtwork.image {
                    button.image = MenuBarArtwork.image
                    button.toolTip = "Click Away"
                }
            }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // While watching, the shelf stays up so Stop is always one click away.
            Task { @MainActor in if let self, !self.app.watching, !self.app.learning { self.shelf?.orderOut(nil) } }
        }
        // Open once at launch so it is obvious where the agents live.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.toggleShelf() }
    }

    func applicationWillTerminate(_ notification: Notification) { app.stopAll() }

    @objc private func toggleShelf() {
        guard let shelf else { return }
        // While watching, the menu bar icon is the stop button.
        if app.watching && shelf.isVisible { app.toggleWatching(); return }
        if app.watching { layoutShelf(); shelf.orderFrontRegardless(); return }
        if shelf.isVisible { shelf.orderOut(nil); return }
        layoutShelf()
        shelf.orderFrontRegardless()
    }

    private func layoutShelf() {
        guard let shelf, let button = item?.button, let window = button.window else { return }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let width = min(screen.width, CGFloat(app.agents.count + 1) * 62 + 60)
        // Taller while an offer to take over is showing.
        let height: CGFloat = app.offer == nil ? 118 : 170
        shelf.setContentSize(NSSize(width: width, height: height))
        shelf.setFrameOrigin(NSPoint(x: max(screen.minX, min(rect.midX - width / 2, screen.maxX - width)), y: rect.minY - height))
    }
}
