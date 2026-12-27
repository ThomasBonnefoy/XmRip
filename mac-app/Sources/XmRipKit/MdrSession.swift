import Foundation

/// Session MDR v2 : envoi des commandes, acquittements, et état du casque. Portage de `MdrSession.kt` (app Android).
///
/// Règles du casque, trouvées à l'usage côté Android :
/// - chaque trame de données reçue est acquittée avec la séquence inverse ;
/// - nos commandes prennent la séquence du dernier ACQUITTEMENT reçu (les données du casque ont leur propre compteur),
///   sinon il les ignore sans rien dire ;
/// - il renvoie à l'identique une trame dont il n'a pas vu l'acquittement : ce doublon n'est pas une nouvelle réponse ;
/// - après une écriture il ne notifie pas toujours : on attend un peu, puis on relit.
///
/// Bloquante et sans verrou : à n'utiliser que depuis la file du `HeadsetClient`.
public final class MdrSession {
    public private(set) var state = HeadsetState()

    /// Geste annoncé par le casque, une fois `enableGestures` appelé.
    var onGesture: ((HeadsetGesture) -> Void)?
    /// Geste de la zone tactile, que le casque envoie aussi au Mac de son côté.
    var onTouch: ((TouchGesture) -> Void)?
    private var lastGesture: (HeadsetGesture, TimeInterval)?

    /// Trames échangées, pour déboguer (`--listen`). À poser avant d'ouvrir la moindre session.
    public static var trace: ((_ sent: Bool, _ type: UInt8, _ seq: UInt8, _ payload: [UInt8]) -> Void)?

    private let transport: MdrTransport
    private var reader = MdrFrameReader()
    private var seq: UInt8 = 0
    /// Une commande est partie et son acquittement n'est pas encore arrivé.
    private var unacked = false
    private var lastData: MdrFrame?
    private var pairingType: UInt8?

    /// Délais, réduits par les tests.
    struct Timing {
        var reply: TimeInterval = 4
        var color: TimeInterval = 1.5
        var confirm: TimeInterval = 1.2
        var deviceAction: TimeInterval = 25
        var nextNotification: TimeInterval = 0.08
    }
    var timing = Timing()

    public init(transport: MdrTransport) { self.transport = transport }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Lecture

    /// Reprend modèle, firmware et couleur d'une session précédente, pour ne pas les redemander.
    public func seed(from old: HeadsetState) {
        state.model = old.model
        state.firmware = old.firmware
        state.color = old.color
    }

    /// Premier échange : identité du casque (si elle n'est pas connue), puis batterie, bruit et volume.
    public func handshake() throws {
        if state.firmware == nil { state.firmware = Self.string(try deviceInfo(Mdr.infoFirmware, timeout: timing.reply)) }
        if state.model == nil { state.model = Self.string(try deviceInfo(Mdr.infoModel, timeout: timing.reply)) }
        if state.color == nil {
            // Facultatif : sans réponse, la photo noire suffit.
            let reply = try optional { try deviceInfo(Mdr.infoSeriesAndColor, timeout: timing.color) }
            if let reply, reply.count >= 4 { state.color = Int(reply[3]) }
        }
        try refreshStatus()
    }

    /// Batterie (obligatoire), bruit et volume (facultatifs).
    public func refreshStatus() throws {
        try get(Mdr.powerGetStatus, Mdr.battery, "batterie")
        try optional { try get(Mdr.ncAsmGetParam, Mdr.ncAsmXm6, "bruit") }
        try optional { try get(Mdr.playGetParam, Mdr.musicVolume, "volume") }
    }

    public func readSettings() throws { for setting in Setting.allCases { try read(setting) } }

    public func readEq() throws { try optional { try get(Mdr.eqGetParam, Mdr.eqXm6, "égaliseur") } }

    public func readPlayback() throws {
        try optional { try get(Mdr.playGetStatus, Mdr.playControl, "lecture") }
        try optional { try get(Mdr.playGetParam, Mdr.playControl, "titre") }
    }

    public func readDevices() throws {
        let type = try resolvePairingType()
        try get(Mdr.periGetParam, type, "appareils", table: Mdr.typeTable2)
        try optional { try get(Mdr.periGetStatus, type, "mode appairage", table: Mdr.typeTable2) }
    }

    /// Traite ce qui est déjà arrivé, sans attendre : notifications spontanées, et signe de vie de la liaison.
    ///
    /// Le casque n'envoie un message qu'une fois le précédent acquitté : après chacun, on laisse au suivant le temps
    /// d'arriver. Sinon un geste, annoncé en trois messages, prendrait près d'une seconde.
    public func drain() throws {
        reader.feed(try transport.read(timeout: 0))
        for _ in 0..<20 {
            guard try takeFresh().contains(where: \.isData) else { return }
            reader.feed(try transport.read(timeout: timing.nextNotification))
        }
    }

    // MARK: Écriture

    /// `level` : 1 à 20, utilisé seulement en mode ambiant.
    public func setNoise(_ mode: NoiseMode, level: Int = Mdr.ambientMax, auto: Bool = false) throws {
        let ambient = mode == .ambient
        let level = ambient ? min(max(level, 1), Mdr.ambientMax) : 0
        let auto = ambient && auto
        try write([Mdr.ncAsmGetParam + 2, Mdr.ncAsmXm6, 0x01, mode == .off ? 0 : 1, ambient ? 1 : 0, 0x00, UInt8(level),
                   auto ? 1 : 0, state.noise?.sensitivity ?? 0],
                  until: { $0.noise.map { $0.mode == mode && (!ambient || ($0.level == level && $0.auto == auto)) } ?? false },
                  otherwise: { try self.get(Mdr.ncAsmGetParam, Mdr.ncAsmXm6, "bruit") })
    }

    public func setVolume(_ volume: Int) throws {
        let volume = min(max(volume, 0), Mdr.volumeMax)
        try write([Mdr.playGetParam + 2, Mdr.musicVolume, UInt8(volume)],
                  until: { $0.volume == volume },
                  otherwise: { try self.get(Mdr.playGetParam, Mdr.musicVolume, "volume") })
    }

    /// Agit sur l'appareil qui joue, Mac ou téléphone. L'état et le titre suivent par notification.
    public func playback(_ command: PlaybackCommand) throws {
        try send([Mdr.playSetStatus, Mdr.playControl, Mdr.on, command.rawValue])
        try awaitAck()
    }

    /// Demande au casque d'annoncer ses gestes ; à refaire à chaque session.
    public func enableGestures() throws {
        try send([Mdr.logSetStatus, 0x01, 0x00])
        try awaitAck()
    }

    public func setPreset(_ preset: EqPreset) throws {
        try send([Mdr.eqGetParam + 2, Mdr.eqXm6, preset.rawValue, 0x00])
        try awaitAck()
        try readEq() // la notification ne porte pas toujours la courbe : on relit
    }

    /// Courbe à 10 bandes ; le casque passe de lui-même sur le préréglage personnalisé.
    public func setBands(_ gains: [Int]) throws {
        guard gains.count == Mdr.eqBandCount else { throw MdrError.unexpected("courbe de \(gains.count) bandes") }
        let bytes = gains.map { UInt8(min(max($0, Mdr.eqGainRange.lowerBound), Mdr.eqGainRange.upperBound) + Mdr.eqGainOffset) }
        try send([Mdr.eqGetParam + 2, Mdr.eqXm6, EqPreset.custom.rawValue, UInt8(bytes.count)] + bytes)
        try awaitAck()
        try readEq()
    }

    public func setPauseWhenRemoved(_ on: Bool) throws {
        try write([Mdr.systemGetParam + 2, Mdr.systemWearing, Self.flag(on)], .wearing) { $0.pauseWhenRemoved == on }
    }

    public func setSpeakToChat(_ on: Bool) throws {
        try write([Mdr.systemGetParam + 2, Mdr.systemSpeakToChat, Self.flag(on), Mdr.off], .chat) { $0.speakToChat == on }
    }

    /// La sensibilité lue est renvoyée telle quelle : le casque n'accepte pas ses écritures de façon fiable.
    public func setChatTimeout(_ timeout: ChatTimeout) throws {
        if state.settings.chatSensitivity == nil { try read(.chatDetails) }
        try write([Mdr.systemGetExtParam + 2, Mdr.systemSpeakToChat, state.settings.chatSensitivity ?? 0, timeout.rawValue],
                  .chatDetails) { $0.chatTimeout == timeout }
    }

    public func setDsee(_ on: Bool) throws {
        try write([Mdr.audioGetParam + 2, Mdr.audioUpscaling, on ? 1 : 0], .dsee) { $0.dsee == on }
    }

    public func setPriority(_ priority: LinkPriority) throws {
        try send([Mdr.audioGetParam + 2, Mdr.audioConnection, priority.rawValue])
        try awaitAck()
        try read(.priority) // le casque notifie un autre type que celui écrit : on relit
    }

    /// Musique de fond et cinéma s'excluent : on éteint l'autre avant d'allumer le mode choisi.
    public func setListening(_ mode: ListeningMode, room: BgmRoom = .small) throws {
        if mode != .bgm, state.settings.bgm != false { try sendBgm(false, room) }
        if mode != .cinema, state.settings.cinema != false { try sendCinema(false) }
        if mode == .bgm { try sendBgm(true, room) }
        if mode == .cinema { try sendCinema(true) }
        try confirm({ $0.settings.bgm == (mode == .bgm) && $0.settings.cinema == (mode == .cinema)
                && (mode != .bgm || $0.settings.bgmRoom == room) }) {
            try self.read(.bgm)
            try self.read(.cinema)
        }
    }

    private func sendBgm(_ on: Bool, _ room: BgmRoom) throws {
        try send([Mdr.audioGetParam + 2, Mdr.audioBgm, Self.flag(on), room.rawValue])
        try awaitAck()
    }

    private func sendCinema(_ on: Bool) throws {
        try send([Mdr.audioGetParam + 2, Mdr.audioCinema, Self.flag(on)])
        try awaitAck()
    }

    public func setAutoPowerOff(_ value: AutoPowerOff) throws {
        try write([Mdr.powerGetParam + 2, Mdr.autoPowerOffWearing, value.rawValue, 0x00], .autoPowerOff) { $0.autoPowerOff == value }
    }

    public func setNoiseButton(_ value: NoiseButton) throws {
        try write([Mdr.ncAsmGetParam + 2, Mdr.ncButton, value.rawValue], .noiseButton) { $0.noiseButton == value }
    }

    public func setVoiceGuidance(_ on: Bool) throws {
        try write([Mdr.voiceGetParam + 2, Mdr.voiceOnOff, Self.flag(on)], .voice) { $0.voiceGuidance == on }
    }

    /// De -2 à +2, sans bip de confirmation.
    public func setVoiceVolume(_ volume: Int) throws {
        let volume = min(max(volume, -2), 2)
        try write([Mdr.voiceGetParam + 2, Mdr.voiceVolume, UInt8(bitPattern: Int8(volume)), Mdr.off], .voiceVolume) { $0.voiceVolume == volume }
    }

    /// Éteint le casque : pas de réponse, la liaison se coupe.
    public func powerOff() throws { try send([Mdr.powerSetStatus, Mdr.powerOff, Mdr.powerOffByUser]) }

    // MARK: Appareils (multipoint)

    public func setPairingMode(_ on: Bool) throws {
        let type = try resolvePairingType()
        try send([Mdr.periGetStatus + 2, type, on ? Mdr.btModeVisible : Mdr.btModeNormal, Mdr.on], table: Mdr.typeTable2)
        try confirm({ $0.pairingMode == on }) {
            try self.get(Mdr.periGetStatus, type, "mode appairage", table: Mdr.typeTable2)
        }
    }

    public func connect(_ address: String) throws { try deviceAction(0x01, address, "connexion") }
    public func disconnect(_ address: String) throws { try deviceAction(0x00, address, "déconnexion") }
    public func unpair(_ address: String) throws { try deviceAction(0x02, address, "oubli") }

    /// Réponse [cmd, type, action, résultat, adresse] : quartet bas du résultat 0 = réussi, 2 = en cours, 3 = occupé.
    private func deviceAction(_ action: UInt8, _ address: String, _ what: String) throws {
        let type = try resolvePairingType()
        try send([Mdr.periSetExtParam, type, action] + (try Self.mac(address)), table: Mdr.typeTable2)
        let reply = try waitFor(what, timeout: timing.deviceAction) {
            $0.type == Mdr.typeTable2 && $0.payload.count >= 4 && Array($0.payload[..<3]) == [Mdr.periNtfyExtParam, type, action]
                && $0.payload[3] & 0x0F != 2
        }
        switch reply[3] & 0x0F {
        case 0: return
        case 3: throw MdrError.unavailable("Le casque est occupé, réessaie dans un instant.")
        default: throw MdrError.unavailable(String(format: "Le casque a refusé la \(what) (code 0x%02X).", reply[3]))
        }
    }

    /// Bascule la lecture vers un appareil déjà connecté au casque.
    public func switchPlayback(to address: String) throws {
        _ = try resolvePairingType()
        try send([Mdr.periSetExtParam, Mdr.periSourceSwitch] + (try Self.mac(address)), table: Mdr.typeTable2)
        let reply = try waitFor("bascule de la lecture", timeout: timing.deviceAction) {
            $0.type == Mdr.typeTable2 && $0.payload.count >= 3 && $0.payload[0] == Mdr.periNtfyExtParam && $0.payload[1] == Mdr.periSourceSwitch
        }
        switch reply[2] {
        case 0: return
        case 2: throw MdrError.unavailable("Bascule impossible : un appel est en cours.")
        case 3: throw MdrError.unavailable("Bascule impossible : l'appareil n'a pas de liaison audio active.")
        case 4: throw MdrError.unavailable("Bascule impossible : l'assistant vocal est prioritaire.")
        default: throw MdrError.unavailable("Le casque a refusé la bascule.")
        }
    }

    /// Avec ou sans classe d'appareil, selon les fonctions de la table 2 annoncées par le casque.
    private func resolvePairingType() throws -> UInt8 {
        if let pairingType { return pairingType }
        try send([Mdr.getProtocolInfo, 0x00])
        let info = try waitFor("informations de protocole", timeout: timing.reply) {
            $0.type == Mdr.typeTable1 && $0.payload.first == Mdr.retProtocolInfo
        }
        guard info.count > 7, info[7] == Mdr.on else { throw MdrError.unsupported("multipoint") }
        try send([Mdr.getSupportFunction, 0x00], table: Mdr.typeTable2)
        let reply = try waitFor("fonctions du casque", timeout: timing.reply) {
            $0.type == Mdr.typeTable2 && $0.payload.first == Mdr.retSupportFunction
        }
        // [cmd, type, nombre, (fonction, priorité)…]
        let functions = Set(stride(from: 3, to: reply.count, by: 2).prefix(reply.count > 2 ? Int(reply[2]) : 0).map { reply[$0] })
        let type: UInt8
        if functions.contains(0x32) || functions.contains(0x33) {
            type = Mdr.periWithClass
        } else if functions.contains(0x30) {
            type = Mdr.periClassic
        } else {
            throw MdrError.unsupported("multipoint")
        }
        pairingType = type
        return type
    }

    // MARK: Réglages

    private enum Setting: CaseIterable {
        case wearing, chat, chatDetails, dsee, bgm, cinema, priority, autoPowerOff, noiseButton, voice, voiceVolume

        /// Commande de lecture, sous-type et table.
        var query: (UInt8, UInt8, UInt8) {
            switch self {
            case .wearing: return (Mdr.systemGetParam, Mdr.systemWearing, Mdr.typeTable1)
            case .chat: return (Mdr.systemGetParam, Mdr.systemSpeakToChat, Mdr.typeTable1)
            case .chatDetails: return (Mdr.systemGetExtParam, Mdr.systemSpeakToChat, Mdr.typeTable1)
            case .dsee: return (Mdr.audioGetParam, Mdr.audioUpscaling, Mdr.typeTable1)
            case .bgm: return (Mdr.audioGetParam, Mdr.audioBgm, Mdr.typeTable1)
            case .cinema: return (Mdr.audioGetParam, Mdr.audioCinema, Mdr.typeTable1)
            case .priority: return (Mdr.audioGetParam, Mdr.audioConnection, Mdr.typeTable1)
            case .autoPowerOff: return (Mdr.powerGetParam, Mdr.autoPowerOffWearing, Mdr.typeTable1)
            case .noiseButton: return (Mdr.ncAsmGetParam, Mdr.ncButton, Mdr.typeTable1)
            case .voice: return (Mdr.voiceGetParam, Mdr.voiceOnOff, Mdr.typeTable2)
            case .voiceVolume: return (Mdr.voiceGetParam, Mdr.voiceVolume, Mdr.typeTable2)
            }
        }
    }

    /// Un réglage que le casque ne connaît pas reste sans réponse : sa valeur reste nil.
    private func read(_ setting: Setting) throws {
        let (command, type, table) = setting.query
        try optional { try get(command, type, "réglage", table: table) }
    }

    private func write(_ payload: [UInt8], _ setting: Setting, until done: @escaping (HeadsetSettings) -> Bool) throws {
        try write(payload, table: setting.query.2, until: { done($0.settings) }, otherwise: { try self.read(setting) })
    }

    private func write(_ payload: [UInt8], table: UInt8 = Mdr.typeTable1, until done: (HeadsetState) -> Bool,
                       otherwise reread: () throws -> Void) throws {
        try send(payload, table: table)
        try awaitAck()
        try confirm(done, otherwise: reread)
    }

    /// Attend que les notifications du casque annoncent l'état voulu ; sinon relit.
    private func confirm(_ done: (HeadsetState) -> Bool, otherwise reread: () throws -> Void) throws {
        let deadline = Self.now + timing.confirm
        while !done(state) {
            do { _ = try readFrames("confirmation", deadline) } catch MdrError.timeout { return try reread() }
        }
    }

    // MARK: Échanges

    /// Une lecture sans réponse n'est pas une panne ; une liaison coupée, si.
    @discardableResult
    private func optional<T>(_ work: () throws -> T) throws -> T? {
        do { return try work() } catch MdrError.timeout { return nil } catch MdrError.unexpected { return nil }
    }

    private func deviceInfo(_ type: UInt8, timeout: TimeInterval) throws -> [UInt8] {
        try send([Mdr.getDeviceInfo, type])
        return try waitFor("identité du casque", timeout: timeout) {
            $0.type == Mdr.typeTable1 && $0.payload.starts(with: [Mdr.retDeviceInfo, type])
        }
    }

    /// Lecture : réponse RET ou notification NTFY du même sous-type. L'état se met à jour dans `observe`.
    @discardableResult
    private func get(_ command: UInt8, _ type: UInt8, _ what: String, table: UInt8 = Mdr.typeTable1) throws -> [UInt8] {
        try send([command, type], table: table)
        return try waitFor(what, timeout: timing.reply) {
            $0.type == table && $0.payload.count >= 3 && $0.payload[1] == type
                && ($0.payload[0] == command + 1 || $0.payload[0] == command + 3)
        }
    }

    /// Une notification peut répondre à une lecture avant l'acquittement : partir sans l'attendre réutiliserait la même
    /// séquence, et le casque ignorerait la commande.
    private func send(_ payload: [UInt8], table: UInt8 = Mdr.typeTable1) throws {
        try awaitAck()
        unacked = true
        Self.trace?(true, table, seq, payload)
        try transport.write(MdrFramer.pack(type: table, seq: seq, payload: payload))
    }

    /// Acquittement de la dernière commande ; sans lui on continue, la relecture tranchera.
    private func awaitAck() throws {
        let deadline = Self.now + timing.confirm
        while unacked {
            do { _ = try readFrames("acquittement", deadline) } catch MdrError.timeout { unacked = false }
        }
    }

    private func waitFor(_ what: String, timeout: TimeInterval, _ accept: (MdrFrame) -> Bool) throws -> [UInt8] {
        let deadline = Self.now + timeout
        while true {
            if let match = try readFrames(what, deadline).first(where: accept) { return match.payload }
        }
    }

    /// Au moins une trame nouvelle, ou `timeout`.
    private func readFrames(_ what: String, _ deadline: TimeInterval) throws -> [MdrFrame] {
        while true {
            let frames = try takeFresh()
            if !frames.isEmpty { return frames }
            let left = deadline - Self.now
            guard left > 0 else { throw MdrError.timeout(what) }
            reader.feed(try transport.read(timeout: left))
        }
    }

    /// Acquitte les trames reçues, écarte les doublons et met l'état à jour.
    private func takeFresh() throws -> [MdrFrame] {
        var fresh: [MdrFrame] = []
        for frame in reader.readAvailable() {
            Self.trace?(false, frame.type, frame.seq, frame.payload)
            if frame.type == Mdr.typeAck {
                seq = frame.seq
                unacked = false
            }
            if frame.isData {
                try transport.write(MdrFramer.pack(type: Mdr.typeAck, seq: 1 &- frame.seq, payload: []))
                if frame == lastData { continue }
                lastData = frame
                observe(frame)
            }
            fresh.append(frame)
        }
        return fresh
    }

    // MARK: Décodage

    private func observe(_ frame: MdrFrame) {
        let p = frame.payload
        guard p.count >= 3 else { return }
        // RET (GET + 1) et NTFY (GET + 3) portent le même contenu.
        func matches(_ get: UInt8, _ type: UInt8) -> Bool { (p[0] == get + 1 || p[0] == get + 3) && p[1] == type }
        let on = p[2] == Mdr.on

        if frame.type == Mdr.typeTable2 {
            if matches(Mdr.voiceGetParam, Mdr.voiceOnOff) {
                state.settings.voiceGuidance = on
            } else if matches(Mdr.voiceGetParam, Mdr.voiceVolume) {
                state.settings.voiceVolume = Int(Int8(bitPattern: p[2]))
            } else if matches(Mdr.periGetParam, Mdr.periWithClass) || matches(Mdr.periGetParam, Mdr.periClassic) {
                if let devices = Self.devices(p, withClass: p[1] == Mdr.periWithClass) { state.devices = devices }
            } else if matches(Mdr.periGetStatus, Mdr.periWithClass) || matches(Mdr.periGetStatus, Mdr.periClassic), p.count >= 4 {
                state.pairingMode = p[2] == Mdr.btModeVisible && p[3] == Mdr.on
            }
            return
        }

        if p[0] == Mdr.logNotify { return observeGesture(p) }

        if matches(Mdr.playGetStatus, Mdr.playControl), p.count >= 4 {
            state.playback = state.playback ?? Playback()
            state.playback?.isPlaying = p[3] == 1
        } else if matches(Mdr.playGetParam, Mdr.playControl) {
            observeNames(p)
        } else if matches(Mdr.powerGetStatus, Mdr.battery), p.count >= 4 {
            state.battery = Battery(level: Int(p[2]), charging: [0: .no, 1: .charging, 3: .charged][p[3]] ?? .unknown)
        } else if matches(Mdr.ncAsmGetParam, Mdr.ncAsmXm6), p.count >= 7 {
            let extended = p.count >= 9
            state.noise = NoiseState(mode: p[3] != 1 ? .off : (p[4] == 0 ? .cancelling : .ambient), level: Int(p[6]),
                                     auto: extended && p[7] == 1, sensitivity: extended ? p[8] : 0)
        } else if matches(Mdr.ncAsmGetParam, Mdr.ncButton) {
            state.settings.noiseButton = NoiseButton(rawValue: p[2])
        } else if matches(Mdr.playGetParam, Mdr.musicVolume) {
            state.volume = Int(p[2])
        } else if matches(Mdr.eqGetParam, Mdr.eqXm6), p.count >= 4 {
            let count = Int(p[3])
            // Une notification sans courbe garde la dernière connue ; la relecture qui suit la complète.
            let bands = count > 0 && p.count >= 4 + count ? p[4..<4 + count].map { Int($0) - Mdr.eqGainOffset } : state.eq?.bands ?? []
            state.eq = EqState(preset: EqPreset(rawValue: p[2]), bands: bands)
        } else if matches(Mdr.powerGetParam, Mdr.autoPowerOffWearing) {
            state.settings.autoPowerOff = AutoPowerOff(rawValue: p[2])
        } else if matches(Mdr.systemGetParam, Mdr.systemWearing) {
            state.settings.pauseWhenRemoved = on
        } else if matches(Mdr.systemGetParam, Mdr.systemSpeakToChat) {
            state.settings.speakToChat = on
        } else if matches(Mdr.systemGetExtParam, Mdr.systemSpeakToChat), p.count >= 4 {
            state.settings.chatSensitivity = p[2]
            state.settings.chatTimeout = ChatTimeout(rawValue: p[3])
        } else if matches(Mdr.audioGetParam, Mdr.audioUpscaling) {
            state.settings.dsee = p[2] == 1
        } else if matches(Mdr.audioGetParam, Mdr.audioBgm) {
            state.settings.bgm = on
            if p.count >= 4 { state.settings.bgmRoom = BgmRoom(rawValue: p[3]) }
        } else if matches(Mdr.audioGetParam, Mdr.audioCinema) {
            state.settings.cinema = on
        } else if matches(Mdr.audioGetParam, Mdr.audioConnection) {
            state.settings.priority = LinkPriority(rawValue: p[2])
        }
    }

    /// [cmd, type, (statut, taille, texte) × 4] : titre, album, artiste, genre. Le statut vaut 2 quand le texte est connu.
    private func observeNames(_ p: [UInt8]) {
        var names: [String?] = []
        var at = 2
        while names.count < 3, at + 2 <= p.count {
            let end = at + 2 + Int(p[at + 1])
            guard end <= p.count else { return }
            let text = String(decoding: p[at + 2..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            names.append(p[at] == 2 && !text.isEmpty ? text : nil)
            at = end
        }
        guard names.count == 3 else { return }
        var playback = state.playback ?? Playback()
        playback.isFromMac = names[0] == "Not Provided"
        (playback.title, playback.album, playback.artist) = (playback.isFromMac ? nil : names[0], names[1], names[2])
        state.playback = playback
    }

    /// Le casque envoie parfois deux fois le même appui du bouton : à moins de 1,8 s d'écart, il compte une fois.
    private func observeGesture(_ p: [UInt8]) {
        let text = String(decoding: p[2...].filter { (32...126).contains($0) }, as: UTF8.self)
        if let touch = TouchGesture(rawValue: text) { onTouch?(touch) }
        guard let gesture = HeadsetGesture(rawValue: text) else { return }
        if let (last, at) = lastGesture, last == gesture, Self.now - at < 1.8 { return }
        lastGesture = (gesture, Self.now)
        onGesture?(gesture)
    }

    /// [cmd, type, nombre, (adresse[17], liaison, classe[3] éventuelle, taille du nom, nom)…, liaison en lecture].
    /// nil si la liste est tronquée.
    static func devices(_ p: [UInt8], withClass: Bool) -> [PairedDevice]? {
        var at = 3
        func take(_ n: Int) -> ArraySlice<UInt8>? {
            guard at + n <= p.count else { return nil }
            defer { at += n }
            return p[at..<at + n]
        }
        var raw: [(String, Int, String)] = []
        for _ in 0..<Int(p[2]) {
            guard let mac = take(Mdr.macLength), let link = take(1)?.first, take(withClass ? 3 : 0) != nil,
                  let size = take(1)?.first, let name = take(Int(size)) else { return nil }
            raw.append((String(decoding: mac, as: UTF8.self).uppercased(), Int(link), String(decoding: name, as: UTF8.self)))
        }
        guard let playing = take(1)?.first else { return nil }
        return raw.map { PairedDevice(address: $0.0, name: $0.2, link: $0.1, isPlaying: $0.1 != 0 && $0.1 == Int(playing)) }
    }

    private static func string(_ reply: [UInt8]) -> String? {
        guard reply.count >= 3, reply.count >= 3 + Int(reply[2]) else { return nil }
        return String(decoding: reply[3..<3 + Int(reply[2])], as: UTF8.self)
    }

    private static func flag(_ on: Bool) -> UInt8 { on ? Mdr.on : Mdr.off }

    private static func mac(_ address: String) throws -> [UInt8] {
        let bytes = Array(address.uppercased().utf8)
        guard bytes.count == Mdr.macLength else { throw MdrError.unexpected("adresse Bluetooth") }
        return bytes
    }
}
