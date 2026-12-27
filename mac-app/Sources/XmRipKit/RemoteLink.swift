import Foundation

/// Gestes de la zone tactile qui pilotent la musique ; valeurs : les noms que le casque annonce.
///
/// Le casque les envoie lui-même au Mac comme une télécommande Bluetooth (AVRCP). L'annonce n'est qu'une copie : agir
/// dessus sans vérifier ferait le geste deux fois.
public enum TouchGesture: String, CaseIterable, Sendable {
    case doubleTap = "keyRDoubleTap", forward = "keyRRightFlick", back = "keyRLeftFlick"
}

/// Santé de la télécommande Bluetooth entre le casque et le Mac, d'après le journal de `bluetoothd`.
///
/// À chaque changement de lecture, un casque à l'écoute se réabonne aussitôt (moins d'une demi-seconde). Il arrive
/// qu'il cesse de le faire : il joue toujours le son du Mac, mais plus aucun de ses gestes n'arrive, jusqu'à la
/// connexion suivante. Vu avec et sans XmRip ; cause inconnue.
public struct RemoteLink: Sendable {
    /// Ce qu'il faut demander à `/usr/bin/log`, en style `compact`.
    public static let predicate = """
    process == "bluetoothd" AND category == "Server.Remote" AND (eventMessage BEGINSWITH "\(command)" \
    OR eventMessage BEGINSWITH "\(subscription)" OR eventMessage BEGINSWITH "\(change)" OR eventMessage BEGINSWITH "\(connection)")
    """
    private static let command = "Received AVRCP"
    private static let subscription = "Registering 'playback status changed'"
    private static let change = "[RemoteMediaInfoMac] playbackState is"
    private static let connection = "RemoteClient connect confirm"

    /// Premier changement de lecture auquel le casque n'a pas réagi.
    private var unanswered: Date?
    private var lastCommand: Date?
    /// Au moins une ligne reconnue. Sinon le journal est muet ou macOS a changé ses textes : on ne sait rien.
    public private(set) var isKnown = false

    public init() {}

    /// Une ligne du journal : « 2026-12-24 21:13:35.721 Df bluetoothd[…] […:Server.Remote] message ».
    public mutating func observe(line: String) {
        guard let date = Self.formatter.date(from: String(line.prefix(23))),
              let end = line.range(of: ":Server.Remote] ")?.upperBound else { return }
        let message = line[end...]
        if message.hasPrefix(Self.change) {
            unanswered = unanswered ?? date
        } else if message.hasPrefix(Self.subscription) || message.hasPrefix(Self.connection) {
            unanswered = nil
        } else if message.hasPrefix(Self.command) {
            (unanswered, lastCommand) = (nil, date)
        } else {
            return
        }
        isKnown = true
    }

    /// Le casque n'écoute plus le Mac.
    public func isDeaf(at now: Date = Date()) -> Bool { unanswered.map { now.timeIntervalSince($0) > 1 } ?? false }

    /// Le Mac a reçu une commande du casque depuis cette date.
    public func heard(since date: Date) -> Bool { lastCommand.map { $0 >= date } ?? false }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
}
