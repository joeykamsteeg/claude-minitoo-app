import AppKit
import Combine
import SwiftUI

/// The menu bar icon and its window: whether the MiniToo is connected, the sessions on its screen,
/// the Claude Code hooks, and a button to send the screen again.
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let watcher: Watcher
    private let hooks = HookModel(installer: .standard)
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var subscription: AnyCancellable?

    init(watcher: Watcher) {
        self.watcher = watcher
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuView(watcher: watcher, hooks: hooks))

        subscription = watcher.$connection.sink { [weak self] connection in self?.updateIcon(for: connection) }
        watcher.start()
    }

    /// Opening the app again (a double-click while it runs) shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    @objc private func togglePopover() {
        popover.isShown ? popover.performClose(nil) : showPopover()
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        hooks.reload()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateIcon(for connection: Watcher.Connection) {
        let name: String
        switch connection {
        case .connected: name = "rectangle.split.1x2"
        case .connecting: name = "rectangle.dashed"
        case .disconnected: name = "exclamationmark.triangle"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "claude-minitoo")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }
}

/// The hook state for the window, read again each time the window opens.
final class HookModel: ObservableObject {
    @Published private(set) var state = HookInstaller.State.notInstalled
    @Published private(set) var problem: String?
    let installer: HookInstaller

    init(installer: HookInstaller) {
        self.installer = installer
        reload()
    }

    func reload() {
        perform { state = try installer.state() }
    }

    func install() {
        perform {
            try installer.install()
            state = try installer.state()
            log("Installed the Claude Code hooks in \(installer.settingsURL.path)")
        }
    }

    func uninstall() {
        perform {
            try installer.uninstall()
            state = try installer.state()
            log("Removed the Claude Code hooks from \(installer.settingsURL.path)")
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            problem = nil
        } catch {
            log("Claude Code hooks: \(error)")
            problem = "\(error)"
        }
    }
}

struct MenuView: View {
    @ObservedObject var watcher: Watcher
    @ObservedObject var hooks: HookModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("claude-minitoo").font(.headline)
            device
            Divider()
            sessions
            Divider()
            hookSection
            Divider()
            HStack {
                Button("Refresh screen") { watcher.refresh() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var device: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(deviceColor).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(deviceTitle).font(.system(size: 13, weight: .medium))
                Text(deviceDetail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var deviceColor: Color {
        switch watcher.connection {
        case .connected: .green
        case .connecting: .orange
        case .disconnected: .red
        }
    }

    private var deviceTitle: String {
        switch watcher.connection {
        case let .connected(name): "Connected to \(name)"
        case .connecting: "Connecting…"
        case .disconnected: "Not connected"
        }
    }

    private var deviceDetail: String {
        switch watcher.connection {
        case .connected, .connecting:
            watcher.lastUpdate.map { "Screen updated at \($0.formatted(date: .omitted, time: .shortened))" }
                ?? "Waiting for the first update"
        case let .disconnected(reason): "\(reason) Trying again every 10 seconds."
        }
    }

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sessions").font(.caption).foregroundStyle(.secondary)
            if watcher.sessions.isEmpty {
                Text("No active sessions").foregroundStyle(.secondary)
            }
            ForEach(watcher.sessions, id: \.sessionId) { session in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(cgColor: StatusScreen.background(for: session.state)))
                        .frame(width: 4, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.project).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if let name = session.sessionName, !name.isEmpty {
                            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(StatusScreen.title(for: session.state)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hookSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude Code hooks").font(.system(size: 13, weight: .medium))
                    Text(hookDetail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                switch hooks.state {
                case .installed: Button("Remove") { hooks.uninstall() }
                case .outdated: Button("Update") { hooks.install() }
                case .notInstalled: Button("Install") { hooks.install() }
                }
            }
            if let problem = hooks.problem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hookDetail: String {
        switch hooks.state {
        case .installed: "Installed in ~/.claude/settings.json"
        case .outdated: "Set up for an older copy of the app"
        case .notInstalled: "Not installed: the screen won't change"
        }
    }
}
