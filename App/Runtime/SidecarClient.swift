import AppKit
import ApplicationServices

struct AgentEventLine {
    let kind: String
    let text: String
    let callID: String
}

/// Talks to the local agent runner (sidecar/sidecar.py), which owns the H Agents API sessions.
enum SidecarClient {
    static let base = URL(string: "http://127.0.0.1:\(ProcessInfo.processInfo.environment["CLICKAWAY_PORT"] ?? "48765")")!

    private static func call(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 15) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: path, relativeTo: base)!)
        request.timeoutInterval = timeout
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw AppError.message("The agent runner is not reachable. Start it with ./run.sh") }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw AppError.message(json["error"] as? String ?? "The agent runner returned an error (\(http.statusCode)).")
        }
        return json
    }

    /// The runner's state: mode ("live" or "mock"), case-file size, and what Watch has seen. Nil when unreachable.
    static func health() async -> [String: Any]? { try? await call("/health", timeout: 2) }

    static func startWatching() async throws { _ = try await call("/record/start", body: [:]) }

    /// Stops watching and returns the skill written from the recording: name, summary, example, skill.
    static func stopWatching() async throws -> [String: Any] { try await call("/record/stop", body: [:], timeout: 200) }

    /// Forgets the shared case file so the next customer starts clean.
    static func clearCase() async { _ = try? await call("/case/clear", body: [:]) }

    static func start(agent: AgentDefinition, task: String, window: WindowContext, url: String?) async throws -> String {
        let screen = CGDisplayBounds(CGMainDisplayID())
        var info: [String: Any] = ["app": window.appName, "title": window.title,
            "x": window.bounds.minX, "y": window.bounds.minY, "w": window.bounds.width, "h": window.bounds.height,
            "screen_w": screen.width, "screen_h": screen.height]
        if let url { info["url"] = url }
        // The skill file is read now, so an edit made a moment ago already applies.
        let json = try await call("/sessions", body: ["agent_id": agent.id, "name": agent.name, "skill": AgentStore.skill(agent.id),
            "backend": agent.backend.rawValue, "scope": agent.scope, "task": task, "window": info], timeout: 30)
        guard let id = json["id"] as? String else { throw AppError.message("The agent runner did not start a session.") }
        return id
    }

    static func events(_ id: String, from index: Int) async throws -> (events: [AgentEventLine], next: Int, done: Bool) {
        let json = try await call("/sessions/\(id)/events?from=\(index)&wait=20", timeout: 40)
        let lines = (json["events"] as? [[String: Any]] ?? []).map {
            AgentEventLine(kind: $0["kind"] as? String ?? "", text: $0["text"] as? String ?? "", callID: $0["call_id"] as? String ?? "")
        }
        return (lines, json["next"] as? Int ?? index + lines.count, json["done"] as? Bool ?? false)
    }

    static func send(_ id: String, _ action: String, _ body: [String: Any] = [:]) async {
        _ = try? await call("/sessions/\(id)/\(action)", body: body)
    }
}

enum WindowFocus {
    /// Brings the target window to the front so the desktop agent sees and acts on it.
    @MainActor static func raise(_ window: WindowContext) {
        NSRunningApplication(processIdentifier: window.ownerPID)?.activate()
        let app = AXUIElementCreateApplication(window.ownerPID)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        for candidate in windows {
            var position: CFTypeRef?, size: CFTypeRef?
            AXUIElementCopyAttributeValue(candidate, kAXPositionAttribute as CFString, &position)
            AXUIElementCopyAttributeValue(candidate, kAXSizeAttribute as CFString, &size)
            guard let position, let size else { continue }
            var point = CGPoint.zero, extent = CGSize.zero
            AXValueGetValue(position as! AXValue, .cgPoint, &point)
            AXValueGetValue(size as! AXValue, .cgSize, &extent)
            if abs(point.x - window.bounds.minX) < 6, abs(point.y - window.bounds.minY) < 6, abs(extent.width - window.bounds.width) < 6 {
                AXUIElementPerformAction(candidate, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(candidate, kAXMainAttribute as CFString, kCFBooleanTrue)
                return
            }
        }
    }
}

enum BrowserURL {
    /// The front tab's address when the window belongs to a known browser; nil otherwise.
    static func fetch(pid: pid_t) async -> String? {
        guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return nil }
        let tab: String
        switch bundle {
        case "com.apple.Safari": tab = "current tab"
        case "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser": tab = "active tab"
        default: return nil
        }
        let script = "tell application id \"\(bundle)\" to get URL of \(tab) of front window"
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { continuation.resume(returning: nil); return }
                // A pending Automation prompt must not hold up the agent.
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
                process.waitUntilExit()
                let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                continuation.resume(returning: text.hasPrefix("http") ? text : nil)
            }
        }
    }
}
