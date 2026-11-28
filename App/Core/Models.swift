import AppKit

/// Where an agent works: on this Mac inside the target window, or in its own cloud browser.
enum Backend: String { case desktop, cloud }

/// An agent is a robot plus one Markdown skill file. The file is the agent: edit it to change what it does.
struct AgentDefinition: Identifiable, Equatable {
    let id: String
    let name: String
    let color: NSColor
    let summary: String
    var backend: Backend = .desktop
    var placeholder: String = "Give me a task for this window…"
    var symbol: String = "bolt.fill"
    /// "window": stays in the window it was dropped on. "desktop": may move between the apps its skill names.
    var scope: String = "window"
    /// Learned by watching, rather than shipped with the app.
    var learned = false
}

struct WindowContext: Equatable {
    let windowID: CGWindowID
    let appName: String
    let title: String
    let bounds: CGRect
    var ownerPID: pid_t = 0
    var label: String { title.isEmpty ? appName : "\(appName) — \(title)" }
}

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// Skills live as plain Markdown in Application Support so anyone can open and edit them.
enum AgentStore {
    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ClickAway/Skills")
    private static let rosterURL = directory.appendingPathComponent("learned.json")
    private static let palette: [NSColor] = [.systemRed, .systemYellow, .systemMint, .systemCyan, .systemBrown]

    private struct Learned: Codable {
        var id: String
        var name: String
        var summary: String
        var placeholder: String
    }

    static func skillURL(_ id: String) -> URL { directory.appendingPathComponent(id + ".md") }

    /// Read at the moment an agent starts, so edits apply to the very next run.
    static func skill(_ id: String) -> String { (try? String(contentsOf: skillURL(id), encoding: .utf8)) ?? "" }

    /// Opens the agent's skill in the built-in editor window.
    @MainActor static func editSkill(_ id: String) {
        if let agent = load().first(where: { $0.id == id }) { SkillEditor.open(agent) }
    }

    static func revealSkills() { NSWorkspace.shared.open(directory) }

    private static let builtIn: [(String, String, NSColor, String, Backend, String, String)] = [
        ("triage", "Triage", .systemIndigo, "Reads the ticket and splits it into issues (read-only)", .desktop, "e.g. Break this ticket into issues and plan the fix", "list.bullet.clipboard.fill"),
        ("access", "Access", .systemBlue, "Gets a locked-out user signed in again", .desktop, "e.g. Fix the sign-in issue from the case file", "key.fill"),
        ("billing", "Billing", .systemOrange, "Reconciles charges and refunds duplicates", .desktop, "e.g. Fix the charge issue from the case file", "creditcard.fill"),
        ("records", "Records", .systemTeal, "Cleans CRM data by rule, never by guess", .desktop, "e.g. Merge duplicates and fill gaps from the notes", "tablecells.fill"),
        ("reply", "Reply", .systemPurple, "Drafts the reply from what the team actually did", .desktop, "e.g. Draft the reply covering both issues, don't send", "text.bubble.fill"),
        ("audit", "Audit", .systemPink, "Checks the work on screen (read-only)", .desktop, "e.g. Verify what the team changed here", "checkmark.shield.fill"),
        ("lookup", "Lookup", .systemGreen, "Researches in a cloud browser, in parallel", .cloud, "e.g. Find the vendor's fix for this error", "magnifyingglass")
    ]

    private static func learned() -> [Learned] {
        guard let data = try? Data(contentsOf: rosterURL) else { return [] }
        return (try? JSONDecoder().decode([Learned].self, from: data)) ?? []
    }

    private static func save(_ list: [Learned]) {
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: rosterURL, options: .atomic) }
    }

    static func load() -> [AgentDefinition] {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var agents = builtIn.map { id, name, color, summary, backend, placeholder, symbol -> AgentDefinition in
            // First run: copy the shipped skill out so it can be edited.
            if !FileManager.default.fileExists(atPath: skillURL(id).path),
               let bundled = Bundle.module.url(forResource: id, withExtension: "md", subdirectory: "Skills") {
                try? FileManager.default.copyItem(at: bundled, to: skillURL(id))
            }
            return AgentDefinition(id: id, name: name, color: color, summary: summary, backend: backend, placeholder: placeholder, symbol: symbol)
        }
        for (index, item) in learned().enumerated() where FileManager.default.fileExists(atPath: skillURL(item.id).path) {
            agents.append(AgentDefinition(id: item.id, name: item.name, color: palette[index % palette.count], summary: item.summary,
                                          placeholder: item.placeholder, symbol: "eye.fill", scope: "desktop", learned: true))
        }
        return agents
    }

    /// Restores a shipped skill to the version that came with the app.
    static func resetSkill(_ id: String) {
        guard let bundled = Bundle.module.url(forResource: id, withExtension: "md", subdirectory: "Skills"),
              let text = try? String(contentsOf: bundled, encoding: .utf8) else { return }
        try? text.write(to: skillURL(id), atomically: true, encoding: .utf8)
    }

    @discardableResult
    static func addLearned(name: String, summary: String, placeholder: String, skill: String) -> String {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var list = learned()
        let base = name.lowercased().filter { $0.isLetter || $0.isNumber }
        var id = "learned-" + (base.isEmpty ? "workflow" : base)
        var suffix = 2
        while list.contains(where: { $0.id == id }) { id = "learned-\(base)\(suffix)"; suffix += 1 }
        try? skill.write(to: skillURL(id), atomically: true, encoding: .utf8)
        list.append(Learned(id: id, name: name, summary: summary, placeholder: placeholder))
        save(list)
        return id
    }

    static func removeLearned(_ id: String) {
        save(learned().filter { $0.id != id })
        try? FileManager.default.trashItem(at: skillURL(id), resultingItemURL: nil)
    }
}
