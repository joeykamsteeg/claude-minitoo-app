import Foundation

/// What the MiniToo shows about one Claude Code session.
/// Claude Code hooks write it (`claude-minitoo hook`), the watcher reads it (`claude-minitoo watch`).
struct ClaudeStatus: Codable, Equatable {
    enum State: String, Codable {
        case working, waiting, done, ready, ended
    }

    var state: State
    var project: String
    var detail: String
    var sessionId: String
    var updatedAt: Date
    /// The session's title as Claude Code shows it, when it has one.
    var sessionName: String?

    static let noSession = ClaudeStatus(
        state: .ended, project: "Claude Code", detail: "No session", sessionId: "", updatedAt: .distantPast,
        sessionName: "No sessions"
    )

    /// Maps the JSON a Claude Code hook receives on stdin to a status.
    /// Returns nil for events that should not change the screen.
    static func from(hookInput: Data, now: Date = Date()) throws -> ClaudeStatus? {
        let event = try JSONDecoder().decode(HookEvent.self, from: hookInput)
        let project = event.cwd.map(projectName(forDirectory:)) ?? "Claude Code"
        let session = event.sessionId ?? ""
        let name = event.transcriptPath.flatMap(sessionTitle(transcriptAt:))

        let stateAndDetail: (State, String)?
        switch event.hookEventName {
        case "SessionStart": stateAndDetail = (.ready, "New session")
        case "UserPromptSubmit": stateAndDetail = (.working, "Thinking")
        case "PreToolUse": stateAndDetail = (.working, toolLabel(event.toolName))
        case "Notification":
            let needsPermission = (event.message ?? "").localizedCaseInsensitiveContains("permission")
            stateAndDetail = (.waiting, needsPermission ? "Needs your OK" : "Waiting for you")
        case "Stop": stateAndDetail = (.done, "Finished")
        case "SessionEnd": stateAndDetail = (.ended, "Session closed")
        default: stateAndDetail = nil
        }
        guard let (state, detail) = stateAndDetail else { return nil }
        return ClaudeStatus(
            state: state, project: project, detail: detail, sessionId: session, updatedAt: now, sessionName: name
        )
    }

    /// A short label for the tool Claude is about to use.
    static func toolLabel(_ toolName: String?) -> String {
        guard let toolName, !toolName.isEmpty else { return "Working" }
        switch toolName {
        case "Bash": return "Terminal"
        case "Read": return "Reading a file"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing a file"
        case "Grep", "Glob": return "Searching"
        case "WebFetch", "WebSearch": return "On the web"
        case "Task", "Agent": return "Subagent"
        default:
            // MCP tools are named mcp__<server>__<tool>; the tool part is the readable bit.
            if toolName.hasPrefix("mcp__"), let last = toolName.components(separatedBy: "__").last, !last.isEmpty {
                return last.replacingOccurrences(of: "_", with: " ")
            }
            return toolName
        }
    }

    /// The name of the repository a directory belongs to, so a session in a subfolder or in a git
    /// worktree (`<repo>/.claude/worktrees/upbeat-lovelace-c6c527`) shows the repository's name.
    /// Walks up to the nearest `.git`: a folder marks the repository itself; a file is a worktree,
    /// whose `gitdir: <repo>/.git/worktrees/<name>` line names the main repository. Outside git,
    /// the directory's own name.
    static func projectName(forDirectory path: String) -> String {
        let start = URL(fileURLWithPath: path).standardizedFileURL
        var directory = start
        while directory.path != "/" {
            let git = directory.appendingPathComponent(".git")
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isFolder) {
                if isFolder.boolValue { return directory.lastPathComponent }
                if let main = mainRepository(ofWorktreeGitFile: git) { return main }
                return directory.lastPathComponent
            }
            directory.deleteLastPathComponent()
        }
        return start.lastPathComponent
    }

    /// `gitdir: /…/weather-app/.git/worktrees/upbeat-lovelace` → "weather-app". nil for other
    /// `.git` files, such as a submodule's, and when the file can't be read: the caller then uses the folder's name.
    private static func mainRepository(ofWorktreeGitFile url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") })
        else { return nil }
        let gitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let parts = gitDir.split(separator: "/")
        guard let dotGit = parts.lastIndex(of: ".git"), dotGit > 0,
              parts.dropFirst(dotGit + 1).first == "worktrees"
        else { return nil }
        return String(parts[dotGit - 1])
    }

    /// The newest title in a Claude Code transcript (JSON lines): a title the person or the app gave
    /// the session ("custom-title"), else Claude Code's own summary. Only the last megabyte is read,
    /// since the title is written again as the session goes on. nil when there is none (yet), which is
    /// normal for a new session, or when the transcript can't be read: the screen then shows the project alone.
    static func sessionTitle(transcriptAt path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let tailSize: UInt64 = 1 << 20
        guard let size = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: size > tailSize ? size - tailSize : 0)) != nil,
              let data = try? handle.readToEnd()
        else { return nil }

        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed()
        where line.contains("\"custom-title\"") || line.contains("\"summary\"") {
            guard let entry = try? JSONDecoder().decode(TranscriptTitle.self, from: Data(line.utf8)) else { continue }
            let title = (entry.type == "custom-title" ? entry.customTitle : entry.type == "summary" ? entry.summary : nil)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let title, !title.isEmpty { return title }
        }
        return nil
    }

    private struct TranscriptTitle: Decodable {
        let type: String?
        let customTitle: String?
        let summary: String?
    }

    private struct HookEvent: Decodable {
        let hookEventName: String
        let sessionId: String?
        let cwd: String?
        let toolName: String?
        let message: String?
        let transcriptPath: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case sessionId = "session_id"
            case cwd
            case toolName = "tool_name"
            case message
            case transcriptPath = "transcript_path"
        }
    }
}

/// One status file per Claude Code session, shared by the hook and the watcher. One file per session
/// means hooks of sessions running side by side never overwrite each other.
struct SessionStore {
    let directory: URL

    static let standard = SessionStore(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("claude-minitoo/sessions"))

    /// Sessions not heard from for this long are left off the screen: their Claude Code was probably
    /// closed without a SessionEnd (a crash, a closed laptop).
    static let staleAfter: TimeInterval = 8 * 60 * 60

    /// Saves the status of its session; a closed session is removed instead.
    func write(_ status: ClaudeStatus) throws {
        let url = fileURL(for: status.sessionId)
        if status.state == .ended {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(status).write(to: url, options: .atomic)
    }

    /// Takes a session off the screen. It comes back with its next hook event, if it is still running.
    func remove(sessionId: String) throws {
        let url = fileURL(for: sessionId)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Takes every session off the screen.
    func removeAll() throws {
        for url in files() { try FileManager.default.removeItem(at: url) }
    }

    /// The sessions to show, most urgent first: waiting for you, then working, done and ready;
    /// within a state the most recent first. Unreadable files are reported and skipped.
    func current(now: Date = Date(), onError: (URL, Error) -> Void = { _, _ in }) -> [ClaudeStatus] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files().compactMap { url -> ClaudeStatus? in
            do {
                return try decoder.decode(ClaudeStatus.self, from: Data(contentsOf: url))
            } catch {
                onError(url, error)
                return nil
            }
        }
        .filter { $0.state != .ended && now.timeIntervalSince($0.updatedAt) < Self.staleAfter }
        .sorted { ($0.state.urgency, $1.updatedAt) < ($1.state.urgency, $0.updatedAt) }
    }

    /// Changes whenever a session file is added, changed or removed.
    func signature() -> [String] {
        files().map { url in
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return "\(url.lastPathComponent) \(modified?.timeIntervalSince1970 ?? 0)"
        }
    }

    private func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Session ids are UUIDs; anything else is cleaned so it can't point outside the directory.
    private func fileURL(for sessionId: String) -> URL {
        let safe = String(sessionId.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(64))
        return directory.appendingPathComponent((safe.isEmpty ? "unknown" : safe) + ".json")
    }
}

extension ClaudeStatus.State {
    /// Lower is shown higher up.
    var urgency: Int {
        switch self {
        case .waiting: 0
        case .working: 1
        case .done: 2
        case .ready: 3
        case .ended: 4
        }
    }
}
