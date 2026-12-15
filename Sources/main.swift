import Foundation

let usage = """
Usage: claude-minitoo [watch] [--address XX:XX:XX:XX:XX:XX]
       claude-minitoo hook < hook-event.json

Shows your Claude Code sessions on a Divoom MiniToo over Bluetooth.

watch  Keeps the MiniToo in sync with your sessions (the default).
hook   For Claude Code hooks: reads the event on stdin and saves that session's status.

Options:
  --address XX:XX:XX:XX:XX:XX   Bluetooth address (default: first paired MiniToo)
  -h, --help                    Show this help
"""

/// The Bluetooth address from the watcher's options, if one was given.
func parseAddress(_ arguments: [String]) -> String? {
    var address: String?
    var iterator = arguments.makeIterator()
    while let argument = iterator.next() {
        switch argument {
        case "-h", "--help":
            print(usage)
            exit(0)
        case "--address":
            guard let value = iterator.next() else {
                log("--address needs a value\n\n\(usage)")
                exit(64)
            }
            address = value
        default:
            log("Unknown argument: \(argument)\n\n\(usage)")
            exit(64)
        }
    }
    return address
}

/// Claude Code hook: must be quick and must never block Claude, so it always exits 0.
func runHook() -> Never {
    do {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let status = try ClaudeStatus.from(hookInput: input) {
            try SessionStore.standard.write(status)
        }
    } catch {
        log("claude-minitoo hook: \(error)")
    }
    exit(0)
}

var arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "hook":
    runHook()
case "watch":
    arguments.removeFirst()
    Watcher(address: parseAddress(arguments)).run()
default:
    // Opening the app without arguments (a double-click) starts the watcher too.
    Watcher(address: parseAddress(arguments)).run()
}
