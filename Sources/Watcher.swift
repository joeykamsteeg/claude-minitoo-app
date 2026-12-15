import IOBluetooth
import Combine
import Foundation

/// Keeps the MiniToo in sync with the session files that the Claude Code hooks write, and publishes
/// what it is doing for the menu bar window. Reconnects when the MiniToo goes away and comes back.
/// Runs on the main run loop; the Bluetooth transfers run on their own thread, so the menu bar
/// window keeps responding while the MiniToo takes its time.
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
    /// How loud the sounds play, from 0 to 1. Remembered between launches.
    @Published var soundVolume = UserDefaults.standard.object(forKey: "soundVolume") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(soundVolume, forKey: "soundVolume") }
    }
    /// The state of each session the last time the files were read, to notice changes for the sounds.
    private var knownStates: [String: ClaudeStatus.State] = [:]

    private let store: SessionStore
    private let address: String?
    private var sender: BluetoothSender?
    /// Created on first use, so snapshot watchers for screenshots don't start a thread.
    private lazy var bluetooth = BluetoothThread()
    /// A transfer is running on the Bluetooth thread; the sender is only touched there until it's done.
    private var isSending = false
    /// Send the screen even when it looks the same as the last one sent.
    private var forceSend = false
    /// A sound waiting for the screen to be sent first. Playing it on the MiniToo starts an audio stream
    /// to it, and that can break a transfer that runs at the same time.
    private var pendingCue: SoundCue?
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
    /// Pause after a sound, on top of its length: macOS keeps the audio stream to the MiniToo open for a moment.
    private let pauseAfterSound: TimeInterval = 2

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
        forceSend = true
        retryAfter = .distantPast
        pendingSince = .distantPast
    }

    /// Plays the Done sound at the current volume, so you hear what the slider set. Like the other
    /// sounds it waits for a running transfer to finish.
    func previewSound() {
        pendingCue = .done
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
        guard !isSending else { return }
        checkLink()
        playPendingCue()
        let settled = pendingSince.map { Date().timeIntervalSince($0) >= settleTime } ?? (lastSentImage == nil)
        guard settled, Date() >= retryAfter, Date() >= quietUntil else { return }
        sessions = currentSessions()
        show(sessions)
    }

    /// Remembers the sound for when a session finishes or needs you. It plays once the new screen is on
    /// the MiniToo, so the sound and the transfer don't share the Bluetooth link at the same time.
    private func announceChanges() {
        let latest = currentSessions()
        if soundsEnabled, let cue = SoundCue.cue(previous: knownStates, current: latest) {
            pendingCue = cue
        }
        knownStates = Self.states(of: latest)
    }

    /// Plays the waiting sound once the screen is sent, or right away when it can't be sent for now.
    private func playPendingCue() {
        guard let cue = pendingCue, pendingSince == nil || Date() < retryAfter else { return }
        pendingCue = nil
        guard soundsEnabled else { return }
        log("Playing the \(cue.soundName) sound")
        if let duration = SoundPlayer.play(cue, volume: soundVolume) {
            quietUntil = max(quietUntil, Date().addingTimeInterval(duration + pauseAfterSound))
        }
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
        bluetooth.perform { sender.close() }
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

    /// Starts sending the screen on the Bluetooth thread; `finish` handles the outcome on the main thread.
    private func show(_ sessions: [ClaudeStatus]) {
        let started = pendingSince
        let frames: [Data], image: Data, packets: [Data], payloadSize: Int, sender: BluetoothSender
        do {
            let images = try StatusScreen.frames(for: sessions)
            frames = try images.map { try TextRenderer.jpegData(of: $0, quality: 0.9) }
            image = frames.reduce(Data(), +)
            guard image != lastSentImage || forceSend else {
                pendingSince = nil
                return
            }
            let payload = try MiniTooProtocol.fullScreenPayload(jpegFrames: frames, speedMs: StatusScreen.frameDurationMs)
            payloadSize = payload.count
            packets = MiniTooProtocol.packets(for: payload)
            sender = try connectedSender()
        } catch {
            failed(error)
            return
        }
        forceSend = false
        isSending = true
        bluetooth.perform { [weak self] in
            let outcome = Result { try sender.send(packets) }
            if case .failure = outcome { sender.close() }
            DispatchQueue.main.async {
                self?.finish(outcome, sender: sender, image: image, frameCount: frames.count, payloadSize: payloadSize, sessions: sessions, started: started)
            }
        }
    }

    private func finish(_ outcome: Result<BluetoothSender.Result, Error>, sender: BluetoothSender, image: Data, frameCount: Int, payloadSize: Int, sessions: [ClaudeStatus], started: Date?) {
        isSending = false
        switch outcome {
        case .success:
            lastSentImage = image
            lastUpdate = Date()
            refusals = 0
            // Something changed while sending: leave it pending, so the next tick sends that too.
            if pendingSince == started { pendingSince = nil }
            quietUntil = Date().addingTimeInterval(frameCount > 1 ? pauseAfterAnimation : pauseAfterImage)
            connection = .connected(device: sender.device.name ?? "MiniToo")
            updateBattery(of: sender.device)
            log("Showing \(frameCount == 1 ? "" : "\(frameCount) frames, \(payloadSize) bytes: ")" + (sessions.isEmpty ? "no sessions" : sessions.map { "\(StatusScreen.title(for: $0.state)) (\($0.project))" }.joined(separator: ", ")))
        case let .failure(error):
            failed(error)
        }
    }

    /// Drops the connection and tries again after `retryDelay`.
    private func failed(_ error: Error) {
        log("Could not update the MiniToo: \(error). Trying again in \(Int(retryDelay)) s.")
        if let sender { bluetooth.perform { sender.close() } }
        sender = nil
        if case BluetoothSender.SendError.noRequest = error { refusals += 1 } else { refusals = 0 }
        connection = .disconnected(reason: refusals >= 2 ? Self.stuckReason : Self.reason(for: error))
        retryAfter = Date().addingTimeInterval(retryDelay)
    }

    static let stuckReason = "The MiniToo seems stuck on its loading screen. Press its button, or switch it off and on."

    /// A short explanation for the menu bar window; the log keeps the full error.
    static func reason(for error: Error) -> String {
        switch error {
        case BluetoothSender.SendError.noPairedMiniToo, BluetoothSender.SendError.deviceNotFound:
            "No paired MiniToo. Pair it in System Settings → Bluetooth."
        case BluetoothSender.SendError.openFailed:
            "Can't reach the MiniToo. Is it on, nearby and not connected to your phone?"
        case BluetoothSender.SendError.noRequest:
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
