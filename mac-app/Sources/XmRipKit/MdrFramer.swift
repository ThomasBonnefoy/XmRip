import Foundation

public struct MdrFrame: Equatable {
    public let type: UInt8
    public let seq: UInt8
    public let payload: [UInt8]

    /// Trame de données (table 1 ou 2), à acquitter ; les autres sont des acquittements.
    var isData: Bool { type == Mdr.typeTable1 || type == Mdr.typeTable2 }
}

/// Encodage des trames : START, corps échappé [type, séquence, taille sur 4 octets, contenu, somme], END.
public enum MdrFramer {
    public static func pack(type: UInt8, seq: UInt8, payload: [UInt8]) -> [UInt8] {
        let size = UInt32(payload.count)
        var body: [UInt8] = [type, seq, UInt8(truncatingIfNeeded: size >> 24), UInt8(truncatingIfNeeded: size >> 16),
                             UInt8(truncatingIfNeeded: size >> 8), UInt8(truncatingIfNeeded: size)]
        body += payload
        body.append(checksum(body[...]))

        var out: [UInt8] = [Mdr.start]
        for byte in body {
            if byte == Mdr.start || byte == Mdr.end || byte == Mdr.escape {
                out += [Mdr.escape, byte & 0xEF] // 3C → 2C, 3D → 2D, 3E → 2E
            } else {
                out.append(byte)
            }
        }
        out.append(Mdr.end)
        return out
    }

    /// Décode une trame complète, marqueurs compris ; nil si elle est abîmée.
    public static func unpack(_ raw: [UInt8]) -> MdrFrame? {
        guard raw.count >= 9, raw.first == Mdr.start, raw.last == Mdr.end else { return nil }
        var body: [UInt8] = []
        body.reserveCapacity(raw.count)
        var i = 1
        while i < raw.count - 1 {
            if raw[i] == Mdr.escape {
                i += 1
                guard i < raw.count - 1, (0x2C...0x2E).contains(raw[i]) else { return nil }
                body.append(raw[i] | 0x10)
            } else {
                body.append(raw[i])
            }
            i += 1
        }
        guard body.count >= 7 else { return nil }
        let size = body[2..<6].reduce(0) { $0 << 8 | Int($1) }
        guard body.count == 6 + size + 1, checksum(body.dropLast()) == body.last else { return nil }
        return MdrFrame(type: body[0], seq: body[1], payload: Array(body[6..<6 + size]))
    }

    private static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 { bytes.reduce(0, &+) }
}

/// Reconstitue les trames à partir d'un flux d'octets découpé n'importe comment.
public struct MdrFrameReader {
    private var buffer: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) { buffer += bytes }

    /// Toutes les trames complètes reçues ; les trames abîmées sont ignorées, la dernière incomplète est gardée.
    public mutating func readAvailable() -> [MdrFrame] {
        var frames: [MdrFrame] = []
        while let start = buffer.firstIndex(of: Mdr.start) {
            guard let end = buffer[start...].firstIndex(of: Mdr.end) else {
                buffer.removeSubrange(..<start)
                return frames
            }
            if let frame = MdrFramer.unpack(Array(buffer[start...end])) { frames.append(frame) }
            buffer.removeSubrange(...end)
        }
        buffer.removeAll()
        return frames
    }
}
