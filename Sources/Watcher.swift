import Foundation

/// Keeps the MiniToo in sync with the session files that the Claude Code hooks write.
/// Runs until stopped; reconnects when the MiniToo goes away and comes back.
final class Watcher {
    private let store: SessionStore
    private let address: String?
    private var sender: BluetoothSender?
    private var lastSentImage: Data?
    private var retryAfter = Date.distantPast

    /// Wait until the status has been quiet this long, so a burst of tool calls sends one image.
    private let settleTime: TimeInterval = 0.4
    private let pollInterval: TimeInterval = 0.25
    private let retryDelay: TimeInterval = 10
    /// Redraw now and then even without changes, so sessions that went stale drop off the screen.
    private let refreshInterval: TimeInterval = 60

    init(store: SessionStore = .standard, address: String?) {
        self.store = store
        self.address = address
    }

    func run() -> Never {
        log("Watching \(store.directory.path)")
        var pendingSince: Date?
        var lastSignature: [String]?
        var lastRefresh = Date()
        while true {
            // Running the run loop also delivers the Bluetooth callbacks.
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))

            let signature = store.signature()
            if signature != lastSignature || Date().timeIntervalSince(lastRefresh) >= refreshInterval {
                lastSignature = signature
                lastRefresh = Date()
                pendingSince = Date()
            }
            let settled = pendingSince.map { Date().timeIntervalSince($0) >= settleTime } ?? (lastSentImage == nil)
            guard settled, Date() >= retryAfter else { continue }
            if show(currentSessions()) { pendingSince = nil }
        }
    }

    private func currentSessions() -> [ClaudeStatus] {
        store.current { url, error in log("Skipping unreadable session file \(url.lastPathComponent): \(error)") }
    }

    /// Returns false when sending failed and should be tried again later.
    private func show(_ sessions: [ClaudeStatus]) -> Bool {
        do {
            let image = try TextRenderer.jpegData(of: StatusScreen.render(sessions))
            guard image != lastSentImage else { return true }
            let packets = MiniTooProtocol.packets(for: try MiniTooProtocol.fullScreenPayload(jpegFrames: [image]))
            let sender = try connectedSender()
            let result = try sender.send(packets)
            guard result.sawRequest || result.sawAck else {
                throw WatchError.notAccepted
            }
            lastSentImage = image
            log("Showing " + (sessions.isEmpty ? "no sessions" : sessions.map { "\(StatusScreen.title(for: $0.state)) (\($0.project))" }.joined(separator: ", ")))
            return true
        } catch {
            log("Could not update the MiniToo: \(error). Trying again in \(Int(retryDelay)) s.")
            sender?.close()
            sender = nil
            retryAfter = Date().addingTimeInterval(retryDelay)
            return false
        }
    }

    private func connectedSender() throws -> BluetoothSender {
        if let sender { return sender }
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
