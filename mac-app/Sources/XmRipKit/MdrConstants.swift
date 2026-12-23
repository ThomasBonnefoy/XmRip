import Foundation

/// Constantes du protocole MDR v2 utilisées par l'app Mac. Mêmes valeurs que `MdrConstants.kt` (app Android), qui
/// documente les essais faits sur le casque ; issues de libmdr (mos9527/SonyHeadphonesClient, MIT).
public enum Mdr {
    public static let serviceUUID = "956c7b26-d49a-4ba8-b03f-b17d393cb6e2"

    // Trames
    static let start: UInt8 = 0x3E
    static let end: UInt8 = 0x3C
    static let escape: UInt8 = 0x3D

    static let typeAck: UInt8 = 0x01
    static let typeTable1: UInt8 = 0x0C
    static let typeTable2: UInt8 = 0x0E

    // Commandes : pour une famille, RET = GET + 1, SET = GET + 2, NTFY = GET + 3.
    static let getProtocolInfo: UInt8 = 0x00
    static let retProtocolInfo: UInt8 = 0x01
    static let getDeviceInfo: UInt8 = 0x04
    static let retDeviceInfo: UInt8 = 0x05
    static let getSupportFunction: UInt8 = 0x06
    static let retSupportFunction: UInt8 = 0x07
    static let powerGetStatus: UInt8 = 0x22
    static let powerSetStatus: UInt8 = 0x24
    static let powerGetParam: UInt8 = 0x26
    static let eqGetParam: UInt8 = 0x56
    static let ncAsmGetParam: UInt8 = 0x66
    static let playGetParam: UInt8 = 0xA6
    static let playGetStatus: UInt8 = 0xA2
    static let playSetStatus: UInt8 = 0xA4
    /// Journal d'événements du casque : une fois activé, il annonce les gestes en texte.
    static let logSetStatus: UInt8 = 0xC4
    static let logNotify: UInt8 = 0xC9
    static let audioGetParam: UInt8 = 0xE6
    static let systemGetParam: UInt8 = 0xF6
    static let systemGetExtParam: UInt8 = 0xFA
    // Table 2
    static let periGetStatus: UInt8 = 0x32
    static let periGetParam: UInt8 = 0x36
    static let periSetExtParam: UInt8 = 0x3C
    static let periNtfyExtParam: UInt8 = 0x3D
    static let voiceGetParam: UInt8 = 0x46

    // Types d'information sur l'appareil
    static let infoModel: UInt8 = 0x01
    static let infoFirmware: UInt8 = 0x02
    static let infoSeriesAndColor: UInt8 = 0x03

    // Sous-types par famille
    static let battery: UInt8 = 0x00
    static let powerOff: UInt8 = 0x03
    static let powerOffByUser: UInt8 = 0x01
    static let autoPowerOffWearing: UInt8 = 0x05
    static let eqXm6: UInt8 = 0x04
    static let ncAsmXm6: UInt8 = 0x19
    static let ncButton: UInt8 = 0x30
    static let playControl: UInt8 = 0x01
    static let musicVolume: UInt8 = 0x20
    static let audioConnection: UInt8 = 0x00
    static let audioUpscaling: UInt8 = 0x01
    static let audioCinema: UInt8 = 0x04
    static let audioBgm: UInt8 = 0x09
    static let systemWearing: UInt8 = 0x01
    static let systemSpeakToChat: UInt8 = 0x0C
    static let voiceOnOff: UInt8 = 0x01
    static let voiceVolume: UInt8 = 0x20
    static let periClassic: UInt8 = 0x00
    static let periSourceSwitch: UInt8 = 0x01
    static let periWithClass: UInt8 = 0x02

    /// Marche / arrêt de la v2, inversé : 0 = activé. Le DSEE et le contrôle du bruit, eux, utilisent 1 = activé.
    static let on: UInt8 = 0x00
    static let off: UInt8 = 0x01

    static let btModeNormal: UInt8 = 0x00
    static let btModeVisible: UInt8 = 0x01

    public static let volumeMax = 30
    public static let ambientMax = 20
    public static let eqBandCount = 10
    public static let eqGainRange = -6...6
    static let eqGainOffset = 6
    static let macLength = 17
}
