// Renders the menu bar window with example sessions for the README. Run ./screenshot.sh.
import AppKit
import SwiftUI
let app = NSApplication.shared
app.appearance = NSAppearance(named: .darkAqua)
let now = Calendar.current.date(bySettingHour: 14, minute: 32, second: 0, of: Date())!
let sessions = [
    ClaudeStatus(state: .waiting, project: "minitoo-app", detail: "", sessionId: "1", updatedAt: now, sessionName: "Status screen"),
    ClaudeStatus(state: .working, project: "weather-app", detail: "", sessionId: "2", updatedAt: now, sessionName: "Add hourly forecast"),
    ClaudeStatus(state: .done, project: "docs-site", detail: "", sessionId: "3", updatedAt: now, sessionName: "Update README"),
]
let watcher = Watcher.snapshot(connection: .connected(device: "Divoom MiniToo-Audio"), sessions: sessions, lastUpdate: now, batteryPercent: 80)
// Hooks installed in a throwaway settings file, so the switch shows as on.
let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let installer = HookInstaller(settingsURL: home.appendingPathComponent("settings.json"), executablePath: "/Applications/claude-minitoo.app/Contents/MacOS/claude-minitoo")
try! installer.install()
let panel = MenuPanel(content: MenuView(watcher: watcher, hooks: HookModel(installer: installer)))
panel.show(below: NSRect(x: 1700, y: 1410, width: 30, height: 30))
RunLoop.current.run(until: Date().addingTimeInterval(0.5))
let view = panel.contentView!
let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
view.cacheDisplay(in: view.bounds, to: rep)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
try? FileManager.default.removeItem(at: home)
exit(0)
