import SwiftUI

struct DraggableDot: NSViewRepresentable {
    let agent: AgentDefinition
    let onDrop: (NSPoint) -> Void
    var onClick: (() -> Void)? = nil
    var onHover: ((NSPoint?) -> Void)? = nil
    var upsideDown = false
    var mood: RobotMood = .idle
    func makeNSView(context: Context) -> DotDragView {
        let view = DotDragView(color: agent.color)
        view.onDrop = onDrop; view.onClick = onClick; view.onHover = onHover; view.upsideDown = upsideDown; view.mood = mood
        view.onDoubleClick = { AgentStore.editSkill(agent.id) }
        view.setAccessibilityLabel(agent.name)
        return view
    }
    func updateNSView(_ view: DotDragView, context: Context) {
        view.onDrop = onDrop; view.onClick = onClick; view.onHover = onHover; view.upsideDown = upsideDown; view.mood = mood
    }
}

struct RosterView: View {
    @ObservedObject var app: AppController
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 14) {
                ForEach(app.agents) { agent in
                    VStack(spacing: 3) {
                        DraggableDot(agent: agent, onDrop: { app.attach(agent, at: $0) }, onClick: { app.attachToFrontmost(agent) }, onHover: { app.highlight($0, agent: agent) })
                            .frame(width: 40, height: 40)
                        Text(agent.name).font(.system(size: 9, weight: .medium, design: .rounded)).lineLimit(1).fixedSize()
                    }
                    .frame(width: 48)
                    .help("\(agent.name) · \(agent.summary) · double-click to edit its skill")
                    .accessibilityLabel(agent.name)
                    .contextMenu {
                        Text("\(agent.name) is \(agent.id).md")
                        Button("Edit skill…", systemImage: "doc.text") { AgentStore.editSkill(agent.id) }
                        Button("Show all skill files", systemImage: "folder") { AgentStore.revealSkills() }
                        if agent.learned { Button("Remove \(agent.name)", systemImage: "trash") { app.removeLearned(agent) } }
                        else { Button("Reset skill to original", systemImage: "arrow.uturn.backward") { AgentStore.resetSkill(agent.id) } }
                    }
                }
                Divider().frame(height: 44)
                // Watch: record a task once and get a new agent that can take it over.
                VStack(spacing: 3) {
                    Button(action: app.toggleWatching) { WatchEye(watching: app.watching, learning: app.learning, since: app.watchStarted) }
                        .buttonStyle(.plain)
                    WatchLabel(watching: app.watching, learning: app.learning, since: app.watchStarted)
                }
                .frame(width: 52)
                .help("Watch me do a task once, then create an agent that can take it over")
            }
            if let offer = app.offer {
                // The same routine has been done twice: offer to take it from here.
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("You've done this twice: \(offer)").font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                        Text("I can turn it into an agent and finish the rest.").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }.layoutPriority(-1)
                    Spacer(minLength: 6)
                    Button("Not now") { app.declineOffer() }
                    Button("Take over") { app.finishWatching(takeOver: true) }.buttonStyle(.borderedProminent).tint(.orange)
                }
                .controlSize(.small).padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 5) {
                Circle().fill(app.runnerOnline ? (app.runnerMode == "mock" ? Color.orange : Color.green) : Color.red).frame(width: 5, height: 5)
                Text(app.notice.isEmpty ? app.runnerLabel : app.notice).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.primary.opacity(0.07)))
        .padding(6)
        .contextMenu {
            Button("Start a new case (clear case file)", systemImage: "tray") { app.newCase() }
            Button("Stop all agents", systemImage: "stop.circle") { app.stopAll() }
            Divider()
            Button("Quit Click Away", systemImage: "power") { NSApp.terminate(nil) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent shelf")
    }
}

struct StepLine: Identifiable, Equatable {
    let id: Int
    let text: String
}

struct PendingRequest: Equatable {
    let callID: String
    let text: String
    let isQuestion: Bool
}

@MainActor
final class BubbleState: ObservableObject {
    @Published var prompt = ""
    @Published var expanded = false
    @Published var busy = false
    @Published var paused = false
    @Published var status = ""
    @Published var steps: [StepLine] = []
    @Published var pending: PendingRequest?
    @Published var answer: String?
    @Published var error: String?
    @Published var steer = ""
    @Published var reply = ""
    @Published var cardVisible = false
    /// The same run on the H platform.
    @Published var viewURL: URL?
    @Published var peeking = false
    @Published var window: WindowContext?
    let agent: AgentDefinition
    init(agent: AgentDefinition, window: WindowContext?) { self.agent = agent; self.window = window }
}

struct PerchedDot: View {
    @ObservedObject var state: BubbleState
    let onDrop: (NSPoint) -> Void
    let toggle: () -> Void
    let dismiss: () -> Void
    private var mood: RobotMood {
        if state.error != nil { return .error }
        if state.pending != nil { return .waiting }
        if state.busy { return state.paused ? .blink : .working }
        return state.answer != nil ? .happy : .idle
    }
    var body: some View {
        DraggableDot(agent: state.agent, onDrop: onDrop, onClick: toggle, upsideDown: state.peeking, mood: mood)
            .frame(width: 40, height: 40)
            .padding(.horizontal, 7).padding(.top, 4).padding(.bottom, 2)
            .overlay(alignment: .bottomTrailing) {
                if state.pending != nil {
                    Image(systemName: "exclamationmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 14, height: 14).background(Color.orange, in: Circle()).padding(2)
                } else if state.busy { ProgressView().controlSize(.mini).padding(2) }
                else if state.answer != nil {
                    Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 13, height: 13).background(Color.green, in: Circle()).padding(2)
                }
            }
            .contextMenu {
                Text("\(state.agent.name) · \(state.status.isEmpty ? state.agent.summary : state.status)")
                Button(state.expanded ? "Hide task" : "Give a task", action: toggle)
                Button("Edit skill (\(state.agent.id).md)…") { AgentStore.editSkill(state.agent.id) }
                Divider()
                Button("Dismiss \(state.agent.name)", systemImage: "xmark.circle", action: dismiss)
            }
            .help("\(state.agent.name) · \(state.agent.summary) · click to give a task, double-click to edit its skill")
    }
}

/// The task field that opens beside the robot.
struct TaskBubble: View {
    static let width: CGFloat = 380
    @ObservedObject var state: BubbleState
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: state.agent.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: state.agent.color))
            TextField(state.agent.placeholder, text: $state.prompt)
                .textFieldStyle(.plain).font(.system(size: 12))
                .onSubmit { if !state.busy { submit() } }
                // Borderless non-activating panels can drop the field editor's Return action.
                .onKeyPress(.return) { if !state.busy { submit() }; return .handled }
            Button { AgentStore.editSkill(state.agent.id) } label: { Image(systemName: "doc.text").font(.system(size: 11)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("This agent is \(state.agent.id).md · click to edit its skill")
            if state.busy { ProgressView().controlSize(.mini) }
            else {
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(Color(nsColor: state.agent.color)).help("Start")
            }
        }
        .padding(.horizontal, 12).frame(width: Self.width, height: 32)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(nsColor: state.agent.color).opacity(0.45)))
        .onExitCommand { state.expanded = false }
    }
}

/// Live view of one agent run: steps as they happen, approvals, questions, steering and the result.
struct RunCard: View {
    static let width: CGFloat = 320
    static let height: CGFloat = 268
    @ObservedObject var state: BubbleState
    let decide: (Bool) -> Void
    let answerQuestion: () -> Void
    let steer: () -> Void
    let togglePause: () -> Void
    let stop: () -> Void
    let close: () -> Void

    private var tint: Color { Color(nsColor: state.agent.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: state.agent.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.agent.name).font(.system(size: 12, weight: .semibold, design: .rounded))
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let url = state.viewURL {
                    Button { NSWorkspace.shared.open(url) } label: {
                        Text("H ↗").font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }.buttonStyle(.plain).help("Replay this run, screenshot by screenshot, on the H platform")
                }
                if state.busy && state.pending == nil { ProgressView().controlSize(.small) }
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(state.busy ? "Hide (the agent keeps working)" : "Close")
            }
            Divider()
            if let answer = state.answer {
                ScrollView {
                    Text(Self.formatted(answer)).font(.system(size: 12)).lineSpacing(3)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let error = state.error {
                ScrollView {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                stepList
            }
            Spacer(minLength: 0)
            if let pending = state.pending { request(pending) }
            else if state.busy { controls }
        }
        .padding(12)
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(state.pending != nil ? 0.9 : 0.35), lineWidth: state.pending != nil ? 1.5 : 1))
    }

    private var subtitle: String {
        let place = state.agent.backend == .cloud ? "H cloud browser" : "H computer use on " + (state.window?.appName ?? "this window")
        let steps = state.steps.isEmpty ? "" : " · step \(state.steps.count)"
        return "\(state.status.isEmpty ? "Ready" : state.status)\(steps) · \(place)"
    }

    private var stepList: some View {
        let recent = Array(state.steps.suffix(state.pending == nil ? 7 : 4))
        return VStack(alignment: .leading, spacing: 5) {
            if recent.isEmpty {
                Text(state.busy ? "Getting ready…" : "No steps yet.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            ForEach(recent) { step in
                let current = step.id == state.steps.last?.id && state.busy
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: current ? "arrowtriangle.right.fill" : "checkmark")
                        .font(.system(size: 8, weight: .bold)).foregroundStyle(current ? tint : Color.secondary).frame(width: 10)
                    Text(step.text).font(.system(size: 11.5, weight: current ? .medium : .regular))
                        .foregroundStyle(current ? Color.primary : Color.secondary).lineLimit(2)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func request(_ pending: PendingRequest) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(pending.isQuestion ? "\(state.agent.name) asks" : "\(state.agent.name) needs your OK")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
            ScrollView {
                Text(pending.text).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 64)
            if pending.isQuestion {
                HStack(spacing: 6) {
                    TextField("Your answer…", text: $state.reply).textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                        .onSubmit(answerQuestion)
                    Button("Send", action: answerQuestion).buttonStyle(.borderedProminent).tint(tint)
                }.controlSize(.small)
            } else {
                HStack {
                    Button("Stop", action: stop)
                    Spacer()
                    Button("Deny") { decide(false) }
                    Button("Approve") { decide(true) }.buttonStyle(.borderedProminent).tint(tint).keyboardShortcut(.defaultAction)
                }.controlSize(.small)
            }
        }
        .padding(9)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var controls: some View {
        HStack(spacing: 6) {
            TextField("Redirect the agent…", text: $state.steer).textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                .onSubmit(steer)
            Button(action: togglePause) { Image(systemName: state.paused ? "play.fill" : "pause.fill") }.help(state.paused ? "Resume" : "Pause")
            Button(action: stop) { Image(systemName: "stop.fill") }.tint(.red).help("Stop")
        }.controlSize(.small)
    }

    static func formatted(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// A click-through outline around the window an agent is working in or about to be dropped on.
struct WindowGlow: View {
    let color: NSColor
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color(nsColor: color), lineWidth: 3)
            .shadow(color: Color(nsColor: color).opacity(0.9), radius: 7)
            .padding(8)
    }
}

/// The Watch control. Idle: a calm eye. Watching: a red eye that looks around inside expanding sonar rings.
struct WatchEye: View {
    let watching: Bool
    let learning: Bool
    let since: Date
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !watching && !learning)) { context in
            let t = context.date.timeIntervalSince(since)
            ZStack {
                if watching {
                    ForEach(0..<3, id: \.self) { ring in
                        let phase = (t * 0.7 + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(Color.red.opacity(0.55 * (1 - phase)), lineWidth: 1.5)
                            .frame(width: 22 + 22 * phase, height: 22 + 22 * phase)
                    }
                }
                Circle().fill(watching ? Color.red : learning ? Color.orange : Color.primary.opacity(0.08)).frame(width: 30, height: 30)
                if learning {
                    Image(systemName: "sparkles").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(t * 90))
                } else {
                    // An eye whose pupil sweeps side to side while it watches.
                    ZStack {
                        Ellipse().fill(watching ? Color.white : Color.red.opacity(0.9)).frame(width: 18, height: 11)
                        Circle().fill(watching ? Color.red : Color.white).frame(width: 7, height: 7)
                            .offset(x: watching ? sin(t * 2.6) * 4 : 0)
                        Circle().fill(watching ? Color.black.opacity(0.75) : Color.red).frame(width: 3, height: 3)
                            .offset(x: watching ? sin(t * 2.6) * 4 : 0)
                    }
                    .scaleEffect(y: watching && t.truncatingRemainder(dividingBy: 3.4) > 3.25 ? 0.15 : 1)
                }
            }
            .frame(width: 44, height: 40)
        }
    }
}

struct WatchLabel: View {
    let watching: Bool
    let learning: Bool
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text(learning ? "Learning…" : watching ? String(format: "Stop %d:%02d", seconds / 60, seconds % 60) : "Watch")
                .font(.system(size: 9, weight: watching ? .bold : .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(watching ? Color.red : Color.primary)
        }
    }
}
