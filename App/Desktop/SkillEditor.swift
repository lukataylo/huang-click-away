import SwiftUI

/// One open skill file. Every keystroke is written to disk, so the next run uses exactly what is on screen.
@MainActor
final class SkillDocument: ObservableObject {
    let agent: AgentDefinition
    @Published var text: String { didSet { if text != oldValue { save() } } }
    @Published var status = "Saved"

    init(agent: AgentDefinition) {
        self.agent = agent
        text = AgentStore.skill(agent.id)
    }

    private func save() {
        do {
            try text.write(to: AgentStore.skillURL(agent.id), atomically: true, encoding: .utf8)
            status = "Saved · applies to the next run"
        } catch { status = "Could not save: \(error.localizedDescription)" }
    }

    func reset() {
        AgentStore.resetSkill(agent.id)
        text = AgentStore.skill(agent.id)
        status = "Restored the original skill"
    }
}

struct SkillEditorView: View {
    @ObservedObject var document: SkillDocument
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: document.agent.symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Color(nsColor: document.agent.color), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(document.agent.name).font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(document.agent.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(document.agent.backend == .cloud ? "Cloud browser" : document.agent.scope == "desktop" ? "Works across apps" : "Works in one window")
                    .font(.system(size: 10, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color(nsColor: document.agent.color).opacity(0.15), in: Capsule())
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            TextEditor(text: $document.text)
                .font(.system(size: 12.5, design: .monospaced))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text("\(document.agent.id).md").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                Text(document.status).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if !document.agent.learned { Button("Reset to original", action: document.reset) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AgentStore.skillURL(document.agent.id)]) }
            }
            .controlSize(.small).padding(.horizontal, 16).padding(.vertical, 9)
        }
        .frame(minWidth: 520, minHeight: 420)
    }
}

/// Opens one editor window per agent; double-clicking the same robot brings its window back.
@MainActor
enum SkillEditor {
    private static var windows: [String: NSWindow] = [:]

    static func open(_ agent: AgentDefinition) {
        if let window = windows[agent.id], window.isVisible {
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "\(agent.name) — skill"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SkillEditorView(document: SkillDocument(agent: agent)))
        window.center()
        // Cascade so several open skills do not hide each other.
        window.setFrameOrigin(NSPoint(x: window.frame.minX + CGFloat(windows.count % 5) * 26, y: window.frame.minY - CGFloat(windows.count % 5) * 26))
        windows[agent.id] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
