import CoreGraphics
import Foundation
import ImageIO

// Run with ./test.sh. Known byte sequences come from captures in the two reference repos.
var failures = 0
func check(_ condition: Bool, _ name: String) {
    print("\(condition ? "PASS" : "FAIL")  \(name)")
    if !condition { failures += 1 }
}
func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined(separator: " ") }

// Packets for a payload of 11937 bytes, as captured from the Android app.
// PROTOCOL.md prints the start packet with checksum "ae 01", but that does not match the formula the
// working reference code uses (and the device's own frames below); the sum of 08..00 is 0x0162.
let captured = Data(repeating: 0xAB, count: 11937)
let packets = MiniTooProtocol.packets(for: captured)
check(hex(packets[0]) == "01 08 00 8b 00 a1 2e 00 00 62 01 02", "start packet matches Android capture layout")
check(hex(packets[1].prefix(11)) == "01 0a 01 8b 01 a1 2e 00 00 00 00", "first chunk header matches Android capture")
check(packets[1].count == 270, "full chunk is 270 bytes (256 bytes of payload)")
check(packets.count == 1 + 47, "11937 bytes split into 47 chunks")
check(packets.last!.count == 11937 % 256 + 14, "only the last chunk is shorter")

// The device's own request and ACK frames follow the same framing and checksum.
check(MiniTooProtocol.frame(command: 0x04, body: Data([0x8B, 0x55, 0x00, 0x01])) == MiniTooProtocol.requestFrame, "framing reproduces the device's request frame")
check(MiniTooProtocol.frame(command: 0x04, body: Data([0xBD, 0x55, 0x13, 0x01, 0x05, 0x00])) == MiniTooProtocol.ackFrame, "framing reproduces the device's ACK frame")
check(hex(MiniTooProtocol.frame(command: 0x8B, body: Data([0x01, 0x02]))) == "01 05 00 8b 01 02 93 00 02", "frame checksum covers length, command and body")

// Full-screen payload: header with cells (8 rows, 10 columns), not pixels; one JPEG per frame.
let fakeJPEG = Data([0xFF, 0xD8, 0xAA, 0xFF, 0xD9])
let payload = try MiniTooProtocol.fullScreenPayload(jpegFrames: [fakeJPEG])
check(hex(payload.prefix(6)) == "23 01 03 e8 08 0a", "payload header: marker 0x23, 1 frame, 1000 ms, 8x10 cells")
check(hex(payload.dropFirst(6).prefix(5)) == "01 00 00 00 05", "frame starts with JPEG flag and big-endian length")
check(payload.suffix(5) == fakeJPEG, "frame ends with the JPEG bytes")
let two = try MiniTooProtocol.fullScreenPayload(jpegFrames: [fakeJPEG, fakeJPEG], speedMs: 500)
check(hex(two.prefix(4)) == "23 02 01 f4" && two.count == 6 + 2 * 10, "two frames at 500 ms")
do {
    _ = try MiniTooProtocol.fullScreenPayload(jpegFrames: [])
    check(false, "an empty frame list is refused")
} catch { check(true, "an empty frame list is refused") }

func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
    var rgba = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return (rgba[0], rgba[1], rgba[2])
}

// The JPEG is a real 160x128 JPEG the device can decode.
let jpeg = try TextRenderer.jpegData(of: StatusScreen.render([]))
check(jpeg.prefix(2) == Data([0xFF, 0xD8]) && jpeg.suffix(2) == Data([0xFF, 0xD9]), "JPEG has start and end markers")
let source = CGImageSourceCreateWithData(jpeg as CFData, nil)
let decoded = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
check(decoded?.width == 160 && decoded?.height == 128, "JPEG decodes back to 160x128")
// SOF0 (FF C0) marks a baseline JPEG; SOF2 (FF C2) would be progressive.
check(jpeg.range(of: Data([0xFF, 0xC0])) != nil && jpeg.range(of: Data([0xFF, 0xC2])) == nil, "JPEG is baseline, not progressive")
check(jpeg.count < 20_000, "JPEG is small enough for a quick transfer (\(jpeg.count) bytes)")

// Claude Code hook events map to what the screen shows.
func status(_ json: String) throws -> ClaudeStatus? {
    try ClaudeStatus.from(hookInput: Data(json.utf8), now: Date(timeIntervalSince1970: 0))
}
let base = #""session_id":"abc","cwd":"/Users/me/Projects/minitoo-app""#
let prompt = try status(#"{"hook_event_name":"UserPromptSubmit",\#(base),"prompt":"hi"}"#)
check(prompt?.state == .working && prompt?.detail == "Thinking" && prompt?.project == "minitoo-app", "prompt → working, project from cwd")
check(try status(#"{"hook_event_name":"PreToolUse",\#(base),"tool_name":"Bash","tool_input":{}}"#)?.detail == "Terminal", "Bash tool → Terminal")
check(ClaudeStatus.toolLabel("mcp__claude-artifacts__publish_version") == "publish version", "MCP tool → readable tool name")
check(ClaudeStatus.toolLabel(nil) == "Working", "missing tool name → Working")
let permission = try status(#"{"hook_event_name":"Notification",\#(base),"message":"Claude needs your permission to use Bash"}"#)
check(permission?.state == .waiting && permission?.detail == "Needs your OK", "permission notification → waiting")
let idle = try status(#"{"hook_event_name":"Notification",\#(base),"message":"Claude is waiting for your input"}"#)
check(idle?.state == .waiting && idle?.detail == "Waiting for you", "idle notification → waiting for input")
check(try status(#"{"hook_event_name":"Stop",\#(base)}"#)?.state == .done, "stop → done")
check(try status(#"{"hook_event_name":"SessionStart",\#(base),"source":"startup"}"#)?.state == .ready, "session start → ready")
check(try status(#"{"hook_event_name":"SessionEnd",\#(base),"reason":"exit"}"#)?.state == .ended, "session end → ended")
check(try status(#"{"hook_event_name":"PostToolUse",\#(base)}"#) == nil, "post-tool event leaves the screen alone")
do {
    _ = try status("not json")
    check(false, "invalid hook input is reported")
} catch { check(true, "invalid hook input is reported") }

// The project is the repository's name, also from a subfolder or a git worktree.
let repoRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let repo = repoRoot.appendingPathComponent("weather-app")
let worktree = repo.appendingPathComponent(".claude/worktrees/upbeat-lovelace-c6c527")
try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git/worktrees/upbeat-lovelace-c6c527"), withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: worktree.appendingPathComponent("src/app"), withIntermediateDirectories: true)
try "gitdir: \(repo.path)/.git/worktrees/upbeat-lovelace-c6c527\n".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
check(ClaudeStatus.projectName(forDirectory: repo.path) == "weather-app", "repository root → its name")
try FileManager.default.createDirectory(at: repo.appendingPathComponent("assignments/backend"), withIntermediateDirectories: true)
check(ClaudeStatus.projectName(forDirectory: repo.appendingPathComponent("assignments/backend").path) == "weather-app", "subfolder → repository name")
check(ClaudeStatus.projectName(forDirectory: worktree.path) == "weather-app", "worktree → main repository name")
check(ClaudeStatus.projectName(forDirectory: worktree.appendingPathComponent("src/app").path) == "weather-app", "subfolder of a worktree → main repository name")
let submodule = repoRoot.appendingPathComponent("lib")
try FileManager.default.createDirectory(at: submodule, withIntermediateDirectories: true)
try "gitdir: ../.git/modules/lib\n".write(to: submodule.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
check(ClaudeStatus.projectName(forDirectory: submodule.path) == "lib", "other .git file → its own folder name")
let plain = repoRoot.appendingPathComponent("notes")
try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
check(ClaudeStatus.projectName(forDirectory: plain.path) == "notes", "outside git → the folder's own name")
try? FileManager.default.removeItem(at: repoRoot)

// The session name comes from the newest title in the transcript.
let transcriptURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
try """
{"type":"user","message":{"content":"hi"}}
{"type":"custom-title","customTitle":"Old name","sessionId":"abc"}
{"type":"assistant","message":{"content":"a summary of nothing"}}
{"type":"custom-title","customTitle":"Status screen","sessionId":"abc"}
{"type":"assistant","message":{"content":"done"}}
""".write(to: transcriptURL, atomically: true, encoding: .utf8)
let named = try status(#"{"hook_event_name":"Stop",\#(base),"transcript_path":"\#(transcriptURL.path)"}"#)
check(named?.sessionName == "Status screen", "session name is the newest custom title in the transcript")
try #"{"type":"summary","summary":"Fix login bug","leafUuid":"x"}"#.write(to: transcriptURL, atomically: true, encoding: .utf8)
check(ClaudeStatus.sessionTitle(transcriptAt: transcriptURL.path) == "Fix login bug", "summary is used when there is no custom title")
try? FileManager.default.removeItem(at: transcriptURL)
check(ClaudeStatus.sessionTitle(transcriptAt: "/nonexistent/transcript.jsonl") == nil, "missing transcript → no session name")
check(prompt?.sessionName == nil, "no transcript path → no session name")

// Each session has its own file; the list puts the most urgent first.
let storeDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let store = SessionStore(directory: storeDirectory)
check(store.current().isEmpty, "no session files → no sessions")
func session(_ id: String, _ state: ClaudeStatus.State, minutesAgo: Double) -> ClaudeStatus {
    ClaudeStatus(state: state, project: "project-\(id)", detail: "", sessionId: id,
                 updatedAt: Date().addingTimeInterval(-minutesAgo * 60), sessionName: "Session \(id)")
}
try store.write(session("a", .done, minutesAgo: 1))
try store.write(session("b", .working, minutesAgo: 5))
try store.write(session("c", .waiting, minutesAgo: 30))
try store.write(session("d", .working, minutesAgo: 2))
try store.write(session("old", .waiting, minutesAgo: 9 * 60))
check(store.current().map(\.sessionId) == ["c", "d", "b", "a"], "sessions sorted: waiting, then working (newest first), then done; stale left out")
try store.write(session("b", .done, minutesAgo: 0))
check(store.current().map(\.sessionId) == ["c", "d", "b", "a"], "a session's new status replaces its old one")
try store.write(session("d", .ended, minutesAgo: 0))
check(store.current().map(\.sessionId) == ["c", "b", "a"], "a closed session disappears")
try store.write(session("../../etc/x", .ready, minutesAgo: 0))
check(FileManager.default.fileExists(atPath: storeDirectory.appendingPathComponent("etcx.json").path), "session ids can't escape the directory")
var reported = 0
try Data("not json".utf8).write(to: storeDirectory.appendingPathComponent("broken.json"))
check(store.current { _, _ in reported += 1 }.count == 4 && reported == 1, "unreadable session file is reported and skipped")
try store.remove(sessionId: "c")
check(!store.current().map(\.sessionId).contains("c"), "a removed session leaves the screen")
try store.remove(sessionId: "not-there")
check(true, "removing a session that is already gone is fine")
try store.removeAll()
check(store.current().isEmpty && store.signature().isEmpty, "clearing removes every session")
try? FileManager.default.removeItem(at: storeDirectory)

// Three bars: up to three sessions, more than three puts a count in the last bar.
let sessions = (1...5).map { session("\($0)", .working, minutesAgo: Double($0)) }
check(StatusScreen.bars(for: []) == [.session(.noSession), .empty, .empty], "no sessions → one Off bar")
check(StatusScreen.bars(for: Array(sessions.prefix(1))) == [.session(sessions[0]), .empty, .empty], "one session → one bar, two empty")
check(StatusScreen.bars(for: Array(sessions.prefix(3))) == sessions.prefix(3).map(StatusScreen.Bar.session), "three sessions fill the screen")
check(StatusScreen.bars(for: sessions) == [.session(sessions[0]), .session(sessions[1]), .more(3)], "five sessions → two bars and +3 more")

// Every state renders its bar in its own color, with the bars below it empty.
var cornerColors: [(r: UInt8, g: UInt8, b: UInt8)] = []
for state in [ClaudeStatus.State.working, .waiting, .done, .ready, .ended] {
    var sample = session("x", state, minutesAgo: 0)
    sample.project = "minitoo-app-with-a-very-long-project-name"
    sample.sessionName = "A session name that is far too long to fit"
    let screen = try StatusScreen.render([sample])
    check(screen.width == 160 && screen.height == 128, "\(state) screen is 160x128")
    cornerColors.append(pixel(screen, 0, 0))
    let bottom = pixel(screen, 0, 127)
    check(bottom.r < 40 && bottom.g < 40 && bottom.b < 40, "\(state) screen leaves the lower bars empty")
}
let distinct = cornerColors.indices.allSatisfy { i in
    cornerColors.indices.allSatisfy { j in
        i == j || abs(Int(cornerColors[i].r) - Int(cornerColors[j].r)) + abs(Int(cornerColors[i].g) - Int(cornerColors[j].g))
            + abs(Int(cornerColors[i].b) - Int(cornerColors[j].b)) > 60
    }
}
check(distinct, "each state has a clearly different bar color")
// Your turn, Working and Done get a white icon on the right instead of the state text.
for state in [ClaudeStatus.State.waiting, .done] {
    check(StatusScreen.icon(for: state) != nil, "\(state) has an icon (\(StatusScreen.symbolName(for: state) ?? "none"))")
}
/// The bounds of everything drawn on the right of a bar: pixels that clearly differ from the bar's color.
func inkBox(_ image: CGImage, row: Int) -> (width: Int, height: Int) {
    let top = row * 43, ys = (top..<top + 42), xs = (130..<160)
    let bar = pixel(image, 2, top + 2)
    let ink = ys.flatMap { y in xs.compactMap { x -> (Int, Int)? in
        let p = pixel(image, x, y)
        let difference = abs(Int(p.r) - Int(bar.r)) + abs(Int(p.g) - Int(bar.g)) + abs(Int(p.b) - Int(bar.b))
        return difference > 60 ? (x, y) : nil
    } }
    guard let minX = ink.map(\.0).min(), let maxX = ink.map(\.0).max(), let minY = ink.map(\.1).min(), let maxY = ink.map(\.1).max() else { return (0, 0) }
    return (maxX - minX + 1, maxY - minY + 1)
}
let iconScreen = try StatusScreen.render([session("1", .waiting, minutesAgo: 0), session("2", .working, minutesAgo: 0), session("3", .done, minutesAgo: 0)])
let iconSizes = (0..<3).map { inkBox(iconScreen, row: $0) }
check(iconSizes.allSatisfy { max($0.width, $0.height) >= 13 && max($0.width, $0.height) <= 17 }, "all icons are about the same size: \(iconSizes)")
check(StatusScreen.icon(for: .ready) == nil && StatusScreen.icon(for: .ended) == nil, "ready and off have no icon")
check(StatusScreen.icon(for: .working) == nil, "working has no symbol: it gets the loading spinner")

// A working session makes the screen an animation of the spinner; without one it is a single image.
let workingFrames = try StatusScreen.frames(for: [session("1", .working, minutesAgo: 0), session("2", .done, minutesAgo: 0)])
check(workingFrames.count == StatusScreen.spinnerFrames, "a working session → \(StatusScreen.spinnerFrames) animation frames")
let frameData = try workingFrames.map { try TextRenderer.jpegData(of: $0, quality: StatusScreen.animationQuality) }
check(Set(frameData).count == frameData.count, "every animation frame is different")
check(try StatusScreen.frames(for: [session("1", .done, minutesAgo: 0), session("2", .waiting, minutesAgo: 0)]).count == 1, "no working session → one image")
check(try StatusScreen.frames(for: (1...5).map { session("\($0)", $0 == 5 ? .working : .done, minutesAgo: Double($0)) }).count == 1, "a working session that doesn't fit on the screen doesn't animate it")
check(Spinner.spokes(frame: 3).max { $0.opacity < $1.opacity }?.angle == Spinner.spokes(frame: 0)[3].angle, "the brightest spoke moves one step per frame")
let animated = try MiniTooProtocol.fullScreenPayload(jpegFrames: frameData, speedMs: StatusScreen.frameDurationMs)
check(animated[1] == UInt8(StatusScreen.spinnerFrames) && animated.count < 25_000, "the animation is small, so the MiniToo's own loading screen is short (\(animated.count) bytes)")

let plainBar = try StatusScreen.render([session("i", .ready, minutesAgo: 0)])
let iconBar = try StatusScreen.render([session("i", .done, minutesAgo: 0)])
func whitePixels(_ image: CGImage, x: ClosedRange<Int>) -> Int {
    x.reduce(0) { sum, px in sum + (0..<42).filter { py in let p = pixel(image, px, py); return p.r > 200 && p.g > 200 && p.b > 200 }.count }
}
check(whitePixels(iconBar, x: 125...152) > whitePixels(plainBar, x: 125...152), "the Done icon is drawn on the right, and Ready has no text there")

let mixed = [session("1", .waiting, minutesAgo: 0), session("2", .working, minutesAgo: 0), session("3", .done, minutesAgo: 0)]
let threeScreen = try StatusScreen.render(mixed)
let bands = [pixel(threeScreen, 0, 20), pixel(threeScreen, 0, 63), pixel(threeScreen, 0, 107)]
check(bands[0].r > bands[0].g + 80 && bands[2].g > bands[2].r, "three sessions draw three bars in their own colors")
try TextRenderer.writePNG(threeScreen, to: URL(fileURLWithPath: "build/status-three.png"))
try TextRenderer.writePNG(try StatusScreen.render(sessions), to: URL(fileURLWithPath: "build/status-more.png"))
try TextRenderer.writePNG(try StatusScreen.render([sessions[0]]), to: URL(fileURLWithPath: "build/status-one.png"))

// Sounds: one when a known session finishes, one when it needs you; nothing for new or unchanged sessions.
func states(_ pairs: [(String, ClaudeStatus.State)]) -> [String: ClaudeStatus.State] { Dictionary(uniqueKeysWithValues: pairs) }
check(SoundCue.cue(previous: states([("a", .working)]), current: [session("a", .done, minutesAgo: 0)]) == .done, "working → done plays the done sound")
check(SoundCue.cue(previous: states([("a", .working)]), current: [session("a", .waiting, minutesAgo: 0)]) == .yourTurn, "working → waiting plays the your-turn sound")
check(SoundCue.cue(previous: states([("a", .done)]), current: [session("a", .waiting, minutesAgo: 0)]) == nil, "the idle reminder after done stays quiet")
check(SoundCue.cue(previous: [:], current: [session("a", .done, minutesAgo: 0)]) == nil, "a session seen for the first time stays quiet")
check(SoundCue.cue(previous: states([("a", .done)]), current: [session("a", .done, minutesAgo: 0)]) == nil, "no change, no sound")
check(SoundCue.cue(previous: states([("a", .ready)]), current: [session("a", .working, minutesAgo: 0)]) == nil, "starting to work stays quiet")
check(SoundCue.cue(previous: states([("a", .working), ("b", .working)]), current: [session("a", .done, minutesAgo: 0), session("b", .waiting, minutesAgo: 0)]) == .yourTurn, "several changes → one sound, your turn first")

// Battery: macOS gives 0 when it doesn't know; the icon follows the level like the Bluetooth menu.
check(Battery.level(0) == nil && Battery.level(101) == nil && Battery.level(-1) == nil, "an unknown or impossible battery level shows nothing")
check(Battery.level(1) == 1 && Battery.level(100) == 100, "a real battery level is kept")
check(Battery.symbol(for: 100) == "battery.100" && Battery.symbol(for: 50) == "battery.50" && Battery.symbol(for: 5) == "battery.0", "the battery icon follows the level")
check(Battery.isLow(20) && !Battery.isLow(21), "20% and below counts as low")

// The hook installer adds one hook per event, keeps other tools' hooks, and removes only its own.
let hookDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let settingsURL = hookDir.appendingPathComponent(".claude/settings.json")
let installer = HookInstaller(settingsURL: settingsURL, executablePath: "/Users/me/Applications/claude-minitoo.app/Contents/MacOS/claude-minitoo")
check(installer.command == "/Users/me/Applications/claude-minitoo.app/Contents/MacOS/claude-minitoo hook", "hook command is the app's program with hook")
check(HookInstaller(settingsURL: settingsURL, executablePath: "/Apps/My Apps/claude-minitoo").command == "'/Apps/My Apps/claude-minitoo' hook", "a path with spaces is quoted")
check(try installer.state() == .notInstalled, "no settings file → not installed")
try installer.install()
check(try installer.state() == .installed, "install on a missing settings file")
try FileManager.default.removeItem(at: settingsURL)
let otherHook: [String: Any] = ["matcher": ".*", "hooks": [["type": "command", "command": "other-tool notify"]]]
let original: [String: Any] = [
    "theme": "dark",
    "hooks": [
        "Stop": [otherHook],
        "PostToolUse": [["matcher": "Edit", "hooks": [["type": "command", "command": "formatter"]]]],
        "Notification": [["hooks": [["type": "command", "command": "'/Users/me/Applications/MiniToo Hello.app/Contents/MacOS/minitoo-hello' hook"]]]],
    ],
]
try JSONSerialization.data(withJSONObject: original).write(to: settingsURL)
check(try installer.state() == .outdated, "a hook of the old app → outdated")
try installer.install()
try installer.install()
func savedSettings() throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as! [String: Any] }
var saved = try savedSettings()
var savedHooks = saved["hooks"] as! [String: Any]
func hookCommands(_ event: String) -> [String] {
    (savedHooks[event] as? [[String: Any]] ?? []).flatMap { ($0["hooks"] as! [[String: Any]]).map { $0["command"] as! String } }
}
check(try installer.state() == .installed, "install → installed")
check(HookInstaller.events.allSatisfy { hookCommands($0).filter(HookInstaller.isOurs) == [installer.command] }, "installing twice leaves one hook per event, and the old app's hook is replaced")
check(hookCommands("Stop").contains("other-tool notify") && hookCommands("PostToolUse") == ["formatter"] && saved["theme"] as? String == "dark", "other hooks and settings stay")
check((savedHooks["PreToolUse"] as! [[String: Any]]).last?["matcher"] as? String == ".*" && (savedHooks["SessionStart"] as! [[String: Any]]).last?["matcher"] == nil, "matcher only for tool and notification events")
check(FileManager.default.fileExists(atPath: settingsURL.path + ".claude-minitoo-backup"), "the previous settings are backed up")
try installer.uninstall()
saved = try savedSettings()
savedHooks = saved["hooks"] as! [String: Any]
check(try installer.state() == .notInstalled, "uninstall → not installed")
check(hookCommands("Stop") == ["other-tool notify"] && hookCommands("PostToolUse") == ["formatter"] && savedHooks["SessionStart"] == nil, "uninstall removes only claude-minitoo hooks")
try Data("[1, 2]".utf8).write(to: settingsURL)
do {
    try installer.install()
    check(false, "settings that aren't a JSON object are left alone")
} catch { check(try Data(contentsOf: settingsURL) == Data("[1, 2]".utf8), "settings that aren't a JSON object are left alone") }
try? FileManager.default.removeItem(at: hookDir)

print(failures == 0 ? "\nAll tests passed." : "\n\(failures) test(s) failed.")
exit(failures == 0 ? 0 : 1)
