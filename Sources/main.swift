import Foundation

let usage = """
Usage: minitoo-hello [options] [text]
       minitoo-hello watch [--address XX:XX:XX:XX:XX:XX]
       minitoo-hello hook < hook-event.json

Shows text on a Divoom MiniToo over Bluetooth. Default text: "Hallo World".
Use "|" to split lines yourself, e.g. "Hallo|World".

watch  Keeps showing the status of your latest Claude Code session.
hook   For Claude Code hooks: reads the event on stdin and updates that status.

Options:
  --address XX:XX:XX:XX:XX:XX   Bluetooth address (default: first paired MiniToo)
  --dry-run                     Build the image and packets, but do not send
  --preview FILE.png            Save what will appear on the screen
  -h, --help                    Show this help
"""

struct Options {
    var text = "Hallo World"
    var address: String?
    var dryRun = false
    var previewPath: String?
}

func parseOptions(_ arguments: [String]) -> Options {
    var options = Options()
    var words: [String] = []
    var iterator = arguments.makeIterator()
    while let argument = iterator.next() {
        switch argument {
        case "-h", "--help":
            print(usage)
            exit(0)
        case "--dry-run":
            options.dryRun = true
        case "--address", "--preview":
            guard let value = iterator.next() else {
                log("\(argument) needs a value\n\n\(usage)")
                exit(64)
            }
            if argument == "--address" { options.address = value } else { options.previewPath = value }
        default:
            words.append(argument)
        }
    }
    if !words.isEmpty { options.text = words.joined(separator: " ") }
    return options
}

/// "Hallo World" becomes two lines so the words can be large on the 160x128 screen.
func lines(for text: String) -> [String] {
    text.contains("|") ? text.components(separatedBy: "|") : text.split(separator: " ").map(String.init)
}

/// Claude Code hook: must be quick and must never block Claude, so it always exits 0.
func runHook() -> Never {
    do {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let status = try ClaudeStatus.from(hookInput: input) {
            try SessionStore.standard.write(status)
        }
    } catch {
        log("minitoo-hello hook: \(error)")
    }
    exit(0)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "hook":
    runHook()
case "watch":
    Watcher(address: parseOptions(Array(arguments.dropFirst())).address).run()
default:
    break
}

let options = parseOptions(arguments)
do {
    let image = try TextRenderer().render(lines: lines(for: options.text))
    if let previewPath = options.previewPath {
        try TextRenderer.writePNG(image, to: URL(fileURLWithPath: previewPath))
        log("Preview saved to \(previewPath)")
    }
    let payload = try MiniTooProtocol.fullScreenPayload(jpegFrames: [try TextRenderer.jpegData(of: image)])
    let packets = MiniTooProtocol.packets(for: payload)

    if options.dryRun {
        log("Dry run: \(packets.count) packets, \(packets.reduce(0) { $0 + $1.count }) bytes. Nothing sent.")
        exit(0)
    }

    let device = try BluetoothSender.findDevice(address: options.address)
    log("Sending \"\(options.text)\" to \(device.name ?? "MiniToo") (\(device.addressString ?? "?"))…")
    let sender = BluetoothSender(device: device)
    defer { sender.close() }
    let result = try sender.send(packets)
    if result.sawAck {
        log("Done: the MiniToo confirmed \(result.packets) packets.")
    } else if result.sawRequest {
        // On the full-screen path the device asks for the chunks but may not send a final ACK.
        log("Done: the MiniToo accepted the transfer of \(result.packets) packets.")
    } else {
        log("Sent \(result.packets) packets, but the MiniToo did not confirm. Check the screen; it often updates anyway.")
        exit(2)
    }
} catch {
    log("Error: \(error)")
    exit(1)
}
