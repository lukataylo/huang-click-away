import SwiftUI

@main
enum ClickAwayApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = StatusBarController()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        // A menu bar app has no visible menus, but the skill editor still needs the standard editing shortcuts.
        let menu = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit; menu.addItem(editItem)
        application.mainMenu = menu
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onResignKey: (() -> Void)?
    override func resignKey() { super.resignKey(); onResignKey?() }
}

/// One agent attached to one window: its robot, task field, run card and window outline.
@MainActor
final class AttachedSession {
    let state: BubbleState
    let pill: CompanionPanel
    let dotPanel: CompanionPanel
    let cardPanel: CompanionPanel
    let glowPanel: CompanionPanel
    var task: Task<Void, Never>?
    var remoteID: String?
    var missingFrames = 0
    /// Where the robot sits along the window's top edge (0 left … 1 right).
    var anchor: CGFloat = 0.5
    init(state: BubbleState, pill: CompanionPanel, dotPanel: CompanionPanel, cardPanel: CompanionPanel, glowPanel: CompanionPanel) {
        self.state = state; self.pill = pill; self.dotPanel = dotPanel; self.cardPanel = cardPanel; self.glowPanel = glowPanel
    }
    var panels: [CompanionPanel] { [pill, dotPanel, cardPanel, glowPanel] }
}

@MainActor
final class AppController: ObservableObject {
    @Published var agents = AgentStore.load()
    @Published var notice = ""
    @Published var runnerOnline = false
    @Published var runnerMode = ""
    @Published var caseNotes = 0
    /// Watching the user work, to learn a new skill from it.
    @Published var watching = false
    var watchStarted = Date()
    /// Turning what was watched into a skill.
    @Published var learning = false
    var onRosterChange: (() -> Void)?
    /// Set when the same routine has been seen twice: the offer shown on the shelf, e.g. "Mail → Tally".
    @Published var offer: String?
    private var declinedOffer = false
    var onAttachment: (() -> Void)?
    /// Keyed by target window, so the same agent can work in several windows at once.
    private var sessions: [CGWindowID: AttachedSession] = [:]
    private var followTask: Task<Void, Never>?
    private var healthTask: Task<Void, Never>?
    private var dropOutline: CompanionPanel?

    var runnerLabel: String {
        !runnerOnline ? "Agent runner offline · start ./run.sh"
            : runnerMode == "mock" ? "Demo mode · add HAI_API_KEY for live agents"
            : caseNotes == 0 ? "H agents connected · drag one onto a window" : "H agents connected · case file: \(caseNotes) note\(caseNotes == 1 ? "" : "s")"
    }

    init() {
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                self?.updateAttachments()
            }
        }
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                let health = await SidecarClient.health()
                if let self {
                    let online = health != nil, mode = health?["mode"] as? String ?? "", notes = health?["case"] as? Int ?? 0
                    if self.runnerOnline != online || self.runnerMode != mode || self.caseNotes != notes {
                        self.runnerOnline = online; self.runnerMode = mode; self.caseNotes = notes
                    }
                    self.noteWatchProgress(health?["watch"] as? [String: Any])
                }
                // Poll faster while watching so the offer to take over appears as soon as a routine repeats.
                do { try await Task.sleep(for: .milliseconds(self?.watching == true ? 700 : 3000)) } catch { return }
            }
        }
        if let id = ProcessInfo.processInfo.environment["CLICKAWAY_OPEN_SKILL"] {
            Task { try? await Task.sleep(for: .seconds(1)); AgentStore.editSkill(id) }
        }
        // CLICKAWAY_SELFTEST="access:Unlock jane@acme.com" attaches to the front window and starts, for hands-free checks.
        if let spec = ProcessInfo.processInfo.environment["CLICKAWAY_SELFTEST"], let split = spec.firstIndex(of: ":"),
           let agent = agents.first(where: { $0.id == spec[..<split] }) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, let window = self.frontWindow() else { return }
                self.attach(agent, to: window)
                self.sessions[window.windowID]?.state.prompt = String(spec[spec.index(after: split)...])
                try? await Task.sleep(for: .seconds(2))
                self.submit(window.windowID)
            }
        }
    }

    // MARK: Attaching

    func attachToFrontmost(_ agent: AgentDefinition) {
        guard let window = frontWindow() else { notice = "Open a window, then drag an agent onto it."; return }
        attach(agent, to: window)
    }

    /// The front application's top window, rather than whatever transient window happens to be first.
    private func frontWindow() -> WindowContext? {
        let windows = WindowFinder.windows()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return windows.first { $0.ownerPID == front } ?? windows.first
    }

    func attach(_ agent: AgentDefinition, at point: NSPoint) {
        guard let window = WindowFinder.window(at: point) else { notice = "Drop the agent onto an application window."; return }
        attach(agent, to: window)
    }

    /// Outlines the window under the cursor while an agent is being dragged.
    func highlight(_ point: NSPoint?, agent: AgentDefinition) {
        guard let point, let window = WindowFinder.window(at: point) else { dropOutline?.orderOut(nil); return }
        let panel = dropOutline ?? makePanel(NSSize(width: 100, height: 100), shadow: false, clickThrough: true)
        dropOutline = panel
        panel.level = .popUpMenu
        panel.contentView = NSHostingView(rootView: WindowGlow(color: agent.color))
        panel.setFrame(WindowFinder.appRect(window.bounds).insetBy(dx: -8, dy: -8), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel(_ size: NSSize, shadow: Bool, clickThrough: Bool = false) -> CompanionPanel {
        let panel = CompanionPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = shadow
        panel.level = .normal; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = clickThrough
        return panel
    }

    private func attach(_ agent: AgentDefinition, to window: WindowContext) {
        notice = ""
        dropOutline?.orderOut(nil)
        // One agent per window keeps it clear who is acting there.
        close(window.windowID)
        let key = window.windowID
        let state = BubbleState(agent: agent, window: window)
        let pill = makePanel(NSSize(width: TaskBubble.width, height: 32), shadow: false)
        let dotPanel = makePanel(NSSize(width: 54, height: 46), shadow: false)
        dotPanel.becomesKeyOnlyIfNeeded = true
        let cardPanel = makePanel(NSSize(width: RunCard.width, height: RunCard.height), shadow: true)
        let glowPanel = makePanel(NSSize(width: 100, height: 100), shadow: false, clickThrough: true)
        dotPanel.contentView = NSHostingView(rootView: PerchedDot(state: state,
            onDrop: { [weak self] in self?.dropPerched(key, at: $0) },
            toggle: { [weak self, weak state] in
                guard let self, let state else { return }
                // While a run is on screen the robot toggles its card; otherwise its task field.
                if state.busy || state.answer != nil || state.error != nil { state.cardVisible.toggle() }
                else { state.expanded.toggle() }
                self.updateAttachments()
                if state.expanded, let pill = self.sessions[key]?.pill { self.focusTaskField(pill) }
            }, dismiss: { [weak self] in self?.close(key) }))
        pill.contentView = NSHostingView(rootView: TaskBubble(state: state, submit: { [weak self] in self?.submit(key) }))
        pill.onResignKey = { [weak state] in state?.expanded = false }
        cardPanel.contentView = NSHostingView(rootView: RunCard(state: state,
            decide: { [weak self] in self?.decide($0, key) },
            answerQuestion: { [weak self] in self?.answerQuestion(key) },
            steer: { [weak self] in self?.steer(key) },
            togglePause: { [weak self] in self?.togglePause(key) },
            stop: { [weak self] in self?.stop(key) },
            close: { [weak self, weak state] in
                guard let state else { return }
                state.cardVisible = false
                if !state.busy { state.answer = nil; state.error = nil; state.steps = []; state.status = "" }
                self?.updateAttachments()
            }))
        glowPanel.contentView = NSHostingView(rootView: WindowGlow(color: agent.color))
        let session = AttachedSession(state: state, pill: pill, dotPanel: dotPanel, cardPanel: cardPanel, glowPanel: glowPanel)
        sessions[key] = session
        state.expanded = true
        position(session, window: window)
        dotPanel.order(.above, relativeTo: Int(window.windowID))
        focusTaskField(pill)
        onAttachment?()
    }

    /// Shows the task field and puts the cursor in it, so you can type the moment the robot lands.
    private func focusTaskField(_ pill: CompanionPanel) {
        pill.makeKeyAndOrderFront(nil)
        func field(in view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let text = view as? NSTextField, text.isEditable { return text }
            for child in view.subviews { if let found = field(in: child) { return found } }
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            pill.makeKey()
            if let target = field(in: pill.contentView) { pill.makeFirstResponder(target) }
        }
    }

    /// Dragging a perched robot slides it along its window's top edge, or moves it to another window.
    private func dropPerched(_ key: CGWindowID, at point: NSPoint) {
        guard let session = sessions[key], let target = session.state.window else { return }
        let rect = WindowFinder.appRect(target.bounds)
        let edgeBand = CGRect(x: rect.minX - 40, y: rect.maxY - 80, width: rect.width + 80, height: 150)
        if edgeBand.contains(point) || rect.contains(point) {
            session.anchor = min(1, max(0, (point.x - rect.minX) / max(1, rect.width)))
            position(session, window: target)
        } else if let other = WindowFinder.window(at: point), other.windowID != target.windowID, !session.state.busy {
            let agent = session.state.agent
            close(key); attach(agent, to: other)
        }
    }

    // MARK: Layout

    private func position(_ session: AttachedSession, window: WindowContext) {
        let rect = WindowFinder.appRect(window.bounds)
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? rect
        let layout = AttachmentLayout(window: rect, screen: visible, expandedHeight: 32, anchor: session.anchor, fullScreen: screen?.frame, seat: 3, tabWidth: TaskBubble.width)
        if session.state.peeking != layout.peeking { session.state.peeking = layout.peeking }
        if session.pill.frame != layout.tab { session.pill.setFrame(layout.tab, display: true) }
        if session.dotPanel.frame != layout.dot { session.dotPanel.setFrame(layout.dot, display: true) }
        // The card sits beside the window so it never covers what the agent is looking at.
        let size = NSSize(width: RunCard.width, height: RunCard.height)
        let x: CGFloat
        if rect.maxX + 10 + size.width <= visible.maxX { x = rect.maxX + 10 }
        else if rect.minX - 10 - size.width >= visible.minX { x = rect.minX - 10 - size.width }
        else { x = rect.maxX - size.width - 14 }
        let y = max(visible.minY, min(rect.maxY - size.height - 8, visible.maxY - size.height))
        let card = CGRect(origin: CGPoint(x: x, y: y), size: size)
        if session.cardPanel.frame != card { session.cardPanel.setFrame(card, display: true) }
        let glow = rect.insetBy(dx: -8, dy: -8)
        if session.glowPanel.frame != glow { session.glowPanel.setFrame(glow, display: true) }
    }

    private func updateAttachments() {
        guard !sessions.isEmpty else { return }
        let windows = WindowFinder.windows()
        for session in sessions.values {
            guard let old = session.state.window else { continue }
            guard let current = windows.first(where: { $0.windowID == old.windowID && $0.ownerPID == old.ownerPID }) else {
                session.missingFrames += 1
                if session.missingFrames > 15 { session.panels.forEach { $0.orderOut(nil) } }
                continue
            }
            session.missingFrames = 0
            // Assign only on change: every write republishes the hosting views.
            if current != old { session.state.window = current }
            position(session, window: current)
            // If another window covers the spot under the robot's feet, hide rather than float over it.
            let feet = NSPoint(x: session.dotPanel.frame.midX, y: WindowFinder.appRect(current.bounds).maxY - 2)
            if windows.prefix(while: { $0.windowID != current.windowID }).contains(where: { WindowFinder.appRect($0.bounds).contains(feet) }) {
                session.pill.orderOut(nil); session.dotPanel.orderOut(nil); session.glowPanel.orderOut(nil)
                // A request for approval must stay reachable even when the window is covered.
                if session.state.pending == nil { session.cardPanel.orderOut(nil) } else { session.cardPanel.orderFrontRegardless() }
                continue
            }
            // Normal-level panels follow the target's own window order.
            if session.state.busy && !session.state.paused {
                session.glowPanel.order(.above, relativeTo: Int(current.windowID))
            } else if session.glowPanel.isVisible { session.glowPanel.orderOut(nil) }
            session.dotPanel.order(.above, relativeTo: Int(current.windowID))
            if session.state.expanded { session.pill.order(.above, relativeTo: session.dotPanel.windowNumber) }
            else if session.pill.isVisible { session.pill.orderOut(nil) }
            if session.state.cardVisible { session.cardPanel.order(.above, relativeTo: session.dotPanel.windowNumber) }
            else if session.cardPanel.isVisible { session.cardPanel.orderOut(nil) }
        }
    }

    // MARK: Running an agent

    private func submit(_ key: CGWindowID) {
        guard let session = sessions[key], let window = session.state.window else { return }
        let state = session.state
        let task = state.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, !state.busy else { return }
        state.expanded = false; state.busy = true; state.paused = false; state.cardVisible = true
        state.steps = []; state.answer = nil; state.error = nil; state.pending = nil; state.status = "Starting"
        session.remoteID = nil
        let agent = state.agent
        // Desktop agents act on what is in front, so hand the window the focus before they look.
        if agent.backend == .desktop { WindowFocus.raise(window) }
        updateAttachments()
        session.task = Task { [weak self, weak session] in
            do {
                let url = await BrowserURL.fetch(pid: window.ownerPID)
                try Task.checkCancellation()
                let id = try await SidecarClient.start(agent: agent, task: task, window: window, url: url)
                session?.remoteID = id
                var index = 0
                while !Task.isCancelled {
                    let batch = try await SidecarClient.events(id, from: index)
                    index = batch.next
                    for line in batch.events { self?.apply(line, to: state) }
                    if batch.done { break }
                }
            } catch is CancellationError {
            } catch {
                state.error = error.localizedDescription
                state.status = "Failed"
            }
            state.busy = false; state.paused = false; state.pending = nil
            if state.answer != nil || state.error != nil { state.cardVisible = true; NSSound(named: "Glass")?.play() }
            self?.updateAttachments()
        }
    }

    private func apply(_ line: AgentEventLine, to state: BubbleState) {
        switch line.kind {
        case "status":
            state.status = line.text
            state.paused = line.text.lowercased() == "paused"
        case "step": state.steps.append(StepLine(id: state.steps.count, text: line.text))
        case "approval", "question":
            state.pending = PendingRequest(callID: line.callID, text: line.text, isQuestion: line.kind == "question")
            state.reply = ""; state.cardVisible = true
            state.status = line.kind == "question" ? "Waiting for your answer" : "Waiting for approval"
            NSSound(named: "Ping")?.play()
        case "resolved":
            if state.pending?.callID == line.callID { state.pending = nil; state.status = "Working" }
        case "link": state.viewURL = URL(string: line.text)
        case "answer": state.answer = line.text
        case "error": state.error = line.text; state.status = "Failed"
        default: break
        }
    }

    /// Returns keyboard focus to the target window after the user answers on the card.
    private func handBack(_ session: AttachedSession) {
        if session.state.agent.backend == .desktop, let window = session.state.window { WindowFocus.raise(window) }
    }

    private func decide(_ approved: Bool, _ key: CGWindowID) {
        guard let session = sessions[key], let pending = session.state.pending, let id = session.remoteID else { return }
        session.state.pending = nil; session.state.status = "Working"
        session.state.steps.append(StepLine(id: session.state.steps.count, text: approved ? "You approved: \(pending.text)" : "You denied: \(pending.text)"))
        handBack(session)
        Task { await SidecarClient.send(id, "reply", ["call_id": pending.callID, "text": approved ? "approved" : "denied: the user said no. Do not do this; stop and report."]) }
    }

    private func answerQuestion(_ key: CGWindowID) {
        guard let session = sessions[key], let pending = session.state.pending, let id = session.remoteID else { return }
        let text = session.state.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        session.state.pending = nil; session.state.reply = ""; session.state.status = "Working"
        session.state.steps.append(StepLine(id: session.state.steps.count, text: "You: \(text)"))
        handBack(session)
        Task { await SidecarClient.send(id, "reply", ["call_id": pending.callID, "text": text]) }
    }

    private func steer(_ key: CGWindowID) {
        guard let session = sessions[key], let id = session.remoteID else { return }
        let text = session.state.steer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        session.state.steer = ""
        handBack(session)
        Task { await SidecarClient.send(id, "message", ["text": text]) }
    }

    private func togglePause(_ key: CGWindowID) {
        guard let session = sessions[key], let id = session.remoteID else { return }
        let pausing = !session.state.paused
        session.state.paused = pausing; session.state.status = pausing ? "Paused" : "Working"
        if !pausing { handBack(session) }
        Task { await SidecarClient.send(id, pausing ? "pause" : "resume") }
    }

    private func stop(_ key: CGWindowID) {
        guard let session = sessions[key] else { return }
        let state = session.state
        if let id = session.remoteID { Task { await SidecarClient.send(id, "cancel") } }
        session.task?.cancel()
        state.busy = false; state.paused = false; state.pending = nil
        state.status = "Stopped"
        if state.answer == nil && state.error == nil { state.answer = "Stopped. Nothing else was done." }
        updateAttachments()
    }

    private func close(_ key: CGWindowID) {
        guard let session = sessions[key] else { return }
        if session.state.busy, let id = session.remoteID { Task { await SidecarClient.send(id, "cancel") } }
        session.task?.cancel()
        session.panels.forEach { $0.close() }
        sessions[key] = nil
    }

    // MARK: Learning by watching

    func toggleWatching() {
        guard !learning else { return }
        if !watching {
            Task {
                do {
                    try await SidecarClient.startWatching()
                    watchStarted = Date(); offer = nil; declinedOffer = false
                    watching = true
                    notice = "Watching · just work as usual, I'll speak up when I see a routine"
                    onRosterChange?()
                } catch { notice = error.localizedDescription }
            }
            return
        }
        finishWatching(takeOver: false)
    }

    /// Live feedback while watching, and the offer once a routine has been done twice.
    private func noteWatchProgress(_ watch: [String: Any]?) {
        guard watching, let watch else { return }
        let actions = watch["actions"] as? Int ?? 0, pattern = watch["pattern"] as? String ?? "", repeats = watch["repeats"] as? Int ?? 0
        if watch["suggest"] as? Bool == true, offer == nil, !declinedOffer {
            offer = pattern
            NSSound(named: "Ping")?.play()
            onRosterChange?()
        }
        let line = actions == 0 ? "Watching · just work as usual, I'll speak up when I see a routine"
            : pattern.isEmpty ? "Watching · \(actions) action\(actions == 1 ? "" : "s") seen"
            : "Watching · \(pattern)" + (repeats >= 2 ? " · seen twice" : " · seen once")
        if notice != line { notice = line }
    }

    func declineOffer() { offer = nil; declinedOffer = true; onRosterChange?() }

    /// Stops watching and turns what was seen into a new agent. With `takeOver`, the agent starts on the rest straight away.
    func finishWatching(takeOver: Bool) {
        guard watching else { return }
        watching = false; learning = true; offer = nil
        notice = "Writing a skill from what I saw…"
        onRosterChange?()
        Task {
            do {
                let result = try await SidecarClient.stopWatching()
                let name = result["name"] as? String ?? "Workflow"
                let id = AgentStore.addLearned(name: name, summary: result["summary"] as? String ?? "Repeats the task you showed",
                                               placeholder: "e.g. " + (result["example"] as? String ?? "Carry on with the next one"),
                                               skill: result["skill"] as? String ?? "")
                agents = AgentStore.load()
                onRosterChange?()
                NSSound(named: "Glass")?.play()
                let app = result["source_app"] as? String ?? "", head = result["source_head"] as? String ?? ""
                if takeOver, let agent = agents.first(where: { $0.id == id }),
                   let window = WindowFinder.windows().first(where: { $0.appName == app && $0.title.hasPrefix(head) }) ?? frontWindow() {
                    notice = "\(name) is taking over · double-click it to see its skill"
                    attach(agent, to: window)
                    sessions[window.windowID]?.state.prompt = "Take over from me: carry on with all the remaining items, the same way I did. I already did the first ones, so check the destination first and never enter something that is already there."
                    submit(window.windowID)
                } else {
                    notice = "New agent: \(name) · its skill is open to review"
                    AgentStore.editSkill(id)
                }
            } catch { notice = error.localizedDescription }
            learning = false
            onRosterChange?()
        }
    }

    func removeLearned(_ agent: AgentDefinition) {
        for (key, session) in sessions where session.state.agent.id == agent.id { close(key) }
        AgentStore.removeLearned(agent.id)
        agents = AgentStore.load()
        onRosterChange?()
    }

    /// Clears what the agents remember about the current customer.
    func newCase() {
        caseNotes = 0
        Task { await SidecarClient.clearCase() }
    }

    func stopAll() {
        for key in Array(sessions.keys) where sessions[key]?.state.busy == true { stop(key) }
    }
}
