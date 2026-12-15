/// The MiniToo's battery level as macOS reports it, and how the menu bar window shows it.
enum Battery {
    /// The level in percent, or nil: macOS gives 0 when it doesn't know, and anything outside 1...100 isn't a real level.
    static func level(_ reported: Int) -> Int? {
        (1...100).contains(reported) ? reported : nil
    }

    /// The SF Symbol for a level, like the battery icons in macOS's Bluetooth menu.
    static func symbol(for percent: Int) -> String {
        switch percent {
        case 88...: "battery.100"
        case 63..<88: "battery.75"
        case 38..<63: "battery.50"
        case 13..<38: "battery.25"
        default: "battery.0"
        }
    }

    /// Low enough to show in red.
    static func isLow(_ percent: Int) -> Bool { percent <= 20 }
}
