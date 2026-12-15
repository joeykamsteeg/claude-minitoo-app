import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One line of text on the screen. It is drawn as large as fits, up to `maxFontSize`.
struct TextBlock {
    var text: String
    var maxFontSize: CGFloat
    var bold = true
    var color = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
}

/// Draws centered lines of text on a full-screen canvas and encodes it as JPEG for the MiniToo.
struct TextRenderer {
    var width = MiniTooProtocol.screenWidth
    var height = MiniTooProtocol.screenHeight
    var backgroundColor = CGColor(red: 0.05, green: 0.1, blue: 0.35, alpha: 1)
    /// Space between lines, in pixels.
    var spacing: CGFloat = 6
    private let margin: CGFloat = 6

    enum RenderError: Error, CustomStringConvertible {
        case contextUnavailable
        case encodeFailed
        case writeFailed(String)

        var description: String {
            switch self {
            case .contextUnavailable: "could not create a drawing context"
            case .encodeFailed: "could not encode the image as JPEG"
            case let .writeFailed(path): "could not write preview to \(path)"
            }
        }
    }

    /// Lines of equal weight, each up to 40 pt: used for "Hallo World".
    func render(lines: [String]) throws -> CGImage {
        try render(blocks: lines.map { TextBlock(text: $0, maxFontSize: 40) })
    }

    func render(blocks: [TextBlock]) throws -> CGImage {
        let context = try Self.makeContext(width: width, height: height)
        context.setFillColor(backgroundColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let lines = fitted(blocks)
        let totalHeight = lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(lines.count - 1, 0))
        // Core Graphics draws from the bottom up; the first line goes at the top.
        var top = (CGFloat(height) + totalHeight) / 2
        for line in lines {
            top -= line.height
            context.textPosition = CGPoint(x: (CGFloat(width) - line.width) / 2, y: top + line.descent)
            CTLineDraw(line.ctLine, context)
            top -= spacing
        }
        guard let image = context.makeImage() else { throw RenderError.contextUnavailable }
        return image
    }

    /// An RGB drawing canvas; Core Graphics counts y from the bottom.
    static func makeContext(
        width: Int = MiniTooProtocol.screenWidth, height: Int = MiniTooProtocol.screenHeight
    ) throws -> CGContext {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw RenderError.contextUnavailable }
        return context
    }

    /// The macOS system font, falling back to Helvetica.
    static func font(bold: Bool, size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    }

    /// Baseline JPEG without metadata, as the Divoom app sends it.
    static func jpegData(of image: CGImage, quality: Double = 0.9) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.encodeFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encodeFailed }
        return data as Data
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.writeFailed(url.path)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.writeFailed(url.path) }
    }

    private struct TypesetLine {
        let ctLine: CTLine
        let width: CGFloat
        let height: CGFloat
        let descent: CGFloat
    }

    /// Each line shrinks until it fits the width; then all lines shrink together until they fit the height.
    private func fitted(_ blocks: [TextBlock]) -> [TypesetLine] {
        let maxWidth = CGFloat(width) - 2 * margin
        let maxHeight = CGFloat(height) - 2 * margin
        let minFontSize: CGFloat = 8
        var sizes = blocks.map { block in
            var size = block.maxFontSize
            while size > minFontSize, typeset(block, fontSize: size).width > maxWidth { size -= 1 }
            return size
        }
        while true {
            let lines = zip(blocks, sizes).map { typeset($0, fontSize: $1) }
            let total = lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(lines.count - 1, 0))
            if total <= maxHeight || sizes.allSatisfy({ $0 <= minFontSize }) { return lines }
            sizes = sizes.map { max(minFontSize, $0 - 1) }
        }
    }

    private func typeset(_ block: TextBlock, fontSize: CGFloat) -> TypesetLine {
        let font = Self.font(bold: block.bold, size: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): block.color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: block.text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return TypesetLine(ctLine: line, width: width, height: ascent + descent, descent: descent)
    }
}
