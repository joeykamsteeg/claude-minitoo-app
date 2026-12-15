// Draws the app icon: the MiniToo, cream with orange details, showing three session bars.
// Run by make-icon.sh, which turns the 1024 px PNG into Support/AppIcon.icns.
import AppKit
import CoreGraphics

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Draw top-down, like the design coordinates below.
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func fill(_ path: CGPath, _ color: CGColor) {
    context.addPath(path); context.setFillColor(color); context.fillPath()
}
func gradient(_ path: CGPath, _ top: CGColor, _ bottom: CGColor, from y0: CGFloat, to y1: CGFloat) {
    context.saveGState()
    context.addPath(path); context.clip()
    let g = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
    context.restoreGState()
}

// The rounded square of a macOS icon: 824 px on the 1024 grid, with a soft shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = rounded(tile, 185)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: color(0x000000, 0.35))
fill(tilePath, color(0x2A2E39))
context.restoreGState()
gradient(tilePath, color(0x3A4050), color(0x1B1E26), from: 100, to: 924)

// The MiniToo: a monitor on a base with buttons.
let caseShadow = color(0x000000, 0.35)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 18), blur: 30, color: caseShadow)
let base = rounded(CGRect(x: 312, y: 668, width: 400, height: 146), 34)
fill(base, color(0xE4DCCB))
let monitor = rounded(CGRect(x: 262, y: 214, width: 500, height: 474), 46)
fill(monitor, color(0xF0E9DA))
context.restoreGState()
gradient(base, color(0xE2D9C7), color(0xD6CCB8), from: 668, to: 814)
gradient(monitor, color(0xF5EFE2), color(0xEAE2D2), from: 214, to: 688)

// The screen, with three session bars: waiting, working, done.
let screen = CGRect(x: 302, y: 256, width: 420, height: 330)
fill(rounded(screen, 22), color(0x15171C))
context.saveGState()
context.addPath(rounded(screen, 22)); context.clip()
let bars: [UInt32] = [0xD24545, 0xD9774F, 0x2E9A5F]
let barHeight = (screen.height - 2 * 6) / 3
for (index, hex) in bars.enumerated() {
    let rect = CGRect(x: screen.minX, y: screen.minY + CGFloat(index) * (barHeight + 6), width: screen.width, height: barHeight)
    fill(CGPath(rect: rect, transform: nil), color(hex))
    // One line of "text": the project.
    fill(rounded(CGRect(x: rect.minX + 30, y: rect.midY - 12, width: 180, height: 24), 12), color(0xFFFFFF, 0.9))
    // The icon on the right.
    let center = CGPoint(x: rect.maxX - 50, y: rect.midY)
    context.setStrokeColor(color(0xFFFFFF)); context.setLineWidth(9); context.setLineCap(.round); context.setLineJoin(.round)
    switch index {
    case 0:
        let triangle = CGMutablePath()
        triangle.move(to: CGPoint(x: center.x, y: center.y - 30))
        triangle.addLine(to: CGPoint(x: center.x + 32, y: center.y + 25))
        triangle.addLine(to: CGPoint(x: center.x - 32, y: center.y + 25))
        triangle.closeSubpath()
        context.setLineWidth(8)
        context.addPath(triangle); context.strokePath()
        context.setLineWidth(7)
        context.move(to: CGPoint(x: center.x, y: center.y - 8)); context.addLine(to: CGPoint(x: center.x, y: center.y + 4)); context.strokePath()
        fill(CGPath(ellipseIn: CGRect(x: center.x - 4.5, y: center.y + 10, width: 9, height: 9), transform: nil), color(0xFFFFFF))
    case 1:
        for spoke in 0..<8 {
            let angle = CGFloat(spoke) * .pi / 4
            context.setStrokeColor(color(0xFFFFFF, max(0.3, 1 - CGFloat((8 - spoke) % 8) * 0.1)))
            context.move(to: CGPoint(x: center.x + sin(angle) * 12, y: center.y - cos(angle) * 12))
            context.addLine(to: CGPoint(x: center.x + sin(angle) * 26, y: center.y - cos(angle) * 26))
            context.strokePath()
        }
    default:
        context.move(to: CGPoint(x: center.x - 22, y: center.y + 2))
        context.addLine(to: CGPoint(x: center.x - 7, y: center.y + 17))
        context.addLine(to: CGPoint(x: center.x + 23, y: center.y - 17))
        context.strokePath()
    }
}
context.restoreGState()

// The orange Divoom-style badge under the screen, and the round knob on the base.
fill(rounded(CGRect(x: 636, y: 620, width: 76, height: 36), 9), color(0xE8622C))
fill(CGPath(ellipseIn: CGRect(x: 482, y: 711, width: 60, height: 60), transform: nil), color(0xE8622C))

let image = context.makeImage()!
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(CommandLine.arguments[1])") }
