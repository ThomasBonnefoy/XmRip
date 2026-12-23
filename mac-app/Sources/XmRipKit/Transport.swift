import Foundation

/// Flux d'octets vers le casque. Appelé depuis la file du `HeadsetClient`, jamais depuis le thread principal.
public protocol MdrTransport: AnyObject {
    func write(_ bytes: [UInt8]) throws
    /// Attend des octets pendant `timeout` au plus ; renvoie un tableau vide si rien n'est arrivé.
    /// Lève `MdrError.closed` une fois la liaison coupée et tout ce qui était reçu déjà lu.
    func read(timeout: TimeInterval) throws -> [UInt8]
    func close()
}

public enum MdrError: Error, Equatable, LocalizedError {
    case timeout(String)
    case closed
    case unexpected(String)
    case unsupported(String)
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .timeout(let what): return "Le casque n'a pas répondu (\(what))."
        case .closed: return "La liaison avec le casque a été coupée."
        case .unexpected(let what): return "Réponse inattendue du casque (\(what))."
        case .unsupported(let what): return "Ce casque ne gère pas cette fonction (\(what))."
        case .unavailable(let message): return message
        }
    }
}

/// Octets reçus en attente de lecture : remplis depuis un thread, lus depuis un autre.
final class ByteInbox {
    private let condition = NSCondition()
    private var bytes: [UInt8] = []
    private var closed = false

    func push(_ new: [UInt8]) {
        condition.lock()
        bytes += new
        condition.broadcast()
        condition.unlock()
    }

    func close() {
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
    }

    func take(timeout: TimeInterval) throws -> [UInt8] {
        condition.lock()
        defer { condition.unlock() }
        let limit = Date(timeIntervalSinceNow: timeout)
        while bytes.isEmpty && !closed && timeout > 0 {
            if !condition.wait(until: limit) { break }
        }
        if bytes.isEmpty && closed { throw MdrError.closed }
        defer { bytes.removeAll() }
        return bytes
    }
}
