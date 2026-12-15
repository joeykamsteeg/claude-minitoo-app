import IOBluetooth
import Combine
import Foundation

/// Keeps the MiniToo in sync with the session files that the Claude Code hooks write, and publishes
/// what it is doing for the menu bar window. Reconnects when the MiniToo goes away and comes back.
/// Runs on the main run loop: the Bluetooth callbacks arrive there too.
final class Watcher: ObservableObject {
    enum Connection: Equatable {
        case connecting
        case connected(device: String)
        case disconnected(reason: String)
    }

    @Published private(set) var connection = Connection.connecting
    @Published private(set) var sessions: [ClaudeStatus] = []
    @Published private(set) var lastUpdate: Date?
    /// The MiniToo's battery level in percent, when macOS knows it.
    @Published private(set) var batteryPercent: Int?
    /// Play a sound when a session finishes or needs you. Remembered between launches.
    @Published var soundsEnabled = UserDefaults.standard.object(forKey: "soundsEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundsEnabled, forKey: "soundsEnabled") }
    }
    /// The state of each session the last time the files were read, to notice changes for the sounds.
    private var knownStates: [String: ClaudeStatus.State] = [:]

    private let store: SessionStore
    private let address: String?
    private var sender: BluetoothSender?
    private var lastSentImage: Data?
    private var retryAfter = Date.distantPast
    private var timer: Timer?
    private var pendingSince: Date?
    private var lastSignature: [String]?
    private var lastRefresh = Date()
    private var lastLinkCheck = Date()
    /// No new transfer before this time: the MiniToo needs a moment to take in the last one.
    private var quietUntil = Date.distantPast
    /// Transfers in a row the MiniToo didn't accept; after a few it is probably stuck on its own loading screen.
    private var refusals = 0

    /// Wait until the status has been quiet this long, so a burst of tool calls sends one image.
    private let settleTime: TimeInterval = 0.4
    private let pollInterval: TimeInterval = 0.25
    private let retryDelay: TimeInterval = 10
    /// Redraw now and then even without changes, so sessions that went stale drop off the screen.
    private let refreshInterval: TimeInterval = 60
    /// How often to check that the MiniToo is still there while nothing is being sent.
    private let linkCheckInterval: TimeInterval = 5
    /// Pause after a transfer. Back-to-back transfers, above all animations, can leave the MiniToo
    /// stuck on its own loading screen until its button is pressed.
    private let pauseAfterImage: TimeInterval = 1
    private let pauseAfterAnimation: TimeInterval = 4

    init(store: SessionStore = .standard, address: String?) {
        self.store = store
        self.address = address
    }

    func start() {
        log("Watching \(store.directory.path)")
        sessions = currentSessions()
        knownStates = Self.states(of: sessions)
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Sends the screen again right away, also when it did not change; reconnects if needed.
    func refresh() {
        log("Refresh requested")
        lastSentImage = nil
        retryAfter = .distantPast
        pendingSince = .distantPast
    }

    /// Takes one session off the screen right away.
    func remove(_ session: ClaudeStatus) {
        update("Removed session \(session.project)") { try store.remove(sessionId: session.sessionId) }
    }

    /// Takes every session off the screen right away.
    func clearSessions() {
        update("Cleared all sessions") { try store.removeAll() }
    }

    private func update(_ message: String, _ change: () throws -> Void) {
        do {
            try change()
            log(message)
        } catch {
            log("Could not change the sessions: \(error)")
        }
        sessions = currentSessions()
        retryAfter = .distantPast
        pendingSince = .distantPast
    }

    private func tick() {
        let signature = store.signature()
        if signature != lastSignature || Date().timeIntervalSince(lastRefresh) >= refreshInterval {
            if signature != lastSignature { announceChanges() }
            lastSignature = signature
            lastRefresh = Date()
            pendingSince = Date()
        }
        checkLink()
        let settled = pendingSince.map { Date().timeIntervalSince($0) >= settleTime } ?? (lastSentImage == nil)
        guard settled, Date() >= retryAfter, Date() >= quietUntil else { return }
        sessions = currentSessions()
        if show(sessions) { pendingSince = nil }
    }

    /// Plays a sound right away when a session finishes or needs you, without waiting for the screen.
    private func announceChanges() {
        let latest = currentSessions()
        if soundsEnabled, let cue = SoundCue.cue(previous: knownStates, current: latest) {
            log("Playing the \(cue.soundName) sound")
            SoundPlayer.play(cue)
        }
        knownStates = Self.states(of: latest)
    }

    private static func states(of sessions: [ClaudeStatus]) -> [String: ClaudeStatus.State] {
        Dictionary(sessions.map { ($0.sessionId, $0.state) }, uniquingKeysWith: { first, _ in first })
    }

    /// Notices a MiniToo that was switched off or went out of range while the screen stayed the same,
    /// so the next tick reconnects and sends the screen again.
    private func checkLink() {
        guard Date().timeIntervalSince(lastLinkCheck) >= linkCheckInterval, let sender else { return }
        lastLinkCheck = Date()
        guard !sender.device.isConnected() else {
            updateBattery(of: sender.device)
            return
        }
        batteryPercent = nil
        log("Lost the connection to the MiniToo.")
        sender.close()
        self.sender = nil
        lastSentImage = nil
        connection = .disconnected(reason: "The MiniToo is off or out of range.")
    }

    private func updateBattery(of device: IOBluetoothDevice) {
        let percent = Self.batteryPercent(of: device)
        guard percent != batteryPercent else { return }
        log("Battery level: \(percent.map { "\($0)%" } ?? "unknown")")
        batteryPercent = percent
    }

    /// The battery level macOS shows in its Bluetooth menu. IOBluetooth has no public API for it,
    /// so this asks for the property by name and gives nil when it isn't there or macOS doesn't know.
    static func batteryPercent(of device: IOBluetoothDevice) -> Int? {
        let key = "batteryPercentSingle"
        guard device.responds(to: NSSelectorFromString(key)),
              let percent = (device.value(forKey: key) as? NSNumber)?.intValue else { return nil }
        return Battery.level(percent)
    }

    private func currentSessions() -> [ClaudeStatus] {
        store.current { url, error in log("Skipping unreadable session file \(url.lastPathComponent): \(error)") }
    }

    /// Returns false when sending failed and should be tried again later.
    private func show(_ sessions: [ClaudeStatus]) -> Bool {
        do {
            let images = try StatusScreen.frames(for: sessions)
            let quality = images.count > 1 ? StatusScreen.animationQuality : 0.9
            let frames = try images.map { try TextRenderer.jpegData(of: $0, quality: quality) }
            let image = frames.reduce(Data(), +)
            guard image != lastSentImage else { return true }
            let payload = try MiniTooProtocol.fullScreenPayload(jpegFrames: frames, speedMs: StatusScreen.frameDurationMs)
            let packets = MiniTooProtocol.packets(for: payload)
            let sender = try connectedSender()
            let result = try sender.send(packets)
            guard result.sawRequest || result.sawAck else {
                throw WatchError.notAccepted
            }
            lastSentImage = image
            lastUpdate = Date()
            refusals = 0
            quietUntil = Date().addingTimeInterval(frames.count > 1 ? pauseAfterAnimation : pauseAfterImage)
            connection = .connected(device: sender.device.name ?? "MiniToo")
            updateBattery(of: sender.device)
            log("Showing \(frames.count == 1 ? "" : "\(frames.count) frames, \(payload.count) bytes: ")" + (sessions.isEmpty ? "no sessions" : sessions.map { "\(StatusScreen.title(for: $0.state)) (\($0.project))" }.joined(separator: ", ")))
            return true
        } catch {
            log("Could not update the MiniToo: \(error). Trying again in \(Int(retryDelay)) s.")
            sender?.close()
            sender = nil
            if case WatchError.notAccepted = error { refusals += 1 } else { refusals = 0 }
            connection = .disconnected(reason: refusals >= 2 ? Self.stuckReason : Self.reason(for: error))
            retryAfter = Date().addingTimeInterval(retryDelay)
            return false
        }
    }

    static let stuckReason = "The MiniToo seems stuck on its loading screen. Press its button, or switch it off and on."

    /// A short explanation for the menu bar window; the log keeps the full error.
    static func reason(for error: Error) -> String {
        switch error {
        case BluetoothSender.SendError.noPairedMiniToo, BluetoothSender.SendError.deviceNotFound:
            "No paired MiniToo. Pair it in System Settings → Bluetooth."
        case BluetoothSender.SendError.openFailed:
            "Can't reach the MiniToo. Is it on, nearby and not connected to your phone?"
        case WatchError.notAccepted:
            "The MiniToo didn't accept the image."
        default:
            "\(error)"
        }
    }

    private func connectedSender() throws -> BluetoothSender {
        if let sender { return sender }
        connection = .connecting
        let device = try BluetoothSender.findDevice(address: address)
        log("Connecting to \(device.name ?? "MiniToo") (\(device.addressString ?? "?"))")
        let sender = BluetoothSender(device: device)
        self.sender = sender
        return sender
    }

    enum WatchError: Error, CustomStringConvertible {
        case notAccepted
        var description: String { "the MiniToo did not accept the image" }
    }
}

extension Watcher {
    /// A watcher with fixed content that never connects or reads session files: for screenshots of
    /// the menu bar window in the README.
    static func snapshot(connection: Connection, sessions: [ClaudeStatus], lastUpdate: Date?, batteryPercent: Int? = nil) -> Watcher {
        let watcher = Watcher(store: SessionStore(directory: URL(fileURLWithPath: "/dev/null")), address: nil)
        watcher.connection = connection
        watcher.sessions = sessions
        watcher.lastUpdate = lastUpdate
        watcher.batteryPercent = batteryPercent
        return watcher
    }
}
