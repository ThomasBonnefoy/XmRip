import AppKit

/// Lien entre l'app et ses boutons du Centre de contrôle. Ce fichier est compilé dans les deux (voir `build.sh`).
///
/// Les boutons vivent dans un module isolé par macOS, sans accès au Bluetooth. L'app écrit donc son état dans un petit
/// fichier que le module a le droit de lire, et le module envoie ses ordres par notification. L'app répond en écrivant
/// le numéro de l'ordre traité.
struct ControlSnapshot: Codable, Equatable {
    /// Processus de l'app qui a écrit ce fichier : s'il n'existe plus (app quittée ou plantée), le reste est périmé.
    var pid: Int32?
    var isConnected = false
    var battery: Int?
    /// Valeur brute de `NoiseMode`.
    var noise: String?
    var speakToChat: Bool?
    /// Dernier ordre traité.
    var handled: String?

    var isRunning: Bool { pid.flatMap { NSRunningApplication(processIdentifier: $0) } != nil }

    static let directory: URL = {
        // Dans le module, NSHomeDirectory() donnerait son dossier isolé.
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/XmRip", isDirectory: true)
    }()
    private static let file = directory.appendingPathComponent("controls.json")

    static func load() -> ControlSnapshot {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ControlSnapshot.self, from: $0) } ?? ControlSnapshot()
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }
}

enum ControlOrder: String {
    case nextNoise, speakToChatOn, speakToChatOff

    static let notification = Notification.Name("com.xmrip.mac.control")

    /// Une app isolée ne peut joindre que du texte à une notification : « ordre numéro ».
    func post(id: String) {
        DistributedNotificationCenter.default().postNotificationName(Self.notification, object: "\(rawValue) \(id)", userInfo: nil, deliverImmediately: true)
    }

    static func parse(_ notification: Notification) -> (order: ControlOrder, id: String)? {
        let parts = (notification.object as? String ?? "").split(separator: " ")
        guard parts.count == 2, let order = ControlOrder(rawValue: String(parts[0])) else { return nil }
        return (order, String(parts[1]))
    }
}

/// Identifiants des boutons : macOS s'en sert pour retrouver ceux que l'utilisateur a placés, ne pas les changer.
enum ControlKind: String, CaseIterable {
    case noise = "com.xmrip.mac.controls.noise"
    case speakToChat = "com.xmrip.mac.controls.speak-to-chat"
    case battery = "com.xmrip.mac.controls.battery"
}
