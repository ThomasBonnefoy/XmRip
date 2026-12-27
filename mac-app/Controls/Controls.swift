import AppIntents
import AppKit
import SwiftUI
import WidgetKit

/// Boutons XmRip du Centre de contrôle (macOS 26 et plus).
@main
struct Controls: WidgetBundle {
    var body: some Widget {
        NoiseControl()
        SpeakToChatControl()
        BatteryControl()
    }
}

struct SnapshotProvider: ControlValueProvider {
    let previewValue = ControlSnapshot(pid: getpid(), isConnected: true, battery: 80, noise: "cancelling", speakToChat: false)

    func currentValue() async throws -> ControlSnapshot { ControlSnapshot.load() }
}

private extension ControlSnapshot {
    /// Pourquoi l'état du casque n'est pas connu, ou nil si tout va bien.
    var problem: String? { !isRunning ? "XmRip fermée" : !isConnected ? "Non connecté" : nil }

    /// Icône de batterie remplie au quart le plus proche.
    var batterySymbol: String {
        guard problem == nil, let battery else { return "headphones.slash" }
        return "battery.\(min(max((battery + 12) / 25, 0), 4) * 25)percent"
    }

    /// Mode de bruit en cours, et son symbole.
    var noiseLook: (title: String, symbol: String) {
        if let problem { return (problem, "headphones.slash") }
        switch noise {
        case "cancelling": return ("Réduction", "waveform.slash")
        case "ambient": return ("Ambiant", "ear")
        case "off": return ("Désactivé", "circle.slash")
        default: return ("Pas encore lu", "headphones")
        }
    }
}

struct NoiseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.noise.rawValue, provider: SnapshotProvider()) { snapshot in
            ControlWidgetButton(action: NextNoiseIntent()) {
                Label { Text("Bruit"); Text(snapshot.noiseLook.title) } icon: { Image(systemName: snapshot.noiseLook.symbol) }
            }
        }
        .displayName("Bruit du casque")
        .description("Passe de la réduction de bruit au son ambiant, puis à désactivé.")
    }
}

struct SpeakToChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.speakToChat.rawValue, provider: SnapshotProvider()) { snapshot in
            ControlWidgetToggle("Speak-to-Chat", isOn: snapshot.problem == nil && snapshot.speakToChat == true, action: SpeakToChatIntent()) { isOn in
                Label(isOn ? "Activé" : "Désactivé", systemImage: isOn ? "bubble.left.fill" : "bubble.left")
            }
        }
        .displayName("Speak-to-Chat")
        .description("Met la musique en pause quand tu parles.")
    }
}

/// Icône toujours blanche : macOS n'accepte une couleur que sur un interrupteur allumé, dont toute la case devient blanche.
struct BatteryControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: ControlKind.battery.rawValue, provider: SnapshotProvider()) { snapshot in
            ControlWidgetButton(action: OpenXmRipIntent()) {
                Label { Text("XM6"); Text(snapshot.problem ?? snapshot.battery.map { "\($0) %" } ?? "Pas encore lu") } icon: { Image(systemName: snapshot.batterySymbol) }
            }
        }
        .displayName("Batterie du casque")
        .description("Affiche la batterie et ouvre XmRip.")
    }
}

struct NextNoiseIntent: AppIntent {
    static let title: LocalizedStringResource = "Changer le mode de bruit du casque"

    func perform() async throws -> some IntentResult {
        try await XmRipApp.send(.nextNoise)
        return .result()
    }
}

struct SpeakToChatIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Régler Speak-to-Chat"
    @Parameter(title: "Activé") var value: Bool

    func perform() async throws -> some IntentResult {
        try await XmRipApp.send(value ? .speakToChatOn : .speakToChatOff)
        return .result()
    }
}

struct OpenXmRipIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir XmRip"

    func perform() async throws -> some IntentResult {
        try await XmRipApp.open(inFront: true)
        return .result()
    }
}

/// L'app qui contient ce module.
enum XmRipApp {
    struct NoAnswer: LocalizedError { var errorDescription: String? { "XmRip n'a pas répondu." } }

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.xmrip.mac").isEmpty }

    static func open(inFront: Bool) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = inFront
        // XmRip.app/Contents/PlugIns/XmRipControls.appex
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    /// Envoie l'ordre et attend qu'il soit traité, pour que le bouton affiche ensuite le bon état.
    static func send(_ order: ControlOrder) async throws {
        if !isRunning {
            try await open(inFront: false)
            // Le temps de lire le casque : sans cela l'app ne connaît pas le mode en cours.
            try await wait(upTo: 8) { $0.isRunning && (!$0.isConnected || $0.noise != nil) }
        }
        let id = UUID().uuidString
        order.post(id: id)
        try await wait(upTo: 5) { $0.handled == id }
    }

    private static func wait(upTo seconds: Double, _ condition: (ControlSnapshot) -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while !condition(ControlSnapshot.load()) {
            guard Date() < end else { throw NoAnswer() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
