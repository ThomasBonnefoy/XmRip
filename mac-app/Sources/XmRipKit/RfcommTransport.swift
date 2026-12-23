import Foundation
import IOBluetooth

/// Casque appairé au Mac.
public struct KnownHeadset: Identifiable, Equatable, Sendable {
    public let address: String
    public let name: String
    public let isConnected: Bool
    public var id: String { address }

    public init(address: String, name: String, isConnected: Bool) {
        self.address = address
        self.name = name
        self.isConnected = isConnected
    }
}

/// Recherche des casques Sony appairés. À appeler sur le thread principal, comme tout IOBluetooth.
public enum HeadsetFinder {
    public static func paired() -> [KnownHeadset] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices
            .filter { ($0.name ?? "").range(of: "^(WH-|WF-|LinkBuds|ULT WEAR)", options: [.regularExpression, .caseInsensitive]) != nil }
            .map { KnownHeadset(address: normalized($0.addressString), name: $0.name ?? "Casque", isConnected: $0.isConnected()) }
    }

    /// Le casque choisi s'il est encore appairé, sinon un casque connecté, sinon le premier.
    public static func best(preferred: String?) -> KnownHeadset? {
        let all = paired()
        return all.first { $0.address == preferred } ?? all.first { $0.isConnected } ?? all.first
    }

    /// Adresse Bluetooth de ce Mac, telle que le casque l'affiche dans sa liste d'appareils.
    public static var macAddress: String? {
        IOBluetoothHostController.default()?.addressAsString().map { normalized($0) }
    }

    static func normalized(_ address: String?) -> String {
        (address ?? "").replacingOccurrences(of: "-", with: ":").uppercased()
    }
}

/// Liaison RFCOMM vers le service MDR du casque. Portage de `tools/pc-bridge/Bridge.swift`, sans le relais TCP.
///
/// IOBluetooth n'aime que le thread principal et sa run loop : la file du client y envoie chaque appel et attend. Le
/// thread principal ne doit donc jamais attendre cette file.
public final class RfcommTransport: NSObject, MdrTransport, IOBluetoothRFCOMMChannelDelegate {
    private let device: IOBluetoothDevice
    private let inbox = ByteInbox()
    private var channel: IOBluetoothRFCOMMChannel?
    private let opened = DispatchSemaphore(value: 0)
    private let didClose = DispatchSemaphore(value: 0)
    private var openStatus: IOReturn = kIOReturnError

    private init(device: IOBluetoothDevice) { self.device = device }

    /// Ouvre la liaison. Sans `userInitiated`, un casque non connecté au Mac n'est pas dérangé.
    public static func open(address: String, userInitiated: Bool) throws -> RfcommTransport {
        dispatchPrecondition(condition: .notOnQueue(.main))
        guard let device = onMain({ IOBluetoothDevice(addressString: address.replacingOccurrences(of: ":", with: "-")) }) else {
            throw MdrError.unavailable("Casque introuvable : est-il encore appairé au Mac ?")
        }
        if !onMain({ device.isConnected() }) {
            guard userInitiated else { throw MdrError.unavailable("Le casque n'est pas connecté au Mac.") }
            guard onMain({ device.openConnection() }) == kIOReturnSuccess else {
                throw MdrError.unavailable("Casque injoignable : allume-le et rapproche-le du Mac.")
            }
        }
        // Le canal en cache évite une recherche SDP ; il peut avoir changé, d'où la seconde chance ci-dessous.
        if let cached = channelID(device), let transport = try? connect(device, cached) { return transport }
        refreshServices(device)
        guard let id = channelID(device) else {
            throw MdrError.unavailable("Service de contrôle Sony absent : le casque est peut-être en train de démarrer.")
        }
        if let transport = try? connect(device, id) { return transport }
        guard userInitiated else { throw busy }
        // Après une session interrompue, le casque garde parfois le canal occupé jusqu'à la fin de la liaison.
        _ = onMain { device.closeConnection() }
        Thread.sleep(forTimeInterval: 3)
        _ = onMain { device.openConnection() }
        do { return try connect(device, id) } catch { throw busy }
    }

    private static let busy = MdrError.unavailable("Le casque est déjà piloté par une autre app (téléphone ?). Ferme-la puis réessaie.")

    private static func connect(_ device: IOBluetoothDevice, _ id: BluetoothRFCOMMChannelID) throws -> RfcommTransport {
        let transport = RfcommTransport(device: device)
        try transport.open(id)
        return transport
    }

    private func open(_ id: BluetoothRFCOMMChannelID) throws {
        // Par la run loop et non par la file GCD : c'est elle qui sert les rappels d'IOBluetooth.
        let launched = DispatchSemaphore(value: 0)
        var result: IOReturn = kIOReturnError
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            var channel: IOBluetoothRFCOMMChannel?
            result = self.device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self)
            self.channel = channel
            launched.signal()
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        launched.wait()
        guard result == kIOReturnSuccess, opened.wait(timeout: .now() + 6) == .success, openStatus == kIOReturnSuccess else {
            Self.onMain {
                self.channel?.setDelegate(nil)
                _ = self.channel?.close()
                self.channel = nil
            }
            throw Self.busy
        }
    }

    // MARK: MdrTransport

    public func write(_ bytes: [UInt8]) throws {
        let result: IOReturn = Self.onMain {
            guard let channel = self.channel else { return kIOReturnNotOpen }
            let mtu = max(Int(channel.getMTU()), 1)
            var offset = 0
            while offset < bytes.count {
                var chunk = Array(bytes[offset..<min(offset + mtu, bytes.count)])
                let result = channel.writeSync(&chunk, length: UInt16(chunk.count))
                if result != kIOReturnSuccess { return result }
                offset += chunk.count
            }
            return kIOReturnSuccess
        }
        if result != kIOReturnSuccess { throw MdrError.closed }
    }

    public func read(timeout: TimeInterval) throws -> [UInt8] { try inbox.take(timeout: timeout) }

    /// Attend la fermeture réelle : rouvrir le canal trop tôt fait expirer l'ouverture suivante.
    public func close() {
        let closing: Bool = Self.onMain {
            guard let channel = self.channel else { return false }
            self.channel = nil
            return channel.close() == kIOReturnSuccess
        }
        if closing { _ = didClose.wait(timeout: .now() + 3) }
        inbox.close()
    }

    // MARK: Rappels d'IOBluetooth (thread principal)

    public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        openStatus = error
        opened.signal()
    }

    public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        inbox.push(Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength)))
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        channel = nil
        inbox.close()
        didClose.signal()
    }

    // MARK: Recherche du canal

    private static func channelID(_ device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        let digits = Array(Mdr.serviceUUID.replacingOccurrences(of: "-", with: ""))
        let bytes = stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
        return onMain {
            guard let record = device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: bytes, length: bytes.count)) else { return nil }
            var id: BluetoothRFCOMMChannelID = 0
            return record.getRFCOMMChannelID(&id) == kIOReturnSuccess ? id : nil
        }
    }

    private static func refreshServices(_ device: IOBluetoothDevice) {
        let query = SdpQuery()
        if onMain({ device.performSDPQuery(query) }) == kIOReturnSuccess { _ = query.done.wait(timeout: .now() + 10) }
    }

    private static func onMain<T>(_ work: () -> T) -> T { DispatchQueue.main.sync(execute: work) }
}

private final class SdpQuery: NSObject {
    let done = DispatchSemaphore(value: 0)
    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) { done.signal() }
}
