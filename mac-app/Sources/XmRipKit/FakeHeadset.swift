import Foundation

/// Faux WH-1000XM6 en mémoire, pour les tests et pour essayer l'interface sans casque (`XmRip --demo`). Il retient ce
/// qu'on lui écrit et répond comme le vrai : acquittement de séquence inverse, puis réponse de même séquence.
public final class FakeHeadset: MdrTransport {
    private let inbox = ByteInbox()
    private var reader = MdrFrameReader()
    /// Réponses par table et par requête [commande GET, sous-type] : le contenu après ces deux octets.
    private var values: [[UInt8]: [UInt8]]
    private var ownSeq: UInt8 = 0
    private var isClosed = false

    /// Commandes reçues (acquittements exclus), pour les tests.
    public private(set) var requests: [[UInt8]] = []
    /// Le vrai casque ne notifie pas toujours une écriture : à false, il l'acquitte seulement.
    public var notifiesWrites = true
    /// Sous-types auxquels il ne répond pas, comme un casque qui ne connaît pas la fonction.
    public var mute: Set<[UInt8]> = []

    static let mac = "AA:BB:CC:DD:EE:01", phone = "AA:BB:CC:DD:EE:02", tablet = "AA:BB:CC:DD:EE:03"
    private var links: [(String, UInt8, String)] = [(mac, 1, "MacBook Air"), (phone, 2, "Téléphone"), (tablet, 0, "Tablette")]
    private var playing: UInt8 = 1

    public init(color: UInt8? = 1, battery: UInt8 = 64) {
        let t1 = Mdr.typeTable1, t2 = Mdr.typeTable2
        values = [
            [t1, 0x04, 0x01]: [10] + Array("WH-1000XM6".utf8),
            [t1, 0x04, 0x02]: [5] + Array("3.1.5".utf8),
            [t1, 0x22, 0x00]: [battery, 0],
            [t1, 0x26, 0x05]: [0x10, 0],
            [t1, 0x56, 0x04]: [0x00, 10] + [UInt8](repeating: 6, count: 10),
            [t1, 0x66, 0x19]: [0x01, 1, 0, 0, 0, 0, 0],
            [t1, 0x66, 0x30]: [1],
            [t1, 0xA6, 0x20]: [12],
            [t1, 0xA2, 0x01]: [0, 1, 0],
            [t1, 0xA6, 0x01]: Self.names("Clair de lune", "Suite bergamasque", "Claude Debussy"),
            [t1, 0xE6, 0x00]: [0],
            [t1, 0xE6, 0x01]: [1],
            [t1, 0xE6, 0x04]: [1],
            [t1, 0xE6, 0x09]: [1, 0],
            [t1, 0xF6, 0x01]: [0],
            [t1, 0xF6, 0x0C]: [1, 1],
            [t1, 0xFA, 0x0C]: [0, 1],
            [t1, 0x00, 0x00]: [1, 0, 0, 0, 0, 0],
            [t2, 0x06, 0x00]: [1, 0x32, 0],
            [t2, 0x32, 0x02]: [0, 0],
            [t2, 0x46, 0x01]: [0, 1],
            [t2, 0x46, 0x20]: [0],
        ]
        if let color { values[[t1, 0x04, 0x03]] = [0x30, color] }
    }

    public func read(timeout: TimeInterval) throws -> [UInt8] { try inbox.take(timeout: timeout) }
    public func close() {
        isClosed = true
        inbox.close()
    }

    public func write(_ bytes: [UInt8]) throws {
        guard !isClosed else { throw MdrError.closed }
        reader.feed(bytes)
        for frame in reader.readAvailable() where frame.isData {
            requests.append(frame.payload)
            push(Mdr.typeAck, 1 &- frame.seq, [])
            answer(frame)
        }
    }

    /// Envoie une notification que personne n'a demandée (touche du casque, batterie…).
    public func notify(_ payload: [UInt8], table: UInt8 = 0x0C) {
        ownSeq = 1 &- ownSeq
        push(table, ownSeq, payload)
    }

    /// Change la batterie sans l'annoncer : il faut la relire pour le savoir.
    func setBattery(_ level: UInt8) { values[[Mdr.typeTable1, 0x22, 0x00]] = [level, 0] }

    /// Octets bruts vers la session, pour simuler un renvoi ou une trame abîmée.
    func inject(_ bytes: [UInt8]) { inbox.push(bytes) }

    private func push(_ type: UInt8, _ seq: UInt8, _ payload: [UInt8]) {
        inbox.push(MdrFramer.pack(type: type, seq: seq, payload: payload))
    }

    private func answer(_ frame: MdrFrame) {
        let p = frame.payload, table = frame.type
        guard p.count >= 2 else { return }
        if p[0] == Mdr.powerSetStatus { return close() }
        if p[0] == Mdr.playSetStatus { return playback(p) }
        if table == Mdr.typeTable2, p[0] == Mdr.periSetExtParam { return deviceAction(frame) }
        if table == Mdr.typeTable2, p[0] == Mdr.periGetParam { return push(table, frame.seq, deviceList(command: p[0] + 1)) }
        if let value = values[[table, p[0], p[1]]] {
            if !mute.contains([p[0], p[1]]) { push(table, frame.seq, [p[0] + 1, p[1]] + value) }
            return
        }
        // Écriture : commande = GET + 2.
        guard p[0] >= 2, let old = values[[table, p[0] - 2, p[1]]] else { return }
        var new = Array(p[2...])
        if p[0] == Mdr.eqGetParam + 2, new.count == 2 { new = [new[0], 10] + Self.curve(new[0], old) }
        // Une écriture peut porter moins (ou plus) d'octets que la valeur lue.
        new = Array(new.prefix(old.count)) + old.dropFirst(new.count)
        values[[table, p[0] - 2, p[1]]] = new
        if notifiesWrites { push(table, frame.seq, [p[0] + 1, p[1]] + new) }
    }

    private static func names(_ texts: String...) -> [UInt8] {
        texts.flatMap { [2, UInt8($0.utf8.count)] + Array($0.utf8) } + [1, 0]
    }

    /// Pause et lecture changent l'état ; les pistes changent le titre.
    private func playback(_ p: [UInt8]) {
        guard p.count >= 4, let command = PlaybackCommand(rawValue: p[3]) else { return }
        let status: UInt8 = command == .pause ? 2 : 1
        values[[Mdr.typeTable1, 0xA2, 0x01]] = [0, status, 0]
        notify([0xA5, 0x01, 0, status, 0])
        guard command == .next || command == .previous else { return }
        let names = command == .next ? Self.names("Gymnopédie n° 1", "Trois Gymnopédies", "Erik Satie")
                                     : Self.names("Clair de lune", "Suite bergamasque", "Claude Debussy")
        values[[Mdr.typeTable1, 0xA6, 0x01]] = names
        notify([0xA9, 0x01] + names)
    }

    private static func curve(_ preset: UInt8, _ old: [UInt8]) -> [UInt8] {
        switch EqPreset(rawValue: preset) {
        case .heavy: return [10, 9, 8, 7, 6, 6, 6, 6, 7, 7]
        case .clear: return [6, 6, 6, 6, 7, 8, 9, 9, 8, 8]
        case .hard: return [8, 8, 7, 5, 5, 6, 8, 9, 8, 7]
        case .soft: return [7, 7, 6, 6, 6, 5, 5, 4, 4, 4]
        case .custom: return Array(old.dropFirst(2))
        default: return [UInt8](repeating: 6, count: 10)
        }
    }

    private func deviceList(command: UInt8) -> [UInt8] {
        var out: [UInt8] = [command, Mdr.periWithClass, UInt8(links.count)]
        for (address, link, name) in links {
            out += Array(address.utf8)
            out += [link, 0, 0, 0, UInt8(name.utf8.count)]
            out += Array(name.utf8)
        }
        out.append(playing)
        return out
    }

    private func deviceAction(_ frame: MdrFrame) {
        let p = frame.payload
        let address = String(decoding: p.suffix(Mdr.macLength), as: UTF8.self)
        guard let i = links.firstIndex(where: { $0.0 == address }) else { return }
        if p[1] == Mdr.periSourceSwitch {
            playing = links[i].1
            return push(frame.type, frame.seq, [Mdr.periNtfyExtParam, p[1], 0] + Array(address.utf8))
        }
        push(frame.type, frame.seq, [Mdr.periNtfyExtParam, p[1], p[2], 0x02] + Array(address.utf8)) // en cours
        switch p[2] {
        case 0x00: links[i].1 = 0
        case 0x01: links[i].1 = links.contains { $0.1 == 1 } ? 2 : 1
        default: links.remove(at: i)
        }
        push(frame.type, 1 &- frame.seq, [Mdr.periNtfyExtParam, p[1], p[2], 0x00] + Array(address.utf8))
    }
}
