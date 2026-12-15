import Foundation
import IOBluetooth

/// Sends packets to a MiniToo over Bluetooth Classic RFCOMM channel 1.
/// The channel stays open between sends until `close()`, so repeated updates do not reconnect.
final class BluetoothSender: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum SendError: Error, CustomStringConvertible {
        case deviceNotFound(String)
        case noPairedMiniToo
        case openFailed(IOReturn)
        case writeFailed(IOReturn, packet: Int)

        var description: String {
            switch self {
            case let .deviceNotFound(address):
                "no Bluetooth device with address \(address)"
            case .noPairedMiniToo:
                "no paired MiniToo found; pair it in System Settings > Bluetooth, or pass --address"
            case let .openFailed(code):
                "could not open the MiniToo's RFCOMM channel (0x\(String(UInt32(bitPattern: code), radix: 16))); is the MiniToo on, in range, and not connected to a phone?"
            case let .writeFailed(code, packet):
                "Bluetooth write failed at packet \(packet) (0x\(String(UInt32(bitPattern: code), radix: 16)))"
            }
        }
    }

    struct Result {
        let packets: Int
        let bytes: Int
        let sawRequest: Bool
        let sawAck: Bool
    }

    static let rfcommChannel: BluetoothRFCOMMChannelID = 1
    let device: IOBluetoothDevice
    private var channel: IOBluetoothRFCOMMChannel?
    private var received = Data()

    init(device: IOBluetoothDevice) {
        self.device = device
    }

    /// The device at `address`, or the first paired device whose name contains "MiniToo".
    static func findDevice(address: String?) throws -> IOBluetoothDevice {
        if let address {
            guard let device = IOBluetoothDevice(addressString: address) else { throw SendError.deviceNotFound(address) }
            return device
        }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        guard let device = paired.first(where: { ($0.name ?? "").localizedCaseInsensitiveContains("minitoo") }) else {
            throw SendError.noPairedMiniToo
        }
        return device
    }

    func send(_ packets: [Data], delay: TimeInterval = 0.012) throws -> Result {
        let channel = try openChannel()
        received.removeAll()
        try write(packets[0], to: channel, index: 0)
        let sawRequest = waitFor(MiniTooProtocol.requestFrame, timeout: 2)

        for (offset, packet) in packets.dropFirst().enumerated() {
            try write(packet, to: channel, index: offset + 1)
            RunLoop.current.run(until: Date().addingTimeInterval(delay))
        }
        let sawAck = waitFor(MiniTooProtocol.ackFrame, timeout: 4)
        return Result(packets: packets.count, bytes: packets.reduce(0) { $0 + $1.count }, sawRequest: sawRequest, sawAck: sawAck)
    }

    /// When macOS holds the MiniToo as an audio device, the app channel can refuse to open.
    /// Dropping the connection once and retrying is what the reference tool does with `blueutil --disconnect`.
    func close() {
        channel?.close()
        channel = nil
    }

    private func openChannel() throws -> IOBluetoothRFCOMMChannel {
        if let channel, channel.isOpen() { return channel }
        var channel: IOBluetoothRFCOMMChannel?
        var status = device.openRFCOMMChannelSync(&channel, withChannelID: Self.rfcommChannel, delegate: self)
        if status != kIOReturnSuccess {
            log("First attempt failed (0x\(String(UInt32(bitPattern: status), radix: 16))); disconnecting audio and retrying…")
            device.closeConnection()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            status = device.openRFCOMMChannelSync(&channel, withChannelID: Self.rfcommChannel, delegate: self)
        }
        guard status == kIOReturnSuccess, let channel else { throw SendError.openFailed(status) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        self.channel = channel
        return channel
    }

    private func write(_ packet: Data, to channel: IOBluetoothRFCOMMChannel, index: Int) throws {
        var bytes = packet
        let status = bytes.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: UInt16($0.count)) }
        guard status == kIOReturnSuccess else { throw SendError.writeFailed(status, packet: index) }
    }

    private func waitFor(_ needle: Data, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if received.range(of: needle) != nil { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        return received.range(of: needle) != nil
    }

    // Delegate callbacks arrive on the run loop of this (main) thread.
    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let data = Data(bytes: dataPointer, count: dataLength)
        received.append(data)
        if Self.debug { log("rx \(data.map { String(format: "%02x", $0) }.joined(separator: " "))") }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        if rfcommChannel === channel { channel = nil }
    }

    /// Set MINITOO_DEBUG=1 to log every reply from the device.
    private static let debug = ProcessInfo.processInfo.environment["MINITOO_DEBUG"] == "1"
}

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
