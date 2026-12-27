import Foundation

/// File de commandes vers le casque : une seule session à la fois, gardée ouverte entre deux actions.
///
/// Le casque n'accepte qu'un client de contrôle. Sauf si `keepsConnection` est vrai, la session est donc rendue après
/// `idleLimit` sans action, pour que l'app du téléphone puisse prendre la suite.
///
/// `@unchecked Sendable` : l'état mutable n'est touché que sur `queue`.
public final class HeadsetClient: @unchecked Sendable {
    /// Ouvre la liaison ; appelé sur la file du client. Le booléen autorise les moyens lourds (réveiller la liaison
    /// Bluetooth, la couper pour débloquer le canal) : vrai seulement pour une action de l'utilisateur.
    public typealias Connector = (_ userInitiated: Bool) throws -> MdrTransport

    /// État du casque à chaque changement, et liaison ouverte ou non ; appelés sur le thread principal.
    public var onState: ((HeadsetState) -> Void)?
    public var onLink: ((Bool) -> Void)?
    public var onGesture: ((HeadsetGesture) -> Void)?
    public var onTouch: ((TouchGesture) -> Void)?

    private let queue = DispatchQueue(label: "com.xmrip.headset")
    private let connector: Connector
    private let idleLimit: TimeInterval
    private var timer: DispatchSourceTimer?

    // Tout ce qui suit n'est touché que sur `queue`.
    private var session: MdrSession?
    private var transport: MdrTransport?
    private var last = HeadsetState()
    private var lastUse = Date()
    private var keeps = false
    private var wantsGestures = false

    public init(idleLimit: TimeInterval = 60, connector: @escaping Connector) {
        self.idleLimit = idleLimit
        self.connector = connector
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.3, repeating: 0.3, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.keepAlive() }
        timer.resume()
        self.timer = timer
    }

    deinit { timer?.cancel() }

    public func setKeepsConnection(_ keeps: Bool) { queue.async { self.keeps = keeps } }

    /// Demande au casque d'annoncer ses gestes. Ils n'arrivent que pendant qu'une session est ouverte.
    public func setWantsGestures(_ wants: Bool) {
        queue.async {
            defer { self.wantsGestures = wants }
            guard wants, !self.wantsGestures, let session = self.session else { return }
            do { try session.enableGestures() } catch { self.drop() }
        }
    }

    /// Exécute une action sur le casque, en ouvrant la session au besoin, et renvoie l'état confirmé ensuite.
    /// - Parameter repeatable: faux pour une action à ne pas rejouer si la liaison tombe (extinction, oubli).
    @discardableResult
    public func perform(userInitiated: Bool = true, repeatable: Bool = true,
                        _ action: @escaping (MdrSession) throws -> Void) async throws -> HeadsetState {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                do {
                    try self.run(userInitiated, repeatable, action)
                    done.resume(returning: self.last)
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    /// Rend le casque à un autre client.
    public func release() async {
        await withCheckedContinuation { done in
            queue.async {
                self.drop()
                done.resume()
            }
        }
    }

    /// Oublie tout du casque précédent, avant d'en viser un autre.
    public func reset() async {
        await withCheckedContinuation { done in
            queue.async {
                self.drop()
                self.last = HeadsetState()
                done.resume()
            }
        }
    }

    private func run(_ userInitiated: Bool, _ repeatable: Bool, _ action: (MdrSession) throws -> Void) throws {
        let reused = session != nil
        do {
            try action(open(userInitiated))
        } catch let error as MdrError {
            switch error {
            case .unavailable, .unsupported, .unexpected:
                publish()
                throw error // le casque a répondu : la session est saine
            case .timeout, .closed:
                drop()
                // Une session gardée ouverte peut être morte sans qu'on le sache : on retente une fois sur une neuve.
                guard reused, repeatable else { throw error }
                do {
                    try action(open(userInitiated))
                } catch {
                    drop()
                    throw error
                }
            }
        }
        lastUse = Date()
        publish()
    }

    private func open(_ userInitiated: Bool) throws -> MdrSession {
        if let session { return session }
        let transport = try connector(userInitiated)
        let session = MdrSession(transport: transport)
        session.seed(from: last)
        session.onGesture = { [weak self] gesture in DispatchQueue.main.async { self?.onGesture?(gesture) } }
        session.onTouch = { [weak self] touch in DispatchQueue.main.async { self?.onTouch?(touch) } }
        do {
            try session.handshake()
            if wantsGestures { try session.enableGestures() }
        } catch {
            transport.close()
            throw error
        }
        self.transport = transport
        self.session = session
        lastUse = Date()
        report(link: true)
        publish()
        return session
    }

    private func keepAlive() {
        guard let session else { return }
        if !keeps, Date().timeIntervalSince(lastUse) > idleLimit { return drop() }
        do { try session.drain() } catch { return drop() }
        publish()
    }

    private func drop() {
        guard session != nil else { return }
        transport?.close()
        transport = nil
        session = nil
        report(link: false)
    }

    private func publish() {
        guard let state = session?.state, state != last else { return }
        last = state
        DispatchQueue.main.async { self.onState?(state) }
    }

    private func report(link: Bool) { DispatchQueue.main.async { self.onLink?(link) } }
}
