import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Drawing and encoding helpers for MiniToo screens.
enum TextRenderer {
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
}
