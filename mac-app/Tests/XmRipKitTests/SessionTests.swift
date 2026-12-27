import XCTest
@testable import XmRipKit

final class SessionTests: XCTestCase {
    private func open(_ fake: FakeHeadset, handshake: Bool = true) throws -> MdrSession {
        let session = MdrSession(transport: fake)
        session.timing = .init(reply: 0.15, color: 0.1, confirm: 0.1, deviceAction: 0.3)
        if handshake { try session.handshake() }
        return session
    }

    func testHandshake() throws {
        let session = try open(FakeHeadset(color: 5))
        XCTAssertEqual(session.state.model, "WH-1000XM6")
        XCTAssertEqual(session.state.firmware, "3.1.5")
        XCTAssertEqual(session.state.color, 5)
        XCTAssertEqual(session.state.battery, Battery(level: 64, charging: .no))
        XCTAssertEqual(session.state.noise?.mode, .cancelling)
        XCTAssertEqual(session.state.volume, 12)
    }

    func testSilentColorDoesNotBlock() throws {
        let session = try open(FakeHeadset(color: nil))
        XCTAssertNil(session.state.color)
        XCTAssertEqual(session.state.battery?.level, 64)
    }

    func testKnownIdentityIsNotAskedAgain() throws {
        let fake = FakeHeadset()
        let session = try open(fake, handshake: false)
        var old = HeadsetState()
        (old.model, old.firmware, old.color) = ("WH-1000XM6", "3.1.5", 1)
        session.seed(from: old)
        try session.handshake()
        XCTAssertFalse(fake.requests.contains { $0.first == 0x04 })
    }

    func testMissingBatteryIsAnError() throws {
        let fake = FakeHeadset()
        fake.mute = [[0x22, 0x00]]
        XCTAssertThrowsError(try open(fake)) { XCTAssertEqual($0 as? MdrError, .timeout("batterie")) }
    }

    func testReadsEverySetting() throws {
        let session = try open(FakeHeadset())
        try session.readSettings()
        try session.readEq()
        let s = session.state.settings
        XCTAssertEqual(s.pauseWhenRemoved, true)
        XCTAssertEqual(s.speakToChat, false)
        XCTAssertEqual(s.chatTimeout, .standard)
        XCTAssertEqual(s.dsee, true)
        XCTAssertEqual(s.listeningMode, .standard)
        XCTAssertEqual(s.priority, .quality)
        XCTAssertEqual(s.autoPowerOff, .whenRemoved)
        XCTAssertEqual(s.noiseButton, .all)
        XCTAssertEqual(s.voiceGuidance, true)
        XCTAssertEqual(s.voiceVolume, 0)
        XCTAssertEqual(session.state.eq, EqState(preset: .off, bands: [Int](repeating: 0, count: 10)))
    }

    func testUnknownSettingStaysNil() throws {
        let fake = FakeHeadset()
        fake.mute = [[0xE6, 0x04]]
        let session = try open(fake)
        try session.readSettings()
        XCTAssertNil(session.state.settings.cinema)
        XCTAssertEqual(session.state.settings.voiceVolume, 0, "les lectures suivantes continuent")
    }

    /// Chaque écriture, avec un casque qui notifie puis avec un casque qui se contente d'acquitter.
    func testEveryWrite() throws {
        for notifies in [true, false] {
            let fake = FakeHeadset()
            fake.notifiesWrites = notifies
            let session = try open(fake)
            try session.readSettings()

            try session.setNoise(.ambient, level: 7, auto: true)
            XCTAssertEqual(session.state.noise, NoiseState(mode: .ambient, level: 7, auto: true))
            try session.setNoise(.off)
            XCTAssertEqual(session.state.noise?.mode, .off)
            try session.setVolume(99)
            XCTAssertEqual(session.state.volume, 30)

            try session.setPreset(.heavy)
            XCTAssertEqual(session.state.eq, EqState(preset: .heavy, bands: [4, 3, 2, 1, 0, 0, 0, 0, 1, 1]))
            let curve = [-6, -5, -4, -3, -2, 2, 3, 4, 5, 6]
            try session.setBands(curve)
            XCTAssertEqual(session.state.eq, EqState(preset: .custom, bands: curve))

            try session.setSpeakToChat(true)
            try session.setChatTimeout(.never)
            try session.setDsee(false)
            try session.setPauseWhenRemoved(false)
            try session.setPriority(.stability)
            try session.setAutoPowerOff(.never)
            try session.setNoiseButton(.cancellingAmbient)
            try session.setVoiceGuidance(false)
            try session.setVoiceVolume(-2)
            let s = session.state.settings
            XCTAssertEqual(s.speakToChat, true)
            XCTAssertEqual(s.chatTimeout, .never)
            XCTAssertEqual(s.dsee, false)
            XCTAssertEqual(s.pauseWhenRemoved, false)
            XCTAssertEqual(s.priority, .stability)
            XCTAssertEqual(s.autoPowerOff, .never)
            XCTAssertEqual(s.noiseButton, .cancellingAmbient)
            XCTAssertEqual(s.voiceGuidance, false)
            XCTAssertEqual(s.voiceVolume, -2)
        }
    }

    func testListeningModesExcludeEachOther() throws {
        let session = try open(FakeHeadset())
        try session.readSettings()
        for mode in [ListeningMode.bgm, .cinema, .bgm, .standard] {
            try session.setListening(mode, room: .large)
            XCTAssertEqual(session.state.settings.listeningMode, mode)
            XCTAssertFalse(session.state.settings.bgm == true && session.state.settings.cinema == true)
        }
        XCTAssertEqual(session.state.settings.bgmRoom, .large)
    }

    func testExactBytesSentToTheHeadset() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        try session.setNoise(.cancelling)
        XCTAssertTrue(fake.requests.contains([0x68, 0x19, 1, 1, 0, 0, 0, 0, 0]))
        try session.setNoise(.ambient, level: 20)
        XCTAssertTrue(fake.requests.contains([0x68, 0x19, 1, 1, 1, 0, 20, 0, 0]))
        try session.setVoiceVolume(-1)
        XCTAssertTrue(fake.requests.contains([0x48, 0x20, 0xFF, 1]))
    }

    func testDevices() throws {
        let session = try open(FakeHeadset())
        try session.readDevices()
        XCTAssertEqual(session.state.devices?.map(\.name), ["MacBook Air", "Téléphone", "Tablette"])
        XCTAssertEqual(session.state.devices?.map(\.isPlaying), [true, false, false])
        XCTAssertEqual(session.state.pairingMode, false)
        try session.setPairingMode(true)
        XCTAssertEqual(session.state.pairingMode, true)
        try session.switchPlayback(to: FakeHeadset.phone)
        try session.disconnect(FakeHeadset.mac)
        try session.connect(FakeHeadset.tablet)
        try session.unpair(FakeHeadset.phone)
        try session.readDevices()
        XCTAssertEqual(session.state.devices?.map(\.name), ["MacBook Air", "Tablette"])
        XCTAssertEqual(session.state.devices?.map(\.isConnected), [false, true])
    }

    func testTruncatedDeviceListIsIgnored() {
        XCTAssertNil(MdrSession.devices([0x37, 0x02, 2, 0x41, 0x41], withClass: true))
    }

    func testSpontaneousNotification() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        fake.notify([0x69, 0x19, 1, 1, 1, 0, 9, 0, 0])
        fake.notify([0x25, 0x00, 20, 1])
        try session.drain()
        XCTAssertEqual(session.state.noise, NoiseState(mode: .ambient, level: 9))
        XCTAssertEqual(session.state.battery, Battery(level: 20, charging: .charging))
    }

    /// Le casque renvoie une trame dont il n'a pas vu l'acquittement : elle ne doit pas écraser un état plus récent.
    func testResentFrameIsIgnored() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        let frame = MdrFramer.pack(type: 0x0C, seq: 1, payload: [0xA9, 0x20, 5])
        fake.inject(frame + frame)
        try session.drain()
        XCTAssertEqual(session.state.volume, 5)
        try session.setVolume(9)
        XCTAssertEqual(session.state.volume, 9)
    }

    func testPlayback() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        try session.readPlayback()
        XCTAssertEqual(session.state.playback?.isPlaying, true)
        XCTAssertEqual(session.state.playback?.title, "Clair de lune")
        XCTAssertEqual(session.state.playback?.artist, "Claude Debussy")
        try session.playback(.pause)
        XCTAssertTrue(fake.requests.contains([0xA4, 0x01, 0x00, 0x01]))
        try session.playback(.next)
        try session.drain()
        XCTAssertEqual(session.state.playback?.title, "Gymnopédie n° 1")
        fake.notify([0xA9, 0x01, 1, 0, 1, 0, 1, 0, 1, 0])
        try session.drain()
        XCTAssertNil(session.state.playback?.title)
        fake.notify([0xA9, 0x01, 2, 200, 0x41]) // tronquée : ignorée
        try session.drain()
        XCTAssertEqual(session.state.volume, 12, "le titre ne touche pas au volume")
    }

    func testMacPlaybackIsNotTrustedFromTheHeadset() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        try session.readPlayback()
        fake.notify([0xA9, 0x01, 2, 12] + Array("Not Provided".utf8) + [1, 0, 1, 0, 1, 0])
        try session.drain()
        XCTAssertNil(session.state.playback?.title)
        XCTAssertEqual(session.state.playback?.isFromMac, true)
    }

    func testWhoIsPlaying() {
        func make(_ playing: Bool, _ title: String?, fromMac: Bool = false) -> Playback {
            var p = Playback()
            (p.isPlaying, p.title, p.isFromMac) = (playing, title, fromMac)
            return p
        }
        XCTAssertFalse(Playback.usesMac(headset: make(true, "A"), mac: nil), "le Mac n'a rien en cours")
        XCTAssertFalse(Playback.usesMac(headset: make(true, "A"), mac: make(true, "B")), "le téléphone joue dans le casque")
        XCTAssertFalse(Playback.usesMac(headset: make(true, nil), mac: make(false, "B")), "téléphone sans titre, Mac en pause")
        XCTAssertFalse(Playback.usesMac(headset: make(false, "A"), mac: make(false, "B")), "les deux en pause")
        XCTAssertTrue(Playback.usesMac(headset: make(false, nil), mac: make(true, "B")), "casque resté sur pause")
        XCTAssertTrue(Playback.usesMac(headset: make(false, "A"), mac: make(true, "B")), "téléphone en pause, Mac en lecture")
        XCTAssertTrue(Playback.usesMac(headset: make(true, nil, fromMac: true), mac: make(false, "B")), "Mac en pause, casque en retard")
        XCTAssertTrue(Playback.usesMac(headset: nil, mac: make(false, "B")))
    }

    func testGestures() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        var seen: [HeadsetGesture] = []
        session.onGesture = { seen.append($0) }
        try session.enableGestures()
        XCTAssertTrue(fake.requests.contains([0xC4, 0x01, 0x00]))
        for name in ["keyCustomBtnTwo", "keyCustomBtnTwo", "keyRUpFlick", "keyCustomBtnThree"] {
            fake.notify([0xC9, 0x00] + Array(name.utf8))
        }
        try session.drain()
        XCTAssertEqual(seen, [.doublePress, .triplePress], "répétition et gestes sans action ignorés")
    }

    /// Trames relevées sur le vrai casque : l'action, puis le geste.
    func testTouchGestures() throws {
        let fake = FakeHeadset()
        let session = try open(fake)
        var seen: [TouchGesture] = []
        session.onTouch = { seen.append($0) }
        session.onGesture = { _ in XCTFail("un geste tactile n'est pas un appui du bouton") }
        func send(_ action: String, _ key: String) {
            fake.notify([0xC9, 0x01, 0x00, UInt8(action.utf8.count)] + Array(action.utf8) + [0])
            fake.notify([0xC9, 0x01, UInt8(key.utf8.count)] + Array(key.utf8) + [0, 0])
        }
        send("opPlay", "keyRDoubleTap")
        send("opPause", "keyRDoubleTap")
        send("opNext", "keyRRightFlick")
        send("opPrev", "keyRLeftFlick")
        try session.drain()
        XCTAssertEqual(seen, [.doubleTap, .doubleTap, .forward, .back], "deux doubles appuis de suite comptent deux fois")
    }

    func testPowerOffClosesTheLink() throws {
        let session = try open(FakeHeadset())
        try session.powerOff()
        XCTAssertThrowsError(try { while true { try session.drain() } }()) { XCTAssertEqual($0 as? MdrError, .closed) }
    }

    func testLookFollowsColor() {
        let expected: [Int?: HeadsetLook] = [nil: .black, 1: .black, 2: .silver, 3: .silver, 5: .blue, 6: .pink, 8: .olive, 11: .sand, 99: .black]
        for (color, look) in expected { XCTAssertEqual(HeadsetLook(color: color), look) }
    }
}
