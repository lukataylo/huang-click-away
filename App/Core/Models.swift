import AppKit

/// Where an agent works: on this Mac inside the target window, or in its own cloud browser.
enum Backend: String { case desktop, cloud }

struct AgentDefinition: Identifiable, Equatable {
    let id: String
    let name: String
    let color: NSColor
    let summary: String
    let skillText: String
    var backend: Backend = .desktop
    var placeholder: String = "Give me a task for this window…"
    var symbol: String = "bolt.fill"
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

struct SkillLoader {
    static func load() -> [AgentDefinition] {
        let roster: [(String, String, NSColor, String, Backend, String, String)] = [
            ("triage", "Triage", .systemIndigo, "Reads the ticket and splits it into issues (read-only)", .desktop, "e.g. Break this ticket into issues and plan the fix", "list.bullet.clipboard.fill"),
            ("access", "Access", .systemBlue, "Gets a locked-out user signed in again", .desktop, "e.g. Jane Whitfield at Acme Logistics is locked out", "key.fill"),
            ("billing", "Billing", .systemOrange, "Reconciles charges and refunds duplicates", .desktop, "e.g. Acme Logistics was charged twice for November", "creditcard.fill"),
            ("records", "Records", .systemTeal, "Cleans CRM data by rule, never by guess", .desktop, "e.g. Merge duplicates and fill gaps from the notes", "tablecells.fill"),
            ("reply", "Reply", .systemPurple, "Drafts the reply from what the team actually did", .desktop, "e.g. Draft the reply covering both issues, don't send", "text.bubble.fill"),
            ("audit", "Audit", .systemPink, "Checks the work on screen (read-only)", .desktop, "e.g. Verify what the team changed here", "checkmark.shield.fill"),
            ("lookup", "Lookup", .systemGreen, "Researches in a cloud browser, in parallel", .cloud, "e.g. Find the vendor's fix for this error", "magnifyingglass")
        ]
        return roster.map { id, name, color, summary, backend, placeholder, symbol in
            let url = Bundle.module.url(forResource: id, withExtension: "md", subdirectory: "Skills")
            let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            return AgentDefinition(id: id, name: name, color: color, summary: summary, skillText: text, backend: backend, placeholder: placeholder, symbol: symbol)
        }
    }
}
