import Foundation
import XmRipKit

/// `XmRip --check` : lit tout sur le vrai casque, puis change et remet deux réglages qui ne s'entendent pas (délai de
/// Speak-to-Chat, volume des annonces), et réécrit volume et bruit à l'identique. Affiche le résultat et les durées.
/// À lancer par `open` (voir README) : macOS n'accorde le Bluetooth qu'à une vraie app.
enum Diagnostic {
    static func run() async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let headset = await MainActor.run(body: { HeadsetFinder.best(preferred: UserDefaults.standard.string(forKey: "headset")) }) else {
            print("Aucun casque Sony appairé.")
            return 1
        }
        print("Casque : \(headset.name), connecté au Mac : \(headset.isConnected ? "oui" : "non")")
        let client = HeadsetClient { try RfcommTransport.open(address: headset.address, userInitiated: $0) }
        var failures: Int32 = 0

        @discardableResult
        func step(_ name: String, _ action: @escaping (MdrSession) throws -> Void) async -> HeadsetState? {
            let start = Date()
            do {
                let state = try await client.perform(userInitiated: false, action)
                print(String(format: "ok     %4.0f ms  %@", Date().timeIntervalSince(start) * 1000, name))
                return state
            } catch {
                failures += 1
                print("ÉCHEC            \(name) : \(error.localizedDescription)")
                return nil
            }
        }
        func expect(_ condition: Bool, _ what: String) {
            if !condition { failures += 1 }
            print("\(condition ? "ok    " : "ÉCHEC ")          \(what)")
        }

        await step("connexion et état") { _ in }
        await step("égaliseur") { try $0.readEq() }
        await step("réglages") { try $0.readSettings() }
        await step("lecture en cours") { try $0.readPlayback() }
        await step("annonce des gestes") { try $0.enableGestures() }
        guard let start = await step("appareils", { try $0.readDevices() }) else {
            await client.release()
            return failures
        }
        describe(start)

        if let volume = start.volume {
            let state = await step("volume réécrit (\(volume))") { try $0.setVolume(volume) }
            expect(state?.volume == volume, "volume inchangé")
        }
        if let noise = start.noise {
            let state = await step("bruit réécrit (\(noise.mode.title))") { try $0.setNoise(noise.mode, level: max(noise.level, 1), auto: noise.auto) }
            expect(state?.noise?.mode == noise.mode, "mode de bruit inchangé")
        }
        if let old = start.settings.chatTimeout {
            let new: ChatTimeout = old == .long ? .standard : .long
            expect(await step("délai Speak-to-Chat changé", { try $0.setChatTimeout(new) })?.settings.chatTimeout == new, "nouveau délai confirmé")
            expect(await step("délai Speak-to-Chat remis", { try $0.setChatTimeout(old) })?.settings.chatTimeout == old, "ancien délai confirmé")
        }
        if let old = start.settings.voiceVolume {
            let new = old == -1 ? 0 : -1
            expect(await step("volume des annonces changé", { try $0.setVoiceVolume(new) })?.settings.voiceVolume == new, "nouveau volume confirmé")
            expect(await step("volume des annonces remis", { try $0.setVoiceVolume(old) })?.settings.voiceVolume == old, "ancien volume confirmé")
        }
        let end = await step("relecture de tout") { try $0.refreshStatus(); try $0.readSettings(); try $0.readEq() }
        expect(end?.settings == start.settings && end?.eq == start.eq && end?.volume == start.volume && end?.noise == start.noise,
               "casque dans son état de départ")
        await client.release()
        await step("réouverture après avoir rendu le casque") { _ in }
        await client.release()
        print(failures == 0 ? "Tout est bon." : "\(failures) échec(s).")
        return failures
    }

    /// `--listen [secondes]` : affiche les trames brutes, titre demandé toutes les 10 s et gestes activés. Ne change aucun réglage.
    static func listen(seconds: Int) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let headset = await MainActor.run(body: { HeadsetFinder.best(preferred: UserDefaults.standard.string(forKey: "headset")) }) else {
            print("Aucun casque Sony appairé.")
            return 1
        }
        let start = Date()
        logFrames()
        let client = HeadsetClient { try RfcommTransport.open(address: headset.address, userInitiated: $0) }
        client.setKeepsConnection(true)
        client.setWantsGestures(true)
        while Date().timeIntervalSince(start) < Double(seconds) {
            do { try await client.perform(userInitiated: false) { try $0.readPlayback() } } catch { print("ÉCHEC \(error.localizedDescription)") }
            try? await Task.sleep(for: .seconds(10))
        }
        await client.release()
        return 0
    }

    /// `--log` : l'app normale, avec les trames sur la sortie standard. Elles contiennent les adresses des appareils.
    static func logFrames() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let start = Date()
        MdrSession.trace = { sent, type, seq, payload in
            let text = String(decoding: payload.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
            print(String(format: "%6.2f %@ %02X/%d ", Date().timeIntervalSince(start), sent ? ">" : "<", type, seq)
                  + payload.map { String(format: "%02X", $0) }.joined(separator: " ") + "  " + text)
        }
    }

    private static func describe(_ s: HeadsetState) {
        print("""
        ---
        \(s.model ?? "?") · firmware \(s.firmware ?? "?") · couleur \(s.color.map(String.init) ?? "?")
        Batterie \(s.battery.map { "\($0.level) % (\($0.caption))" } ?? "?") · volume \(s.volume.map(String.init) ?? "?")
        Lecture \(s.playback.map { "\($0.isPlaying ? "en cours" : "en pause") · \($0.title ?? "sans titre") · \($0.artist ?? "?") · \($0.album ?? "?")" } ?? "?")
        Bruit \(s.noise.map { "\($0.mode) niveau \($0.level) auto \($0.auto)" } ?? "?")
        Égaliseur \(s.eq.map { "\($0.preset.map { "\($0)" } ?? "inconnu") \($0.bands)" } ?? "?")
        Réglages \(s.settings)
        Appareils \(s.devices?.map { "\($0.name) [\($0.link)\($0.isPlaying ? ", lecture" : "")]" }.joined(separator: ", ") ?? "?") · appairage \(s.pairingMode.map(String.init) ?? "?")
        ---
        """)
    }
}
