import AppKit
import CoreGraphics
import CoreText
import Foundation

/// The MiniToo screen for Claude Code: a list of three equal bars, one per session, most urgent
/// first. Each bar is in its state color, with the project and session name on the left and the
/// state on the right. Bars without a session stay dark; with more than three sessions the last
/// bar counts the ones that don't fit.
enum StatusScreen {
    /// Bar heights from top to bottom: 3 bars and 2 one-pixel gaps fill the 128-pixel screen.
    static let barHeights: [CGFloat] = [42, 42, 42]
    static let gap: CGFloat = 1
    static let emptyBar = CGColor(red: 0.086, green: 0.086, blue: 0.102, alpha: 1)  // #16161A
    static let moreBar = CGColor(red: 0.165, green: 0.165, blue: 0.188, alpha: 1)  // #2A2A30

    private static let padding: CGFloat = 8
    private static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    private static let faded = CGColor(red: 1, green: 1, blue: 1, alpha: 0.8)

    enum Bar: Equatable {
        case session(ClaudeStatus)
        case more(Int)
        case empty
    }

    /// What each bar shows for these sessions (already in screen order).
    static func bars(for sessions: [ClaudeStatus]) -> [Bar] {
        let count = barHeights.count
        var bars: [Bar]
        if sessions.isEmpty {
            bars = [.session(.noSession)]
        } else if sessions.count > count {
            bars = sessions.prefix(count - 1).map(Bar.session) + [.more(sessions.count - (count - 1))]
        } else {
            bars = sessions.map(Bar.session)
        }
        return bars + Array(repeating: .empty, count: count - bars.count)
    }

    /// Frames of the loading animation for a working session; 4 steps of 90° make a seamless loop.
    /// Few frames on purpose: the MiniToo shows its own loading screen for as long as a transfer takes.
    static let spinnerFrames = 4
    /// How long the MiniToo shows each frame.
    static let frameDurationMs: UInt16 = 200
    /// JPEG quality for animation frames: lower than for a single image, so the transfer is shorter.
    static let animationQuality = 0.6

    /// The images to send: an animation when a working session is on the screen, else one image.
    static func frames(for sessions: [ClaudeStatus]) throws -> [CGImage] {
        let animated = bars(for: sessions).contains { if case let .session(status) = $0 { status.state == .working } else { false } }
        return try (0 ..< (animated ? spinnerFrames : 1)).map { try render(sessions, frame: $0) }
    }

    /// `frame` is the step of the loading animation, from 0 to `spinnerFrames` - 1.
    static func render(_ sessions: [ClaudeStatus], frame: Int = 0) throws -> CGImage {
        let context = try TextRenderer.makeContext()
        let width = CGFloat(MiniTooProtocol.screenWidth)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: CGFloat(MiniTooProtocol.screenHeight)))

        var top = CGFloat(MiniTooProtocol.screenHeight)
        for (bar, barHeight) in zip(bars(for: sessions), barHeights) {
            let rect = CGRect(x: 0, y: top - barHeight, width: width, height: barHeight)
            switch bar {
            case let .session(status):
                context.setFillColor(background(for: status.state))
                context.fill(rect)
                drawSession(status, in: rect, frame: frame, context: context)
            case let .more(count):
                context.setFillColor(moreBar)
                context.fill(rect)
                let text = line("+\(count) more sessions", bold: true, size: 11, color: white, maxWidth: width - 2 * padding)
                context.textPosition = CGPoint(x: rect.minX + padding, y: rect.midY - (text.ascent - text.descent) / 2)
                CTLineDraw(text.ctLine, context)
            case .empty:
                context.setFillColor(emptyBar)
                context.fill(rect)
            }
            top = rect.minY - gap
        }
        guard let image = context.makeImage() else { throw TextRenderer.RenderError.contextUnavailable }
        return image
    }

    static func title(for state: ClaudeStatus.State) -> String {
        switch state {
        case .working: "Working"
        case .waiting: "Your turn"
        case .done: "Done"
        case .ready: "Ready"
        case .ended: "Off"
        }
    }

    static func background(for state: ClaudeStatus.State) -> CGColor {
        switch state {
        case .working: CGColor(red: 0.80, green: 0.42, blue: 0.29, alpha: 1)  // warm orange
        case .waiting: CGColor(red: 0.78, green: 0.16, blue: 0.20, alpha: 1)  // red: needs you
        case .done: CGColor(red: 0.13, green: 0.52, blue: 0.30, alpha: 1)  // green
        case .ready: CGColor(red: 0.16, green: 0.27, blue: 0.50, alpha: 1)  // blue
        case .ended: CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1)  // near black
        }
    }

    /// Project (bold) above the session name on the left, the state on the right, centered in the bar.
    private static func drawSession(_ status: ClaudeStatus, in bar: CGRect, frame: Int, context: CGContext) {
        let icon = icon(for: status.state)
        let hasIcon = icon != nil || status.state == .working
        let iconX = bar.maxX - padding - (hasIcon ? iconBox : 0)
        let textWidth = iconX - (hasIcon ? 8 : 0) - (bar.minX + padding)

        var lines = [line(status.project, bold: true, size: 12, color: white, maxWidth: textWidth)]
        if let name = status.sessionName, !name.isEmpty {
            lines.append(line(name, bold: false, size: 10, color: faded, maxWidth: textWidth))
        }
        var baselineTop = bar.midY + lines.map(\.height).reduce(0, +) / 2
        for text in lines {
            context.textPosition = CGPoint(x: bar.minX + padding, y: baselineTop - text.ascent)
            CTLineDraw(text.ctLine, context)
            baselineTop -= text.height
        }
        let box = CGRect(x: iconX, y: bar.midY - iconBox / 2, width: iconBox, height: iconBox)
        if status.state == .working {
            drawSpinner(in: box, frame: frame, context: context)
        } else if let icon {
            draw(icon, fittingIn: box, context: context)
        }
    }

    /// A loading spinner like macOS's own: spokes around a centre, the brightest one moving clockwise.
    private static func drawSpinner(in box: CGRect, frame: Int, context: CGContext) {
        let center = CGPoint(x: box.midX, y: box.midY)
        let outer = box.width / 2
        context.saveGState()
        context.setLineCap(.round)
        context.setLineWidth(2.6)
        // Each frame moves the bright spoke on by two: 4 frames make a full turn, half the transfer of 8.
        for spoke in Spinner.spokes(frame: frame * Spinner.spokeCount / spinnerFrames) {
            // Core Graphics turns counter-clockwise from the right; the spinner starts at the top.
            let angle = CGFloat.pi / 2 - spoke.angle
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: spoke.opacity))
            context.move(to: CGPoint(x: center.x + direction.x * outer * Spinner.innerRadius, y: center.y + direction.y * outer * Spinner.innerRadius))
            context.addLine(to: CGPoint(x: center.x + direction.x * (outer - 1.1), y: center.y + direction.y * (outer - 1.1)))
            context.strokePath()
        }
        context.restoreGState()
    }

    /// The SF Symbol on the right of the bar, or nil for states without one: the bar color alone shows
    /// Ready and Off, and Working has the loading spinner.
    static func symbolName(for state: ClaudeStatus.State) -> String? {
        switch state {
        case .waiting: "exclamationmark.triangle"
        case .working: nil  // drawn as a loading spinner
        case .done: "checkmark"
        case .ready, .ended: nil
        }
    }

    /// The state's symbol in plain white, cropped to its drawn shape: SF Symbols carry uneven empty
    /// margins, so without cropping a checkmark looks smaller than a warning sign in the same box.
    static func icon(for state: ClaudeStatus.State) -> CGImage? {
        guard let name = symbolName(for: state),
              let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                  .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 64, weight: .bold)
                      .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        else { return nil }
        let width = Int(symbol.size.width.rounded(.up)), height = Int(symbol.size.height.rounded(.up))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self), let image = context.makeImage() else { return nil }

        // The bounds of every pixel that isn't transparent; row 0 of the buffer is the top of the image.
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where data[y * width * 4 + x * 4 + 3] > 0 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        return image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }

    /// Every icon fits the same square, so a wide warning sign and a narrow checkmark look the same size.
    static let iconBox: CGFloat = 15

    /// Draws the image as large as fits in the box, keeping its shape, centered.
    private static func draw(_ image: CGImage, fittingIn box: CGRect, context: CGContext) {
        let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height))
    }

    private struct Line {
        let ctLine: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        var height: CGFloat { ascent + descent }
    }

    /// One line of text, cut off with "…" when it is wider than `maxWidth`.
    private static func line(_ text: String, bold: Bool, size: CGFloat, color: CGColor, maxWidth: CGFloat = .infinity) -> Line {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): TextRenderer.font(bold: bold, size: size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        var ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        if maxWidth.isFinite, CTLineGetTypographicBounds(ctLine, nil, nil, nil) > maxWidth {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            ctLine = CTLineCreateTruncatedLine(ctLine, Double(max(maxWidth, 0)), .end, ellipsis) ?? ctLine
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
        return Line(ctLine: ctLine, width: width, ascent: ascent, descent: descent)
    }
}

/// The spokes of the loading spinner, shared by the MiniToo screen and the menu bar window.
enum Spinner {
    static let spokeCount = 8
    /// Where a spoke starts, as a part of the spinner's radius.
    static let innerRadius: CGFloat = 0.45

    struct Spoke {
        /// Clockwise from the top, in radians.
        let angle: CGFloat
        let opacity: CGFloat
    }

    /// The spokes at one step of the animation: the brightest at step `frame`, fading behind it.
    static func spokes(frame: Int) -> [Spoke] {
        (0 ..< spokeCount).map { index in
            let behind = ((frame - index) % spokeCount + spokeCount) % spokeCount
            return Spoke(angle: CGFloat(index) * 2 * .pi / CGFloat(spokeCount), opacity: max(0.3, 1 - CGFloat(behind) * 0.1))
        }
    }
}
