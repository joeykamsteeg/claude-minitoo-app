import AppKit
import Combine
import SwiftUI

/// The menu bar icon and its window: whether the MiniToo is connected, the sessions on its screen,
/// the Claude Code hooks, and a button to send the screen again.
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let watcher: Watcher
    private let hooks = HookModel(installer: .standard)
    private var statusItem: NSStatusItem?
    private var panel: MenuPanel?
    private var subscriptions: [AnyCancellable] = []

    init(watcher: Watcher) {
        self.watcher = watcher
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        panel = MenuPanel(content: MenuView(watcher: watcher, hooks: hooks))

        subscriptions.append(watcher.$connection.sink { [weak self] connection in self?.updateIcon(for: connection) })
        // Sessions coming and going, a hook message appearing, or the volume slider showing with the
        // sounds change the window's height.
        let contentChanges = Publishers.Merge4(
            watcher.$sessions.map { _ in () }, watcher.$connection.map { _ in () }, hooks.objectWillChange.map { _ in () },
            watcher.$soundsEnabled.map { _ in () }
        )
        subscriptions.append(contentChanges.receive(on: RunLoop.main).sink { [weak self] in self?.panel?.fitContent() })
        watcher.start()
    }

    /// Opening the app again (a double-click while it runs) shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    @objc private func togglePanel() {
        guard let panel else { return }
        if panel.isVisible {
            panel.close()
        } else if !panel.justClosedByOutsideClick {
            showPanel()
        }
    }

    private func showPanel() {
        hooks.reload()
        panel?.show(below: statusItem?.button?.window?.frame)
    }

    private func updateIcon(for connection: Watcher.Connection) {
        let state: MiniTooIcon.State = switch connection {
        case .connected: .connected
        case .connecting: .connecting
        case .disconnected: .disconnected
        }
        statusItem?.button?.image = MiniTooIcon.image(for: state)
    }
}

/// The menu bar icon: a small retro PC like the MiniToo itself. Connected, its screen shows the three
/// session bars; connecting, the screen is empty; not connected, a line crosses it out.
enum MiniTooIcon {
    enum State { case connected, connecting, disconnected }

    static func image(for state: State) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "claude-minitoo"
        return image
    }

    private static func draw(_ state: State) {
        NSColor.black.setFill()
        // The upright case, with the screen and the disk slot cut out of it.
        let body = NSBezierPath(roundedRect: NSRect(x: 3, y: 1.5, width: 12, height: 15), xRadius: 2.5, yRadius: 2.5)
        let screen = NSRect(x: 4.75, y: 6.75, width: 8.5, height: 8)
        body.append(NSBezierPath(roundedRect: screen, xRadius: 1, yRadius: 1))
        body.append(NSBezierPath(roundedRect: NSRect(x: 9, y: 3.5, width: 4, height: 1.25), xRadius: 0.6, yRadius: 0.6))
        body.windingRule = .evenOdd
        body.fill()

        switch state {
        case .connected:
            for row in 0 ..< 3 {
                let y = screen.minY + 1.25 + CGFloat(row) * 2.15
                NSBezierPath(roundedRect: NSRect(x: screen.minX + 1.25, y: y, width: screen.width - 2.5, height: 1.4), xRadius: 0.4, yRadius: 0.4).fill()
            }
        case .connecting:
            break
        case .disconnected:
            // A slash with a clear edge, so it stands apart from the case behind it.
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: 2, y: 17))
            slash.line(to: NSPoint(x: 16, y: 1))
            slash.lineCapStyle = .round
            NSGraphicsContext.current?.compositingOperation = .clear
            slash.lineWidth = 3.5
            slash.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setStroke()
            slash.lineWidth = 1.5
            slash.stroke()
        }
    }
}

/// The window under the menu bar icon. NSPopover places itself over the menu bar on recent macOS
/// versions, so this panel puts itself just below the menu bar, under the icon, by itself.
final class MenuPanel: NSPanel {
    private var outsideClickMonitor: Any?
    /// Space between the panel and the sides of the screen; it touches the menu bar at the top.
    private let screenMargin: CGFloat = 6
    static let cornerRadius: CGFloat = 13

    init<Content: View>(content: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView()
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.cornerRadius
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        // The thin light edge of macOS's own menu bar windows.
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            host.topAnchor.constraint(equalTo: background.topAnchor),
            host.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        contentView = background
    }

    override var canBecomeKey: Bool { true }

    /// Resizes an open panel to its content, keeping its top against the menu bar.
    func fitContent() {
        guard isVisible, let content = contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size.height != frame.height else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    /// Shows the panel under `anchor` (the menu bar icon, in screen coordinates), kept on that screen.
    func show(below anchor: NSRect?) {
        let anchor = anchor ?? .zero
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        guard let content = contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let visible = screen.visibleFrame
        // The top of the visible frame is the bottom of the menu bar. Like macOS's own menu bar
        // windows, the panel starts at the left edge of the icon.
        let x = min(max(anchor.minX - 8, visible.minX + screenMargin), visible.maxX - size.width - screenMargin)
        setFrame(NSRect(x: x, y: visible.maxY - size.height, width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closedByOutsideClickAt = Date()
            self?.close()
        }
    }

    /// The menu bar draws the icon outside this app, so a click on the icon also counts as a click
    /// outside the panel: it closes the panel just before the icon's own action runs. That action
    /// must then not open it again.
    private var closedByOutsideClickAt = Date.distantPast
    var justClosedByOutsideClick: Bool { Date().timeIntervalSince(closedByOutsideClickAt) < 0.3 }

    override func close() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        super.close()
    }

    override func cancelOperation(_ sender: Any?) { close() }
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

/// Laid out like macOS's own menu bar windows (Wi-Fi, Bluetooth): grey section headers, rows with a
/// round icon, a switch for the hooks, and menu-style commands at the bottom.
struct MenuView: View {
    @ObservedObject var watcher: Watcher
    @ObservedObject var hooks: HookModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("claude-minitoo")
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 4)

            separator
            section("MiniToo")
            device
            soundRow
            separator
            section("Sessions")
            sessions
            separator
            section("Claude Code")
            hookRow
            separator
            MenuCommand("Refresh Screen") { watcher.refresh() }
            MenuCommand("Clear All Sessions", enabled: !watcher.sessions.isEmpty) { watcher.clearSessions() }
            MenuCommand("Quit claude-minitoo") { NSApp.terminate(nil) }
                .padding(.bottom, 8)
        }
        .frame(width: 340)
    }

    // MARK: Hooks

    /// On when the hooks are installed for this copy of the app; turning it on installs or updates them.
    private var hooksBinding: Binding<Bool> {
        Binding(
            get: { hooks.state == .installed },
            set: { $0 ? hooks.install() : hooks.uninstall() }
        )
    }

    /// The hooks that tell the app what each session is doing, with a switch to install or remove them.
    private var hookRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            MenuRow(
                symbol: "link",
                tint: hooks.state == .installed ? Color(cgColor: StatusScreen.background(for: .working)) : nil,
                title: "Hooks",
                subtitle: hookDetail
            ) {
                Toggle("Hooks", isOn: hooksBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
            if let problem = hooks.problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
    }

    private var hookDetail: String {
        switch hooks.state {
        case .installed: "Installed in ~/.claude/settings.json"
        case .outdated: "Set up for an older copy of the app. Turn on to update."
        case .notInstalled: "Not installed. Turn on so the screen follows your sessions."
        }
    }

    // MARK: MiniToo

    private var device: some View {
        // The reason it isn't connected says what to do, so it gets every line it needs.
        MenuRow(symbol: "display", tint: deviceTint, title: deviceTitle, subtitle: deviceDetail, subtitleLineLimit: nil) {
            switch watcher.connection {
            // The blue icon already says it's connected, so the battery takes the place of a label.
            case .connected:
                if let percent = watcher.batteryPercent { battery(percent) }
            case .connecting:
                Text("Connecting…").font(.system(size: 12)).foregroundStyle(.secondary)
            // The grey icon and the reason below the name say it; a label would only squeeze the reason.
            case .disconnected:
                EmptyView()
            }
        }
    }

    /// The battery level, like in macOS's Bluetooth menu: an icon and the percentage.
    private func battery(_ percent: Int) -> some View {
        HStack(spacing: 4) {
            Text("\(percent)%").font(.system(size: 12)).monospacedDigit()
            Image(systemName: Battery.symbol(for: percent)).font(.system(size: 13))
        }
        .foregroundStyle(Battery.isLow(percent) ? Color.red : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent")
    }

    private var deviceTint: Color? {
        if case .connected = watcher.connection { return .accentColor }
        return nil
    }

    private var deviceTitle: String {
        switch watcher.connection {
        case let .connected(name): name
        case .connecting, .disconnected: "MiniToo"
        }
    }

    private var deviceDetail: String? {
        switch watcher.connection {
        case .connected:
            watcher.lastUpdate.map { "Updated at \($0.formatted(date: .omitted, time: .shortened))" }
        case .connecting: nil
        case let .disconnected(reason): reason
        }
    }

    /// Sounds when a session finishes or needs you, played on the MiniToo's speaker, with their volume.
    private var soundRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(
                symbol: watcher.soundsEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                tint: watcher.soundsEnabled ? .accentColor : nil,
                title: "Sounds",
                subtitle: "On Done and Your turn"
            ) {
                Toggle("Sounds", isOn: $watcher.soundsEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
            if watcher.soundsEnabled {
                volumeSlider
            }
        }
    }

    /// The volume of the sounds, like the slider in macOS's Sound menu. Letting go plays the Done
    /// sound at the new volume.
    private var volumeSlider: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Slider(value: $watcher.soundVolume, in: 0 ... 1) { editing in
                if !editing { watcher.previewSound() }
            }
            .controlSize(.small)
            .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        // Lines up with the row's title, past its round icon.
        .padding(.leading, 50)
        .padding(.trailing, 14)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    // MARK: Sessions

    @ViewBuilder private var sessions: some View {
        if watcher.sessions.isEmpty {
            Text("No active sessions")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        }
        ForEach(watcher.sessions, id: \.sessionId) { session in
            SessionRow(session: session) { watcher.remove(session) }
        }
    }

    // MARK: Building blocks

    private var separator: some View {
        Divider().padding(.horizontal, 14).padding(.vertical, 8)
    }

    /// A small heading over a group of rows, like the ones in macOS's Wi-Fi menu.
    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }
}

/// A row with a round icon, like the networks in the Wi-Fi menu. A tint fills the circle; without one
/// the circle is grey.
private struct MenuRow<Trailing: View>: View {
    /// nil shows the loading spinner.
    let symbol: String?
    let tint: Color?
    let title: String
    let subtitle: String?
    /// nil lets the subtitle take as many lines as it needs.
    var subtitleLineLimit: Int? = 2
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(tint ?? Color.primary.opacity(0.12))
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint == nil ? Color.primary : Color.white)
                } else {
                    SpinnerView().frame(width: 14, height: 14)
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13)).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(subtitleLineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
    }
}

/// A session with its state. On hover a button appears to take it off the screen; right-click works too.
private struct SessionRow: View {
    let session: ClaudeStatus
    let remove: () -> Void
    @StateObject private var hover = Hover()

    var body: some View {
        MenuRow(
            symbol: session.state == .working ? nil : StatusScreen.symbolName(for: session.state) ?? "circle.fill",
            tint: Color(cgColor: StatusScreen.background(for: session.state)),
            title: session.project,
            subtitle: session.sessionName
        ) {
            if hover.active {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove from the screen")
            } else {
                Text(StatusScreen.title(for: session.state)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        // Highlighted on hover like a menu item, so it's clear which session the ⓧ removes.
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hover.active ? Color.primary.opacity(0.07) : Color.clear)
                .padding(.horizontal, 5)
        )
        .contentShape(Rectangle())
        .onHover { hover.active = $0 }
        .contextMenu { Button("Remove Session", action: remove) }
    }
}

/// The loading spinner of a working session. The MiniToo shows circular arrows instead: it can't take animations.
private struct SpinnerView: View {
    var body: some View {
        // One spoke at a time; one turn takes 800 ms.
        let stepSeconds = Double(StatusScreen.frameDurationMs) / 1000 * Double(StatusScreen.spinnerFrames) / Double(Spinner.spokeCount)
        TimelineView(.periodic(from: .now, by: stepSeconds)) { timeline in
            let step = Int(timeline.date.timeIntervalSinceReferenceDate / stepSeconds)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = min(size.width, size.height) / 2
                for spoke in Spinner.spokes(frame: step % Spinner.spokeCount) {
                    // SwiftUI's y axis points down: clockwise from the top is (sin, -cos).
                    let direction = CGPoint(x: sin(spoke.angle), y: -cos(spoke.angle))
                    var path = Path()
                    path.move(to: CGPoint(x: center.x + direction.x * outer * Spinner.innerRadius, y: center.y + direction.y * outer * Spinner.innerRadius))
                    path.addLine(to: CGPoint(x: center.x + direction.x * (outer - 1), y: center.y + direction.y * (outer - 1)))
                    context.stroke(path, with: .color(.white.opacity(spoke.opacity)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                }
            }
        }
    }
}

/// Hover state in an object: this build compiles without the SwiftUI macro plugin that @State needs.
private final class Hover: ObservableObject {
    @Published var active = false
}

/// A plain command at the bottom of the window, highlighted on hover like a menu item.
private struct MenuCommand: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    @StateObject private var hover = Hover()

    init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hover.active && enabled ? Color.primary.opacity(0.1) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .foregroundStyle(enabled ? Color.primary : Color.secondary)
        .onHover { hover.active = $0 }
        .padding(.horizontal, 5)
    }
}
