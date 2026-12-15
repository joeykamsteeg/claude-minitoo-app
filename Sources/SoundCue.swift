import Foundation

/// Which sound to play when sessions change: one when Claude finishes, one when it needs you.
enum SoundCue: Equatable {
    case done
    case yourTurn

    /// The macOS system sound for the cue.
    var soundName: String {
        switch self {
        case .done: "Glass"
        case .yourTurn: "Ping"
        }
    }

    /// The cue for going from `previous` (state per session id) to `current`, or nil.
    ///
    /// Only sessions that were already known and changed state count, so starting the app or a
    /// burst of file updates without a real change stays quiet. Claude's idle reminder ("waiting for
    /// your input" a while after it finished) turns a done session into a waiting one; that is not new,
    /// so it plays nothing. With several changes at once one sound plays, "your turn" first.
    static func cue(previous: [String: ClaudeStatus.State], current: [ClaudeStatus]) -> SoundCue? {
        var cues: [SoundCue] = []
        for session in current {
            guard let before = previous[session.sessionId], before != session.state else { continue }
            switch session.state {
            case .waiting where before != .done: cues.append(.yourTurn)
            case .done: cues.append(.done)
            default: break
            }
        }
        return cues.contains(.yourTurn) ? .yourTurn : cues.first
    }
}
