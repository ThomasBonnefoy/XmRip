import Foundation

public enum NoiseMode: String, CaseIterable, Sendable { case off, cancelling, ambient }

public struct NoiseState: Equatable, Sendable {
    public var mode: NoiseMode
    /// Niveau annoncé par le casque : 0 hors du mode ambiant.
    public var level: Int
    public var auto: Bool
    var sensitivity: UInt8

    public init(mode: NoiseMode, level: Int, auto: Bool = false, sensitivity: UInt8 = 0) {
        self.mode = mode
        self.level = level
        self.auto = auto
        self.sensitivity = sensitivity
    }
}

public enum Charging: Equatable, Sendable { case no, charging, charged, unknown }

public struct Battery: Equatable, Sendable {
    public var level: Int
    public var charging: Charging

    public init(level: Int, charging: Charging) {
        self.level = level
        self.charging = charging
    }
}

public enum EqPreset: UInt8, CaseIterable, Sendable {
    case off = 0x00, heavy = 0x30, clear = 0x31, hard = 0x32, soft = 0x33, custom = 0xA0
}

public struct EqState: Equatable, Sendable {
    /// nil pour un préréglage que l'app ne connaît pas.
    public var preset: EqPreset?
    /// Gains en dB, graves en premier.
    public var bands: [Int]

    public init(preset: EqPreset?, bands: [Int]) {
        self.preset = preset
        self.bands = bands
    }
}

public enum ListeningMode: Int, CaseIterable, Sendable { case standard, bgm, cinema }
public enum BgmRoom: UInt8, CaseIterable, Sendable { case small, middle, large }
public enum ChatTimeout: UInt8, CaseIterable, Sendable { case short, standard, long, never }
public enum LinkPriority: UInt8, CaseIterable, Sendable { case quality, stability }
public enum AutoPowerOff: UInt8, CaseIterable, Sendable { case whenRemoved = 0x10, never = 0x11 }
public enum NoiseButton: UInt8, CaseIterable, Sendable { case all = 1, cancellingAmbient, cancellingOff, ambientOff }

/// Réglages du casque ; nil tant que la valeur n'a pas été lue (ou que le casque ne la connaît pas).
public struct HeadsetSettings: Equatable, Sendable {
    public var pauseWhenRemoved: Bool?
    public var speakToChat: Bool?
    public var chatTimeout: ChatTimeout?
    var chatSensitivity: UInt8?
    public var dsee: Bool?
    public var bgm: Bool?
    public var bgmRoom: BgmRoom?
    public var cinema: Bool?
    public var priority: LinkPriority?
    public var autoPowerOff: AutoPowerOff?
    public var noiseButton: NoiseButton?
    public var voiceGuidance: Bool?
    public var voiceVolume: Int?

    public var listeningMode: ListeningMode? {
        if bgm == true { return .bgm }
        if cinema == true { return .cinema }
        return bgm == nil && cinema == nil ? nil : .standard
    }
}

public struct PairedDevice: Equatable, Identifiable, Sendable {
    public let address: String
    public let name: String
    /// 0 si l'appareil n'est pas connecté, sinon son numéro de liaison.
    public let link: Int
    public let isPlaying: Bool
    public var id: String { address }
    public var isConnected: Bool { link != 0 }
}

/// Morceau en cours, tel que l'appareil qui joue l'annonce au casque.
public struct Playback: Equatable, Sendable {
    public var isPlaying = false
    public var title: String?
    public var artist: String?
    public var album: String?
    /// Le casque a reçu « Not Provided », que seul macOS envoie : c'est un Mac qui joue, et `isPlaying` n'est pas fiable.
    public var isFromMac = false

    public init() {}

    /// Qui joue vraiment ? Le casque connaît bien la lecture du téléphone, mais mal celle du Mac.
    public static func usesMac(headset: Playback?, mac: Playback?) -> Bool {
        guard let mac else { return false }
        guard let headset, !headset.isFromMac else { return true }
        if headset.isPlaying, headset.title != nil { return false }
        return mac.isPlaying || (!headset.isPlaying && headset.title == nil)
    }
}

public enum PlaybackCommand: UInt8, Sendable { case pause = 0x01, next = 0x02, previous = 0x03, play = 0x07 }

/// Gestes du bouton de bruit que le casque annonce sans les utiliser lui-même ; valeurs : les noms qu'il envoie.
public enum HeadsetGesture: String, CaseIterable, Sendable { case doublePress = "keyCustomBtnTwo", triplePress = "keyCustomBtnThree" }

/// Tout ce que l'on sait du casque, tenu à jour par les réponses et par les notifications spontanées.
public struct HeadsetState: Equatable, Sendable {
    public var model: String?
    public var firmware: String?
    public var color: Int?
    public var battery: Battery?
    public var noise: NoiseState?
    public var volume: Int?
    public var playback: Playback?
    public var eq: EqState?
    public var settings = HeadsetSettings()
    public var devices: [PairedDevice]?
    public var pairingMode: Bool?

    public init() {}
}

/// Photo à afficher selon la couleur annoncée (même table que `HeadsetLook.kt`). Seul le noir est vérifié sur un
/// casque ; un code inconnu donne le noir.
public enum HeadsetLook: String, Sendable {
    case black, silver, blue, pink, olive, sand

    public init(color: Int?) {
        switch color {
        case 2, 3: self = .silver
        case 5: self = .blue
        case 6: self = .pink
        case 8, 9: self = .olive
        case 7, 10, 11, 12, 13: self = .sand
        default: self = .black
        }
    }
}
