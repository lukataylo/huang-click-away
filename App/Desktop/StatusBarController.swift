import SwiftUI

/// A clear panel avoids the opaque system popover behind the agent shelf.
@MainActor
final class StatusBarController: NSObject, NSApplicationDelegate {
    private let app = AppController()
    private var item: NSStatusItem?
    private var shelf: CompanionPanel?
    private var clickMonitor: Any?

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
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak shelf] _ in
            Task { @MainActor in shelf?.orderOut(nil) }
        }
        // Open once at launch so it is obvious where the agents live.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.toggleShelf() }
    }

    func applicationWillTerminate(_ notification: Notification) { app.stopAll() }

    @objc private func toggleShelf() {
        guard let shelf, let button = item?.button, let window = button.window else { return }
        if shelf.isVisible { shelf.orderOut(nil); return }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let width = min(screen.width, CGFloat(app.agents.count) * 62 + 44)
        shelf.setContentSize(NSSize(width: width, height: 118))
        shelf.setFrameOrigin(NSPoint(x: max(screen.minX, min(rect.midX - width / 2, screen.maxX - width)), y: rect.minY - 118))
        shelf.orderFrontRegardless()
    }
}
