import Foundation

/// Divoom MiniToo app protocol (Bluetooth SPP / RFCOMM channel 1).
/// Based on github.com/bugzmanov/divoom-minitoo (FINDINGS.md §8i) and
/// github.com/alvinunreal/divoom-minitoo-osx (PROTOCOL.md).
enum MiniTooProtocol {
    /// SPP_APP_NEW_GIF_CMD2020: shows a still image or an animation right away.
    static let animationCommand: UInt8 = 0x8B
    static let chunkSize = 256

    /// The full screen. Sizes travel as cells of 16 pixels: 8 rows x 10 columns.
    /// Sending 160x128 in the square zstd format (marker 0x25) makes the MiniToo restart,
    /// and raw pixel counts in the header give a black screen.
    static let screenWidth = 160
    static let screenHeight = 128
    private static let cellSize = 16
    /// W2.c.r payload marker used by the Divoom app for 160x128 devices.
    private static let fullScreenMarker: UInt8 = 0x23
    /// Per-frame flag: the frame is a JPEG (the app's other option, MiniLZO, is native-only).
    private static let jpegFrameFlag: UInt8 = 0x01

    /// Device asks for the chunks after the start packet.
    static let requestFrame = Data([0x01, 0x07, 0x00, 0x04, 0x8B, 0x55, 0x00, 0x01, 0xEC, 0x00, 0x02])
    /// Device confirms a complete transfer.
    static let ackFrame = Data([0x01, 0x09, 0x00, 0x04, 0xBD, 0x55, 0x13, 0x01, 0x05, 0x00, 0x38, 0x01, 0x02])

    enum ProtocolError: Error, CustomStringConvertible {
        case noFrames
        case tooManyFrames(Int)

        var description: String {
            switch self {
            case .noFrames: "at least one frame is needed"
            case let .tooManyFrames(count): "\(count) frames given; the device accepts at most 255"
            }
        }
    }

    /// `01 <len_le16> <cmd> <body> <checksum_le16> 02`, where len = body + 3
    /// and checksum = sum of the bytes from len up to and including the body.
    static func frame(command: UInt8, body: Data = Data()) -> Data {
        var out = Data([0x01])
        out.append(le16(body.count + 3))
        out.append(command)
        out.append(body)
        let checksum = out.dropFirst().reduce(0) { ($0 + Int($1)) & 0xFFFF }
        out.append(le16(checksum))
        out.append(0x02)
        return out
    }

    /// `23 <frames> <speed_be16> 08 0a`, then per frame `01 <jpeg_len_be32> <jpeg>`.
    /// Every JPEG must be 160x128 pixels.
    static func fullScreenPayload(jpegFrames: [Data], speedMs: UInt16 = 1000) throws -> Data {
        guard !jpegFrames.isEmpty else { throw ProtocolError.noFrames }
        guard jpegFrames.count <= 255 else { throw ProtocolError.tooManyFrames(jpegFrames.count) }

        var out = Data([fullScreenMarker, UInt8(jpegFrames.count)])
        out.append(contentsOf: [UInt8(speedMs >> 8), UInt8(speedMs & 0xFF)])
        out.append(contentsOf: [UInt8(screenHeight / cellSize), UInt8(screenWidth / cellSize)])
        for jpeg in jpegFrames {
            out.append(jpegFrameFlag)
            out.append(be32(jpeg.count))
            out.append(jpeg)
        }
        return out
    }

    /// Start packet `00 <total_len_le32>`, then 256-byte chunks `01 <total_len_le32> <seq_le16> <chunk>`.
    /// The device places chunk n at n * 256, so every chunk but the last must be exactly 256 bytes.
    static func packets(for payload: Data) -> [Data] {
        var result = [frame(command: animationCommand, body: Data([0x00]) + le32(payload.count))]
        var offset = 0
        var sequence = 0
        while offset < payload.count {
            let end = min(offset + chunkSize, payload.count)
            var body = Data([0x01])
            body.append(le32(payload.count))
            body.append(le16(sequence))
            body.append(payload[payload.startIndex + offset ..< payload.startIndex + end])
            result.append(frame(command: animationCommand, body: body))
            offset = end
            sequence += 1
        }
        return result
    }

    private static func le16(_ value: Int) -> Data { Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]) }
    private static func le32(_ value: Int) -> Data { le16(value & 0xFFFF) + le16((value >> 16) & 0xFFFF) }
    private static func be32(_ value: Int) -> Data { Data(le32(value).reversed()) }
}
