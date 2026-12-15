import Foundation

/// Adds and removes the claude-minitoo hooks in Claude Code's user settings (`~/.claude/settings.json`),
/// leaving every other setting and every other tool's hooks alone.
struct HookInstaller {
    enum State: Equatable {
        /// Every event runs this app's hook.
        case installed
        /// Some events run a claude-minitoo hook, but not all of them, or one at another path
        /// (an older build, or the app before it was renamed).
        case outdated
        case notInstalled
    }

    enum InstallError: Error, CustomStringConvertible {
        case notJSON(String)

        var description: String {
            switch self {
            case let .notJSON(path): "\(path) is not a JSON object, so it was left as it is"
            }
        }
    }

    /// The Claude Code events the screen follows.
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "Notification", "Stop", "SessionEnd"]
    /// Tool and notification hooks need a matcher to run for every tool and every notification.
    static let eventsWithMatcher: Set = ["PreToolUse", "Notification"]

    let settingsURL: URL
    /// The command each hook runs: this app's program with `hook`.
    let command: String

    static let standard = HookInstaller(
        settingsURL: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json"),
        executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0]
    )

    init(settingsURL: URL, executablePath: String) {
        self.settingsURL = settingsURL
        let quoted = executablePath.contains(" ") ? "'\(executablePath)'" : executablePath
        command = "\(quoted) hook"
    }

    func state() throws -> State {
        let hooks = try readSettings()["hooks"] as? [String: Any] ?? [:]
        let commands = Self.events.map { event in Self.commands(in: hooks[event]).filter(Self.isOurs) }
        if commands.allSatisfy({ $0 == [command] }) { return .installed }
        return commands.contains(where: { !$0.isEmpty }) ? .outdated : .notInstalled
    }

    /// Adds this app's hook to every event, replacing older claude-minitoo hooks. Keeps a backup of
    /// the previous settings next to them.
    func install() throws {
        var settings = try readSettings()
        var hooks = Self.removingOurs(from: settings["hooks"] as? [String: Any] ?? [:])
        for event in Self.events {
            var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 5]]]
            if Self.eventsWithMatcher.contains(event) { group["matcher"] = ".*" }
            hooks[event] = (hooks[event] as? [Any] ?? []) + [group]
        }
        settings["hooks"] = hooks
        try write(settings)
    }

    /// Removes every claude-minitoo hook and nothing else.
    func uninstall() throws {
        var settings = try readSettings()
        let hooks = Self.removingOurs(from: settings["hooks"] as? [String: Any] ?? [:])
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        try write(settings)
    }

    /// Also recognises the hooks of the app's earlier name, minitoo-hello.
    static func isOurs(_ command: String) -> Bool {
        let plain = command.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\"", with: "")
        return plain.hasSuffix("/claude-minitoo hook") || plain.hasSuffix("/minitoo-hello hook")
            || plain == "claude-minitoo hook"
    }

    private static func commands(in groups: Any?) -> [String] {
        (groups as? [[String: Any]] ?? []).flatMap { group in
            (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        }
    }

    /// Drops our hooks from every event, then any group and event left empty by that.
    private static func removingOurs(from hooks: [String: Any]) -> [String: Any] {
        hooks.reduce(into: [:]) { result, entry in
            guard let groups = entry.value as? [Any] else {
                result[entry.key] = entry.value
                return
            }
            let kept = groups.compactMap { item -> Any? in
                guard var group = item as? [String: Any], let handlers = group["hooks"] as? [Any] else { return item }
                let others = handlers.filter { handler in
                    guard let command = (handler as? [String: Any])?["command"] as? String else { return true }
                    return !isOurs(command)
                }
                if others.count == handlers.count { return item }
                if others.isEmpty { return nil }
                group["hooks"] = others
                return group
            }
            if !kept.isEmpty { result[entry.key] = kept }
        }
    }

    private func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return [:] }
        let data = try Data(contentsOf: settingsURL)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.notJSON(settingsURL.path)
        }
        return settings
    }

    private func write(_ settings: [String: Any]) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: settingsURL.path) {
            let backup = settingsURL.appendingPathExtension("claude-minitoo-backup")
            try? fileManager.removeItem(at: backup)
            try fileManager.copyItem(at: settingsURL, to: backup)
        }
        let data = try JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try (data + Data("\n".utf8)).write(to: settingsURL, options: .atomic)
    }
}
