import Foundation
import XmRipKit

/// Suit dans le journal de macOS ce qu'aucune API ne donne : la télécommande Bluetooth du casque, et l'ouverture du
/// Centre de contrôle. Il faut un compte administrateur ; sinon le journal reste muet et `link.isKnown` faux.
@MainActor
final class SystemLog {
    private(set) var link = RemoteLink()
    /// Un bouton de l'app vient d'apparaître à l'écran.
    var onControlShown: ((ControlKind) -> Void)?
    private var stream: Process?
    private var isRunning = false
    /// Lignes reçues en direct pendant la lecture de l'heure passée, à traiter après elle ; nil ensuite.
    private var backlog: [String]?

    func start() {
        guard !isRunning else { return }
        isRunning = true
        backlog = []
        follow()
        // L'heure passée aussi : la liaison est peut-être déjà coupée.
        launch(["show", "--last", "1h", "--predicate", RemoteLink.predicate], read: { $0.link.observe(line: $1) }) { [weak self] in
            guard let self else { return }
            let lines = self.backlog ?? []
            self.backlog = nil
            lines.forEach { self.link.observe(line: $0) }
        }
    }

    func stop() {
        isRunning = false
        stream?.terminate()
        stream = nil
    }

    private static let shown = "Visibility did change: Visible"
    private static let controlShown = """
    process == "chronod" AND category == "controlSession" AND eventMessage CONTAINS "com.xmrip.mac.controls" AND eventMessage CONTAINS "\(shown)"
    """

    private func follow() {
        guard isRunning else { return }
        stream = launch(["stream", "--predicate", "(\(RemoteLink.predicate)) OR (\(Self.controlShown))"], read: { log, line in
            if log.backlog == nil { log.link.observe(line: line) } else { log.backlog?.append(line) }
            guard line.contains(Self.shown), let kind = ControlKind.allCases.first(where: { line.contains(":\($0.rawValue):") }) else { return }
            log.onControlShown?(kind)
        }) { [weak self] in
            // Ne s'arrête pas de lui-même en temps normal : on ne le relance pas en boucle.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { self?.follow() } }
        }
    }

    /// Lance `log` et lit ses lignes au fil de l'eau ; `ended` est appelé à la fin, même si le lancement échoue.
    @discardableResult
    private func launch(_ arguments: [String], read: @escaping @MainActor (SystemLog, String) -> Void,
                        ended: @escaping @MainActor () -> Void) -> Process? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = arguments + ["--style", "compact"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            DispatchQueue.main.async { MainActor.assumeIsolated { ended() } }
            return nil
        }
        Thread.detachNewThread {
            var rest = Data()
            while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
                rest += data
                guard let end = rest.lastIndex(of: 0x0A) else { continue }
                let lines = String(decoding: rest[..<end], as: UTF8.self).components(separatedBy: "\n")
                rest = Data(rest[(end + 1)...])
                DispatchQueue.main.async { MainActor.assumeIsolated { lines.forEach { read(self, $0) } } }
            }
            process.waitUntilExit()
            DispatchQueue.main.async { MainActor.assumeIsolated { ended() } }
        }
        return process
    }
}
