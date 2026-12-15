import Foundation
import IOBluetooth

/// Sends packets to a MiniToo over Bluetooth Classic RFCOMM channel 1.
/// The channel stays open between sends until `close()`, so repeated updates do not reconnect.
/// Use it only on `BluetoothThread`: its calls wait for the MiniToo, and its delegate callbacks
/// arrive on the run loop of the thread that opened the channel.
final class BluetoothSender: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum SendError: Error, CustomStringConvertible {
        case deviceNotFound(String)
        case noPairedMiniToo
        case openFailed(IOReturn)
        case noRequest
        case writeFailed(IOReturn, packet: Int)

        var description: String {
            switch self {
            case let .deviceNotFound(address):
                "no Bluetooth device with address \(address)"
            case .noPairedMiniToo:
                "no paired MiniToo found; pair it in System Settings > Bluetooth, or pass --address"
            case let .openFailed(code):
                "could not open the MiniToo's RFCOMM channel (0x\(String(UInt32(bitPattern: code), radix: 16))); is the MiniToo on, in range, and not connected to a phone?"
            case .noRequest:
                "the MiniToo did not ask for the image after the start packet"
            case let .writeFailed(code, packet):
                "Bluetooth write failed at packet \(packet) (0x\(String(UInt32(bitPattern: code), radix: 16)))"
            }
        }
    }

    struct Result {
        let packets: Int
        let bytes: Int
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
        // Without the request the MiniToo isn't taking the transfer: more chunks would only
        // land in a device that isn't expecting them, so stop here and try again later.
        guard waitFor(MiniTooProtocol.requestFrame, timeout: 2) else { throw SendError.noRequest }

        for (offset, packet) in packets.dropFirst().enumerated() {
            try write(packet, to: channel, index: offset + 1)
            RunLoop.current.run(until: Date().addingTimeInterval(delay))
        }
        let sawAck = waitFor(MiniTooProtocol.ackFrame, timeout: 4)
        return Result(packets: packets.count, bytes: packets.reduce(0) { $0 + $1.count }, sawAck: sawAck)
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

    // Delegate callbacks arrive on the run loop of the Bluetooth thread.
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

/// A thread with its own run loop for all Bluetooth work. Opening the channel and writing to it wait
/// for the MiniToo, sometimes for seconds; on the main thread that froze the menu bar window.
/// Jobs run one after the other; a job may run the run loop itself to wait for replies.
final class BluetoothThread: Thread {
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    override init() {
        super.init()
        name = "Bluetooth"
        qualityOfService = .userInitiated
        start()
        ready.wait()
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A port keeps the run loop running while there are no jobs.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while true {
            autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
    }

    /// Runs `job` on this thread. Only queue a job when the previous one is done: a job that runs the
    /// run loop to wait would otherwise run the next one in the middle of it.
    func perform(_ job: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, job)
        CFRunLoopWakeUp(runLoop)
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
