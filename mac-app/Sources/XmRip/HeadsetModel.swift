import AppKit
import IOBluetooth
import Observation
import OSLog
import ServiceManagement
import WidgetKit
import XmRipKit

/// État affiché par la fenêtre et par le menu, et actions sur le casque.
@MainActor @Observable
final class HeadsetModel: NSObject {
    private(set) var state = HeadsetState() { didSet { publishControls() } }
    private(set) var headset: KnownHeadset? { didSet { publishControls() } }
    private(set) var headsets: [KnownHeadset] = []
    /// Une session de contrôle est ouverte avec le casque.
    private(set) var isLinked = false
    private(set) var pending = 0
    var message: String?

    var keepsConnection: Bool { didSet { store(keepsConnection, "keepsConnection"); updateHold() } }
    /// Action du Mac pour chaque geste ; un geste sans action n'y est pas.
    var gestureActions: [HeadsetGesture: GestureAction] {
        didSet {
            for gesture in HeadsetGesture.allCases { defaults.set(gestureActions[gesture]?.stored, forKey: gesture.rawValue) }
            updateHold()
        }
    }
    private(set) var lastGesture: String?
    /// Exécuter les gestes tactiles quand la télécommande Bluetooth du casque ne les transmet plus au Mac.
    var rescuesTouch: Bool { didSet { store(rescuesTouch, "rescuesTouch"); updateHold() } }
    private(set) var lastRescue: String?
    private var macPlayback: Playback?
    /// Lecture à afficher : celle du Mac ou celle du téléphone, selon qui joue.
    var playback: Playback? { usesMac ? macPlayback : state.playback }
    private var usesMac: Bool { Playback.usesMac(headset: state.playback, mac: macPlayback) }
    var showsMenuBar: Bool { didSet { store(showsMenuBar, "showsMenuBar") } }
    var showsConnection: Bool { didSet { store(showsConnection, "showsConnection") } }
    var warnsLowBattery: Bool { didSet { store(warnsLowBattery, "warnsLowBattery") } }

    let isDemo: Bool
    /// La démo a ses propres préférences : elle ne touche pas à celles du vrai casque.
    private let defaults: UserDefaults
    let macAddress: String?

    @ObservationIgnored private var client: HeadsetClient!
    @ObservationIgnored private var target: Target
    @ObservationIgnored private let bubble = Bubble()
    @ObservationIgnored private var lowBattery = LowBatteryWatch()
    /// La connexion en cours a déjà eu sa bulle, ou existait avant l'app.
    @ObservationIgnored private var connectionSeen = false
    @ObservationIgnored private var refreshTimer: Timer?
    /// Ce que voient les boutons du Centre de contrôle ; nil si cette instance ne les sert pas.
    @ObservationIgnored private var controls: ControlSnapshot?
    /// Boutons qui montrent peut-être un ancien état.
    @ObservationIgnored private var staleControls = Set(ControlKind.allCases)
    /// Bouton dont on exécute l'ordre : macOS le redessinera de lui-même à la fin.
    @ObservationIgnored private var busyControl: ControlKind?
    @ObservationIgnored private var holdTimer: Timer?
    @ObservationIgnored private var holdFailures = 0
    @ObservationIgnored private var nextHoldAttempt = Date.distantPast
    @ObservationIgnored private let systemLog = SystemLog()
    /// Dernière pause faite à la place du casque : le double appui suivant doit relancer le Mac.
    @ObservationIgnored private var rescuePause = Date.distantPast
    /// Sans elle, macOS endort l'app sans fenêtre et les gestes arrivent en retard.
    @ObservationIgnored private var activity: NSObjectProtocol?
    private static let log = Logger(subsystem: "com.xmrip.mac", category: "gestes")
    private static let batteryLog = Logger(subsystem: "com.xmrip.mac", category: "batterie")

    /// Adresse du casque visé, lue par la file du client pendant que l'interface peut en changer.
    private final class Target: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        var address: String? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    init(demoColor: UInt8? = nil, demoBattery: UInt8 = 64) {
        let defaults = demoColor == nil ? UserDefaults.standard : UserDefaults(suiteName: "com.xmrip.mac.demo") ?? .standard
        self.defaults = defaults
        defaults.register(defaults: ["showsMenuBar": true, "rescuesTouch": true, "showsConnection": true, "warnsLowBattery": true])
        rescuesTouch = defaults.bool(forKey: "rescuesTouch")
        keepsConnection = defaults.bool(forKey: "keepsConnection")
        showsMenuBar = defaults.bool(forKey: "showsMenuBar")
        showsConnection = defaults.bool(forKey: "showsConnection")
        warnsLowBattery = defaults.bool(forKey: "warnsLowBattery")
        gestureActions = Dictionary(uniqueKeysWithValues: HeadsetGesture.allCases.compactMap { gesture in
            defaults.string(forKey: gesture.rawValue).flatMap(GestureAction.init(stored:)).map { (gesture, $0) }
        })
        isDemo = demoColor != nil
        macAddress = isDemo ? "AA:BB:CC:DD:EE:01" : HeadsetFinder.macAddress
        let target = Target()
        self.target = target
        super.init()

        client = HeadsetClient { userInitiated in
            if let demoColor { return FakeHeadset(color: demoColor, battery: demoBattery) }
            guard let address = target.address else { throw MdrError.unavailable("Aucun casque Sony appairé à ce Mac.") }
            return try RfcommTransport.open(address: address, userInitiated: userInitiated)
        }
        client.onState = { [weak self] new in
            MainActor.assumeIsolated { if let self, self.pending == 0 { self.apply(new) } }
        }
        client.onLink = { [weak self] linked in MainActor.assumeIsolated { self?.isLinked = linked } }

        client.onGesture = { [weak self] gesture in MainActor.assumeIsolated { self?.handle(gesture) } }
        client.onTouch = { [weak self] touch in MainActor.assumeIsolated { self?.check(touch) } }

        // La démo ne sert les boutons que si on le demande : ils sont ceux du vrai casque.
        if !isDemo || CommandLine.arguments.contains("--controls") { serveControls() }
        findHeadset()
        updateHold()
        if isDemo {
            showConnection()
            refreshAll(userInitiated: false)
            return
        }
        connectionSeen = isConnected
        IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
        if let device = IOBluetoothDevice(addressString: target.address ?? "") { watchDisconnection(of: device) }
        if isConnected { refreshAll(userInitiated: false) }
        refreshTimer = .scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshInBackground() }
        }
        holdTimer = .scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reopenIfHeld() }
        }
    }

    var isConnected: Bool { headset?.isConnected ?? false }
    var name: String { state.model ?? headset?.name ?? "Casque" }
    var look: HeadsetLook { HeadsetLook(color: state.color ?? defaults.object(forKey: "color") as? Int) }

    // MARK: Casque visé

    private func findHeadset() {
        if isDemo {
            headset = KnownHeadset(address: "AA:BB:CC:DD:EE:FF", name: "WH-1000XM6", isConnected: true)
            headsets = [headset!]
            return
        }
        headsets = HeadsetFinder.paired()
        headset = HeadsetFinder.best(preferred: defaults.string(forKey: "headset"))
        target.address = headset?.address
    }

    func choose(_ address: String) {
        guard address != headset?.address else { return }
        defaults.set(address, forKey: "headset")
        defaults.removeObject(forKey: "color")
        Task {
            await client.reset()
            state = HeadsetState()
            lowBattery = LowBatteryWatch()
            findHeadset()
            connectionSeen = isConnected
            if isConnected { refreshAll(userInitiated: false) }
        }
    }

    @objc nonisolated private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        MainActor.assumeIsolated {
            findHeadset()
            guard let headset, headset.isConnected, device.addressString.map(Self.normalized) == headset.address else { return }
            watchDisconnection(of: device)
            if !connectionSeen { showConnection() }
            // Le service de contrôle n'est pas prêt dès la connexion audio.
            Task {
                try? await Task.sleep(for: .seconds(3))
                if self.isConnected { self.refreshAll(userInitiated: false) }
            }
        }
    }

    @objc nonisolated private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        notification.unregister()
        MainActor.assumeIsolated {
            findHeadset()
            if device.addressString.map(Self.normalized) == headset?.address { connectionSeen = false }
        }
    }

    private func watchDisconnection(of device: IOBluetoothDevice) {
        guard device.isConnected() else { return }
        device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
    }

    private static func normalized(_ address: String) -> String {
        address.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    // MARK: Liaison gardée ouverte

    /// Les gestes n'arrivent que si la session reste ouverte.
    var holdsConnection: Bool { keepsConnection || needsGestures }
    var needsGestures: Bool { rescuesTouch || !gestureActions.isEmpty }

    private func updateHold() {
        client.setKeepsConnection(holdsConnection || isDemo)
        client.setWantsGestures(needsGestures)
        if controls != nil || (rescuesTouch && !isDemo) { systemLog.start() } else { systemLog.stop() }
        if !isDemo {
            if holdsConnection {
                activity = activity ?? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Gestes du casque")
            } else if let old = activity {
                ProcessInfo.processInfo.endActivity(old)
                activity = nil
            }
        }
        (holdFailures, nextHoldAttempt) = (0, .distantPast)
        reopenIfHeld()
    }

    /// Reprend la liaison perdue, de moins en moins souvent si un autre client la tient (15 s, 30 s, … 4 min).
    private func reopenIfHeld() {
        guard holdsConnection, !isDemo, isConnected, !isLinked, pending == 0, Date() >= nextHoldAttempt else { return }
        Task {
            do {
                try await client.perform(userInitiated: false) { _ in }
                holdFailures = 0
            } catch {
                nextHoldAttempt = Date(timeIntervalSinceNow: 15 * pow(2, Double(min(holdFailures, 4))))
                holdFailures += 1
            }
        }
    }

    private func handle(_ gesture: HeadsetGesture) {
        guard let action = gestureActions[gesture] else { return }
        lastGesture = "\(gesture.title) à \(Date().formatted(date: .omitted, time: .standard)) : \(action.title.lowercased())"
        switch action {
        case .playPause: togglePlayback()
        case .next: skip(.next)
        case .previous: skip(.previous)
        case .open(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                guard let error else { return }
                Task { @MainActor in self.message = "Ouverture impossible : \(error.localizedDescription)" }
            }
        }
    }

    /// Le casque vient d'annoncer un geste tactile. S'il l'a aussi transmis au Mac, il n'y a rien à faire.
    private func check(_ touch: TouchGesture) {
        guard rescuesTouch, !isDemo else { return }
        let start = Date()
        Task {
            // Liaison coupée : inutile d'attendre une commande qui ne viendra pas.
            let deaf = systemLog.link.isDeaf()
            if !deaf { try? await Task.sleep(for: .seconds(0.4)) }
            let heard = systemLog.link.heard(since: start.addingTimeInterval(-1))
            Self.log.notice("\(touch.rawValue, privacy: .public) : reçu par le Mac \(heard), liaison coupée \(deaf), journal lisible \(self.systemLog.link.isKnown)")
            guard !heard, systemLog.link.isKnown else { return }
            await rescue(touch)
        }
    }

    private func rescue(_ touch: TouchGesture) async {
        await refreshMacPlayback()
        // Le Mac joue, ou c'est nous qui l'avons mis en pause ; sinon le geste est peut-être pour le téléphone.
        guard let mac = macPlayback, mac.isPlaying || Date().timeIntervalSince(rescuePause) < 600 || usesMac else { return }
        let command: PlaybackCommand
        switch touch {
        case .doubleTap: command = mac.isPlaying ? .pause : .play
        case .forward: command = .next
        case .back: command = .previous
        }
        let accepted = await MacPlayer.send(command)
        Self.log.notice("rattrapage \(touch.rawValue, privacy: .public) : commande \(command.rawValue), acceptée \(accepted)")
        guard accepted else { return }
        if touch == .doubleTap { rescuePause = command == .pause ? Date() : .distantPast }
        let names: [PlaybackCommand: String] = [.pause: "pause", .play: "lecture", .next: "piste suivante", .previous: "piste précédente"]
        lastRescue = "Dernier geste rattrapé à \(Date().formatted(date: .omitted, time: .standard)) : \(names[command]!)"
        try? await Task.sleep(for: .seconds(0.7)) // le temps que le lecteur change d'état ou de morceau
        await refreshMacPlayback()
    }

    // MARK: Lectures

    func refreshAll(userInitiated: Bool = true) {
        run(userInitiated: userInitiated) {
            try $0.refreshStatus()
            try $0.readPlayback()
            try $0.readEq()
            try $0.readSettings()
        }
    }

    func readDevices() { run { try $0.readDevices() } }

    /// Batterie de la barre des menus et de l'alerte. Relue même sur une liaison ouverte : rien ne garantit que le casque
    /// annonce chaque baisse. Sans liaison, on ouvre une session le temps de lire, puis on rend le casque au téléphone.
    private func refreshInBackground() {
        findHeadset()
        guard isConnected, pending == 0 else { return }
        let wasLinked = isLinked, known = state.battery?.level ?? -1
        Task {
            if let new = try? await client.perform(userInitiated: false, { try $0.refreshStatus() }) {
                Self.batteryLog.notice("relue \(new.battery?.level ?? -1) %, connue \(known) %, liaison déjà ouverte \(wasLinked)")
                if pending == 0 { apply(new) }
            }
            if !holdsConnection, !wasLinked, pending == 0 { await client.release() }
        }
    }

    /// Rend le casque avant de quitter, sinon il garde le canal occupé.
    func shutDown() async {
        systemLog.stop()
        await client.release()
        if controls != nil { save(ControlSnapshot()) }
    }

    func releaseHeadset() { Task { await client.release() } }

    // MARK: Écritures : l'interface montre tout de suite l'état voulu, puis celui que le casque confirme.

    func setNoise(_ mode: NoiseMode, level: Int? = nil, auto: Bool? = nil) {
        Task { await applyNoise(mode, level: level, auto: auto) }
    }

    private func applyNoise(_ mode: NoiseMode, level: Int? = nil, auto: Bool? = nil) async {
        let level = level ?? ambientLevel, auto = auto ?? state.noise?.auto ?? false
        if mode == .ambient { defaults.set(level, forKey: "ambientLevel") }
        await perform(userInitiated: true, repeatable: true, {
            $0.noise = NoiseState(mode: mode, level: mode == .ambient ? level : 0, auto: mode == .ambient && auto)
        }) { try $0.setNoise(mode, level: level, auto: auto) }
    }

    /// Hors du mode ambiant le casque annonce 0 : on garde le dernier niveau choisi.
    var ambientLevel: Int {
        if let noise = state.noise, noise.mode == .ambient, noise.level > 0 { return noise.level }
        return defaults.object(forKey: "ambientLevel") as? Int ?? 10
    }

    func setVolume(_ volume: Int) {
        if volume > 0 { defaults.set(volume, forKey: "volumeBeforeMute") }
        run({ $0.volume = volume }) { try $0.setVolume(volume) }
    }

    func togglePlayback() {
        Task {
            await refreshMacPlayback()
            let play = !(playback?.isPlaying ?? false)
            if usesMac {
                macPlayback?.isPlaying = play
                await sendToMac(play ? .play : .pause)
            } else {
                await perform(userInitiated: true, repeatable: true, { $0.playback?.isPlaying = play }) { try $0.playback(play ? .play : .pause) }
            }
        }
    }

    /// Jamais rejoué après une coupure : la piste sauterait deux fois.
    func skip(_ command: PlaybackCommand) {
        Task {
            await refreshMacPlayback()
            if usesMac { await sendToMac(command) } else { await perform(userInitiated: true, repeatable: false, nil) { try $0.playback(command) } }
        }
    }

    func refreshMacPlayback() async {
        guard !isDemo else { return }
        let new = await MacPlayer.current()
        if macPlayback != new { macPlayback = new }
    }

    private func sendToMac(_ command: PlaybackCommand) async {
        guard await MacPlayer.send(command) else {
            // macOS refuse : on repasse par le casque, comme pour le téléphone.
            return await perform(userInitiated: true, repeatable: false, nil) { try $0.playback(command) }
        }
        try? await Task.sleep(for: .seconds(0.7)) // le temps que le lecteur change d'état ou de morceau
        await refreshMacPlayback()
    }

    func toggleMute() {
        guard let volume = state.volume else { return }
        if volume > 0 {
            defaults.set(volume, forKey: "volumeBeforeMute")
            run({ $0.volume = 0 }) { try $0.setVolume(0) }
        } else {
            setVolume(defaults.object(forKey: "volumeBeforeMute") as? Int ?? 8)
        }
    }

    func setPreset(_ preset: EqPreset) { run({ $0.eq?.preset = preset }) { try $0.setPreset(preset) } }
    func setBands(_ bands: [Int]) { run({ $0.eq = EqState(preset: .custom, bands: bands) }) { try $0.setBands(bands) } }

    func setListening(_ mode: ListeningMode, room: BgmRoom? = nil) {
        let room = room ?? state.settings.bgmRoom ?? .small
        run({ $0.settings.bgm = mode == .bgm; $0.settings.cinema = mode == .cinema; $0.settings.bgmRoom = room }) {
            try $0.setListening(mode, room: room)
        }
    }

    /// Réglage simple : même valeur pour l'affichage immédiat et pour l'écriture.
    func set<T>(_ path: WritableKeyPath<HeadsetSettings, T?>, _ value: T, _ write: @escaping (MdrSession, T) throws -> Void) {
        run({ $0.settings[keyPath: path] = value }) { try write($0, value) }
    }

    func setPairingMode(_ on: Bool) { run({ $0.pairingMode = on }) { try $0.setPairingMode(on) } }

    func powerOff() {
        Task {
            await perform(userInitiated: true, repeatable: false, nil) { try $0.powerOff() }
            await client.release()
        }
    }

    func deviceAction(repeatable: Bool = true, _ action: @escaping (MdrSession) throws -> Void) {
        run(repeatable: repeatable) {
            try action($0)
            try $0.readDevices()
        }
    }

    private func run(userInitiated: Bool = true, repeatable: Bool = true, _ expected: ((inout HeadsetState) -> Void)? = nil,
                     _ action: @escaping (MdrSession) throws -> Void) {
        Task { await perform(userInitiated: userInitiated, repeatable: repeatable, expected, action) }
    }

    private func perform(userInitiated: Bool, repeatable: Bool, _ expected: ((inout HeadsetState) -> Void)?,
                         _ action: @escaping (MdrSession) throws -> Void) async {
        let before = state
        expected?(&state)
        pending += 1
        do {
            let new = try await client.perform(userInitiated: userInitiated, repeatable: repeatable, action)
            pending -= 1
            if pending == 0 { apply(new) }
            message = nil
        } catch {
            pending -= 1
            if pending == 0 { state = before }
            findHeadset()
            if userInitiated { message = error.localizedDescription }
        }
    }

    private func apply(_ new: HeadsetState) {
        if state != new { state = new }
        if let color = new.color { defaults.set(color, forKey: "color") }
        if !isConnected { findHeadset() }
        guard let battery = new.battery else { return }
        bubble.update(battery: battery)
        if lowBattery.shouldWarn(battery), warnsLowBattery {
            showBubble(battery.level <= LowBatteryWatch.levels[0] ? "Batterie très faible" : "Batterie faible", battery, for: .seconds(6))
        }
    }

    // MARK: Bulle

    private func showConnection() {
        connectionSeen = true
        guard showsConnection else { return }
        // `state` garde la batterie de la fois d'avant : on attend celle que macOS reçoit, puis celle du casque.
        showBubble("Connecté", nil)
        guard !isDemo, let name = headset?.name else { return }
        Task {
            while bubble.isVisible {
                if let battery = SystemBattery.read(name: name) { return bubble.update(battery: battery) }
                try? await Task.sleep(for: .seconds(0.3))
            }
        }
    }

    private func showBubble(_ message: String, _ battery: Battery?, for duration: Duration = .seconds(4)) {
        bubble.show(Bubble.Content(title: name, message: message, battery: battery, look: look), for: duration)
    }

    // MARK: Centre de contrôle

    private func serveControls() {
        controls = ControlSnapshot.load()
        systemLog.onControlShown = { [weak self] kind in
            guard let self, self.staleControls.remove(kind) != nil else { return }
            self.redraw(kind)
        }
        DistributedNotificationCenter.default().addObserver(forName: ControlOrder.notification, object: nil, queue: .main) { [weak self] notification in
            guard let (order, id) = ControlOrder.parse(notification) else { return }
            MainActor.assumeIsolated { self?.obey(order, id) }
        }
    }

    private func obey(_ order: ControlOrder, _ id: String) {
        Task {
            // Sans casque, le bouton affiche « Non connecté » : on ne va pas le réveiller pour autant.
            if isConnected {
                busyControl = order == .nextNoise ? .noise : .speakToChat
                switch order {
                case .nextNoise:
                    let next: [NoiseMode: NoiseMode] = [.cancelling: .ambient, .ambient: .off, .off: .cancelling]
                    await applyNoise(state.noise.flatMap { next[$0.mode] } ?? .cancelling)
                case .speakToChatOn, .speakToChatOff:
                    let on = order == .speakToChatOn
                    await perform(userInitiated: true, repeatable: true, { $0.settings.speakToChat = on }) { try $0.setSpeakToChat(on) }
                }
            }
            busyControl = nil
            guard var snapshot = controls else { return }
            snapshot.handled = id
            save(snapshot)
        }
    }

    /// Écrit l'état pour les boutons s'il a changé, et demande à macOS de les redessiner.
    ///
    /// macOS ignore la demande si le Centre de contrôle est fermé, et ne relit rien à l'ouverture : on la refait donc
    /// quand le bouton apparaît. Panneau ouvert, il redessine tout de suite, puis au plus une fois toutes les 5 s.
    private func publishControls() {
        guard let old = controls else { return }
        let new = ControlSnapshot(pid: getpid(), isConnected: isConnected, battery: state.battery?.level, noise: state.noise?.mode.rawValue,
                                  speakToChat: state.settings.speakToChat, handled: old.handled)
        if new != old { save(new) }
    }

    private func save(_ snapshot: ControlSnapshot) {
        let old = controls
        controls = snapshot
        snapshot.save()
        for kind in ControlKind.allCases {
            let changed: Bool
            switch kind {
            case .noise: changed = old?.noise != snapshot.noise
            case .speakToChat: changed = old?.speakToChat != snapshot.speakToChat
            case .battery: changed = old?.battery != snapshot.battery
            }
            if changed || old?.isConnected != snapshot.isConnected || old?.pid != snapshot.pid {
                staleControls.insert(kind)
                if kind != busyControl { redraw(kind) }
            }
        }
    }

    private func redraw(_ kind: ControlKind) {
        if #available(macOS 26.0, *) { ControlCenter.shared.reloadControls(ofKind: kind.rawValue) }
    }

    // MARK: Mac

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                message = "Ouverture automatique impossible : \(error.localizedDescription)"
            }
        }
    }

    private func store(_ value: Bool, _ key: String) { defaults.set(value, forKey: key) }
}
