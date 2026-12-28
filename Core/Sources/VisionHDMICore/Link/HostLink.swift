// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation
import Network

/// Settings for the Mac's side of the link.
public struct LinkOptions: Sendable {
    public var discovery: LinkDiscovery
    /// Shown on the headset while pairing. Use the Mac's model, not its computer
    /// name, because that often holds a person's name.
    public var displayName: String
    /// How long a code stays valid.
    public var pairingWindowSeconds: Double
    /// How long a new connection has to say who it is before it's closed.
    public var introductionSeconds: Double
    /// How many connections may wait to say who they are. A new one closes the oldest.
    public var maximumUnintroduced: Int

    var protocolVersion = VisionHDMICore.protocolVersion
    /// How long past its planned end a test may run before it counts as failed.
    var testLimitMarginSeconds = 15.0

    public init(
        discovery: LinkDiscovery = .bonjour,
        displayName: String = "Mac",
        pairingWindowSeconds: Double = 120,
        introductionSeconds: Double = 10,
        maximumUnintroduced: Int = 16
    ) {
        self.discovery = discovery
        self.displayName = displayName
        self.pairingWindowSeconds = pairingWindowSeconds
        self.introductionSeconds = introductionSeconds
        self.maximumUnintroduced = maximumUnintroduced
    }
}

/// The Mac's side of the link. Several headsets can pair and stay connected at once.
public actor HostLink {
    /// Read this in one place. See `LinkEvent`.
    public nonisolated let events: AsyncStream<LinkEvent>

    public private(set) var state: LinkState = .notPaired
    public private(set) var pairingWindow: PairingWindow?
    /// The ports in use. Set once the listeners are up.
    public var pairedPort: UInt16? { newestKeyID.flatMap { keys[$0]?.port } }
    public private(set) var pairingPort: UInt16?
    /// The port for sound streams, told to headsets in the Mac's facts.
    public var soundPort: UInt16? { newestKeyID.flatMap { keys[$0]?.soundPort } }

    /// The port that listens for the headset holding the key with this public
    /// id, once it is up.
    public func pairedPort(forKey id: String) -> UInt16? { keys[id]?.port }

    /// The headsets paired with this Mac, the one paired last at the end.
    public var pairedHeadsets: [PairedHeadset] {
        keys.keys.sorted { ($0 == newestKeyID ? 1 : 0, $0) < ($1 == newestKeyID ? 1 : 0, $1) }.map { id in
            PairedHeadset(
                id: id, sharesOldKey: keys[id]?.storeID == Self.sharedKeyStoreID,
                isConnected: connections.values.contains { $0.peer != nil && $0.kind == .paired(id) })
        }
    }

    /// Each paired headset has a key of its own, and each key its own two
    /// listeners, so a connection is known by the key it had to hold to get in.
    private enum ListenerKind: Sendable, Hashable {
        /// For the headset holding this key (named by its public id).
        case paired(String)
        case pairing
        /// Only for sound streams, with its traffic marked as voice.
        case sound(String)

        var isPaired: Bool { if case .paired = self { true } else { false } }
        var isSound: Bool { if case .sound = self { true } else { false } }
        /// The public id of the key this listener asks for.
        var keyID: String? {
            switch self {
            case .paired(let id), .sound(let id): id
            case .pairing: nil
            }
        }
    }

    /// One paired headset's key, and where the Mac listens for it.
    private struct PairedKey {
        /// Where the key is kept in the key store.
        let storeID: String
        let key: Data
        var listener: NWListener?
        var soundListener: NWListener?
        var port: UInt16?
        var soundPort: UInt16?
    }

    private enum Input: Sendable {
        case accepted(NWConnection, ListenerKind, windowID: UUID?)
        case listener(NWListener.State, NWEndpoint.Port?, ListenerKind, ObjectIdentifier?)
        case channel(UUID, SecureChannel.Event)
        case pairingKeySent(UUID, Bool)
        /// This Mac's network links changed: which are Wi-Fi, cable or something else.
        case network([String: NetworkLink.Kind])
    }

    private struct Connection {
        let channel: SecureChannel
        let kind: ListenerKind
        /// The pairing window this connection came in by.
        let windowID: UUID?
        let acceptedAt: ContinuousClock.Instant
        /// Closes it if it never says who it is.
        let introductionLimit: Task<Void, Never>
        var isReady = false
        var peer: LinkPeer?
        /// True once it sent a hello or asked to carry test data.
        var hasIntroduced = false
    }

    private struct PendingTest {
        let id = UUID()
        let peerID: UUID
        let continuation: CheckedContinuation<NetworkTestResult, any Error>
        var limit: Task<Void, Never>?
    }

    /// The one pairing under way in the open window. See `PairingExchange`.
    private struct Exchange {
        let connectionID: UUID
        let share = PairingExchange.Share()
        let commitment: Data
        var headsetKey: Data?
        var headsetNonce: Data?
        var code: String?
        var matchedInHeadset = false
        var keySent = false
        /// The public id of the key made for this headset, once made.
        var keyID: String?
    }

    /// The one key every headset shared, before each had its own. A Mac that
    /// still holds it goes on taking the headsets paired then.
    private static let sharedKeyStoreID = "host"
    private static let headsetKeyPrefix = "headset-"
    /// Marks a key that was forgotten but could not be deleted, by its public
    /// id. See `forgetHeadset`.
    private static let forgottenPrefix = "forgotten-"

    private let keyStore: any PairingKeyStore
    private var options: LinkOptions
    private let eventSink: AsyncStream<LinkEvent>.Continuation
    private let inputs: AsyncStream<Input>.Continuation

    private var facts: SetupFacts
    private var headsetRequest = HeadsetRequest.none
    private var soundStreamHandler: (@Sendable (SoundStreamSender) -> Void)?
    private var soundStreams: [UUID: SoundStreamSender] = [:]
    /// Sound going in datagrams, by the paired connection that asked for it.
    private var soundDatagramSenders: [UUID: SoundStreamSender] = [:]
    /// Every paired headset's key, by its public id (`PairingSecrets.keyID`).
    private var keys: [String: PairedKey] = [:]
    /// The key paired last. A fixed port, which only one listener can have, is its.
    private var newestKeyID: String?
    private var pairingListener: NWListener?
    private var readyWaiters: [ListenerKind: [CheckedContinuation<Bool, Never>]] = [:]
    private var readyLimits: [ListenerKind: Task<Void, Never>] = [:]
    /// Identifies the open pairing window. A connection belongs to one window only.
    private var currentWindowID: UUID?
    private var exchange: Exchange?
    private var windowExpiresAt: Date?
    private var connections: [UUID: Connection] = [:]
    /// The link the last test's data left by, until its result arrives.
    private var testInterface: String?
    /// Connections with a finished hello, oldest first.
    private var peerOrder: [UUID] = []
    private var expiryTask: Task<Void, Never>?
    private var pendingTest: PendingTest?
    private var isRunning = false
    /// Watches this Mac's links while it's found by Bonjour, for `cableOnly`.
    private var networkWatch: NWPathMonitor?
    /// The Vision Pro is let in over the cable only: see `CableChoice`.
    private var cableOnly = false
    private var wifiNames: Set<String> = []

    public init(keyStore: any PairingKeyStore, facts: SetupFacts, options: LinkOptions = LinkOptions()) {
        self.keyStore = keyStore
        self.facts = facts
        self.options = options
        (events, eventSink) = AsyncStream.makeStream()
        let (stream, inputs) = AsyncStream<Input>.makeStream()
        self.inputs = inputs
        Task { [weak self] in
            for await input in stream {
                await self?.handle(input)
            }
        }
    }

    deinit {
        inputs.finish()
        eventSink.finish()
    }

    /// Starts listening if a headset has paired before. With no pairing yet it
    /// uses no network at all, so the Local Network prompt can wait until the
    /// person chooses to pair.
    public func start() async {
        isRunning = true
        watchNetwork()
        do {
            let stored = try keyStore.allKeys()
            let forgotten = Set(stored.compactMap { $0.id.hasPrefix(Self.forgottenPrefix) ? String($0.id.dropFirst(Self.forgottenPrefix.count)) : nil })
            for stored in stored where stored.id == Self.sharedKeyStoreID || stored.id.hasPrefix(Self.headsetKeyPrefix) {
                let id = PairingSecrets.keyID(for: stored.key)
                // Forgotten earlier: never listened for. Deleted now if this run can.
                if forgotten.contains(id) {
                    if (try? keyStore.deleteKey(id: stored.id)) != nil {
                        try? keyStore.deleteKey(id: Self.forgottenPrefix + id)
                    }
                    continue
                }
                if keys[id] == nil { keys[id] = PairedKey(storeID: stored.id, key: stored.key) }
            }
        } catch {
            setState(.failed(.keyStorageFailed))
            return
        }
        guard !keys.isEmpty else {
            setState(.notPaired)
            return
        }
        if newestKeyID == nil { newestKeyID = keys.keys.sorted().last }
        var waiting: [ListenerKind] = []
        for id in keys.keys.sorted() where keys[id]?.listener == nil {
            startPairedListener(keyID: id)
            waiting.append(.paired(id))
        }
        for kind in waiting { _ = await waitUntilReady(kind) }
    }

    public func stop() {
        isRunning = false
        networkWatch?.cancel()
        networkWatch = nil
        closePairingWindow()
        for id in Array(keys.keys) { stopListeners(keyID: id) }
        connections.values.forEach { $0.channel.close() }
        failPendingTest()
        setState(keys.isEmpty ? .notPaired : .searching)
    }

    /// Removes every headset's key. Each will need pairing again.
    public func forgetPairing() throws {
        for id in Array(keys.keys) { try forgetHeadset(id) }
        setState(.notPaired)
    }

    /// Removes one headset's key, by its public id, and closes that headset's
    /// connections. The others stay paired and connected. Headsets paired
    /// before each had its own key share one, and go together.
    ///
    /// A key the store won't delete is marked forgotten instead, and never
    /// listened for again. On a Mac that happens to a key in the login Keychain
    /// made by a build with another signature: this build may read it, but
    /// not delete it (found in a headset trial, 26 Nov 2026). The mark is
    /// this build's own, and a later start deletes the key when it can.
    public func forgetHeadset(_ id: String) throws {
        guard let held = keys[id] else { return }
        do {
            try keyStore.deleteKey(id: held.storeID)
        } catch {
            let status = (error as? KeychainError).map { String($0.status) } ?? "?"
            LinkLog.logger.notice("Mac couldn't delete a headset's key (\(status, privacy: .public)): marking it forgotten")
            do {
                try keyStore.save(StoredPairingKey(id: Self.forgottenPrefix + id, key: Data([1])))
            } catch {
                throw LinkFailure.keyStorageFailed
            }
        }
        stopListeners(keyID: id)
        keys[id] = nil
        if newestKeyID == id { newestKeyID = keys.keys.sorted().last }
        for connection in connections.values where connection.kind.keyID == id {
            connection.channel.close()
        }
        if let pending = pendingTest, connections[pending.peerID]?.kind.keyID == id { failPendingTest() }
        if keys.isEmpty { setState(.notPaired) }
    }

    /// Stops listening for one key's headset.
    private func stopListeners(keyID id: String) {
        keys[id]?.listener?.cancel()
        keys[id]?.listener = nil
        keys[id]?.port = nil
        stopSoundListener(keyID: id)
    }

    /// Everyone connected right now, oldest first.
    public var connectedPeers: [LinkPeer] {
        peerOrder.compactMap { connections[$0]?.peer }
    }

    /// Replaces what this Mac tells headsets, and sends it to any connected now.
    public func updateFacts(_ facts: SetupFacts) {
        self.facts = facts
        broadcastFacts()
    }

    public func sendTestResults(_ results: TestResults) {
        broadcast(.testResult(results))
    }

    /// Asks every headset to show something for the Mac's current step. A
    /// headset that connects later is told when it says hello.
    /// Called with each sound stream a headset opens. The Mac app captures the
    /// card's sound into it until it ends. With no handler, streams are refused.
    public func setSoundStreamHandler(_ handler: (@Sendable (SoundStreamSender) -> Void)?) {
        soundStreamHandler = handler
    }

    public func setHeadsetRequest(_ request: HeadsetRequest) {
        guard request != headsetRequest else { return }
        headsetRequest = request
        broadcast(.headsetRequest(request))
    }

    /// Sends this Mac's Remote Play sign-in and pairings to one paired
    /// headset, the one that connected last, and waits for its answer. They
    /// are secrets, so they go to one device, not to every one connected.
    ///
    /// The headset asks its person first, so the answer can take a while.
    ///
    /// - Returns: Whether the headset took them; nil when none is connected
    ///   or it gave no answer in two minutes.
    public func sendRemotePlayHandover(_ text: String) async -> Bool? {
        guard handover == nil, let peer = connectedPeers.last, let channel = connections[peer.id]?.channel else { return nil }
        return await withCheckedContinuation { continuation in
            let asked = UUID()
            handover = (asked, peer.id, continuation)
            channel.send(.remotePlayHandover(text))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                await self?.answerHandover(asked: asked, taken: nil)
            }
        }
    }

    private var handover: (asked: UUID, peerID: UUID, continuation: CheckedContinuation<Bool?, Never>)?

    private func answerHandover(asked: UUID? = nil, peerID: UUID? = nil, taken: Bool?) {
        guard let waiting = handover, asked == nil || asked == waiting.asked, peerID == nil || peerID == waiting.peerID else { return }
        handover = nil
        waiting.continuation.resume(returning: taken)
    }

    private func broadcast(_ message: LinkMessage) {
        for connection in connections.values where connection.peer != nil {
            connection.channel.send(message)
        }
    }

    // MARK: Pairing

    /// Opens pairing. The window has no code until a Vision Pro joins; then
    /// `pairingWindowChanged` brings the code to show, and the person at the Mac
    /// answers with `confirmPairingCode()` or `closePairingWindow()`. After one
    /// headset pairs, or when the time runs out, the window closes. Open it
    /// again for another headset.
    @discardableResult
    public func openPairingWindow() async throws -> PairingWindow {
        closePairingWindow()
        let windowID = UUID()
        currentWindowID = windowID
        let port = listenerPort(for: .pairing)
        let name = options.discovery == .bonjour ? options.displayName : nil
        guard let listener = makeListener(.pairing, key: PairingSecrets.pairingTransportKey, identity: PairingSecrets.pairingIdentity, port: port, serviceName: name, windowID: windowID) else {
            currentWindowID = nil
            throw LinkFailure.couldNotStartPairing
        }
        pairingListener = listener
        guard await waitUntilReady(.pairing) else {
            closePairingWindow()
            throw LinkFailure.couldNotStartPairing
        }

        let window = PairingWindow(code: nil, expiresAt: restartExpiry())
        pairingWindow = window
        eventSink.yield(.pairingWindowChanged(window))
        return window
    }

    /// Gives the open window its full time from now, and returns when it ends.
    private func restartExpiry() -> Date {
        let seconds = options.pairingWindowSeconds
        let expiresAt = Date().addingTimeInterval(seconds)
        windowExpiresAt = expiresAt
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.closePairingWindow()
        }
        return expiresAt
    }

    public func closePairingWindow() {
        closeWindow(keeping: nil)
    }

    /// The person at the Mac says the code shown is the one in the Vision Pro.
    /// That press is what proves the Vision Pro to this Mac, so only now is the
    /// long-term key sent, sealed so that only the device whose key made the
    /// code can read it. Does nothing with no code showing.
    public func confirmPairingCode() {
        guard pairingWindow != nil, var current = exchange, !current.keySent, current.code != nil,
              let headsetKey = current.headsetKey, let headsetNonce = current.headsetNonce,
              let channel = connections[current.connectionID]?.channel else { return }
        let id = current.connectionID
        guard let sealingKey = PairingExchange.sealingKey(
            mine: current.share.privateKey, theirs: headsetKey,
            headsetKey: headsetKey, headsetNonce: headsetNonce,
            macKey: current.share.publicKey, macNonce: current.share.nonce
        ) else {
            channel.close()
            return
        }
        // A key is made and saved here, once a person has vouched for the
        // Vision Pro. It is this headset's alone, so it can be forgotten
        // without the others.
        let key = PairingSecrets.generateLongTermKey()
        let keyID = PairingSecrets.keyID(for: key)
        let storeID = Self.headsetKeyPrefix + keyID
        do {
            try keyStore.save(StoredPairingKey(id: storeID, key: key))
        } catch {
            closePairingWindow()
            eventSink.yield(.pairingFinished(.keyStorageFailed))
            return
        }
        keys[keyID] = PairedKey(storeID: storeID, key: key)
        current.keyID = keyID
        guard let sealed = PairingExchange.seal(key, with: sealingKey) else {
            closePairingWindow()
            eventSink.yield(.pairingFinished(.keyStorageFailed))
            return
        }
        current.keySent = true
        exchange = current
        let sink = inputs
        channel.send(.pairingKey(sealed)) { sent in
            sink.yield(.pairingKeySent(id, sent))
        }
    }

    /// Nothing that came in by a window stays open past it. The one connection
    /// kept is still receiving the key.
    private func closeWindow(keeping kept: UUID?) {
        expiryTask?.cancel()
        expiryTask = nil
        exchange = nil
        windowExpiresAt = nil
        pairingListener?.cancel()
        pairingListener = nil
        pairingPort = nil
        currentWindowID = nil
        for (id, connection) in connections where connection.kind == .pairing && id != kept {
            connection.channel.close()
        }
        guard pairingWindow != nil else { return }
        pairingWindow = nil
        eventSink.yield(.pairingWindowChanged(nil))
    }

    private func handlePairing(_ message: LinkMessage, id: UUID, connection: Connection) {
        let channel = connection.channel
        // Before anything is sent, so a connection from an old window learns nothing.
        guard pairingWindow != nil, connection.windowID != nil, connection.windowID == currentWindowID else {
            channel.close()
            return
        }
        switch message {
        case .hello(let version, _, _):
            guard !connection.hasIntroduced else { return }
            introduced(id)
            // The Mac's facts are not sent here: nothing has proven this device yet.
            channel.send(.hello(protocolVersion: options.protocolVersion, role: .mac, facts: SetupFacts()))
            guard version == options.protocolVersion else {
                closeAfterReply(channel)
                eventSink.yield(.pairingFinished(.versionMismatch))
                return
            }
        case .pairingCommit(let commitment):
            // One pairing at a time: a second device waits for the next window.
            guard connection.hasIntroduced, exchange == nil, commitment.count == SHA256.byteCount else {
                channel.close()
                return
            }
            let started = Exchange(connectionID: id, commitment: commitment)
            exchange = started
            channel.send(.pairingOffer(publicKey: started.share.publicKey, nonce: started.share.nonce))
        case .pairingReveal(let publicKey, let nonce):
            guard var current = exchange, current.connectionID == id, current.code == nil,
                  PairingExchange.isWellFormed(publicKey: publicKey, nonce: nonce),
                  PairingExchange.commitment(publicKey: publicKey, nonce: nonce) == current.commitment else {
                channel.close()
                return
            }
            current.headsetKey = publicKey
            current.headsetNonce = nonce
            current.code = PairingExchange.code(headsetKey: publicKey, headsetNonce: nonce, macKey: current.share.publicKey, macNonce: current.share.nonce)
            exchange = current
            // The person gets the window's full time to compare, however late
            // in it the Vision Pro joined.
            _ = restartExpiry()
            showExchange()
        case .pairingMatch:
            guard exchange?.connectionID == id, exchange?.code != nil, exchange?.matchedInHeadset == false else { return }
            exchange?.matchedInHeadset = true
            showExchange()
        default:
            break
        }
    }

    /// Tells the Mac app what the window shows now.
    private func showExchange() {
        guard let windowExpiresAt, pairingWindow != nil else { return }
        let window = PairingWindow(code: exchange?.code, matchedInHeadset: exchange?.matchedInHeadset ?? false, expiresAt: windowExpiresAt)
        guard window != pairingWindow else { return }
        pairingWindow = window
        eventSink.yield(.pairingWindowChanged(window))
    }

    /// The Vision Pro in the middle of pairing went away: its person said the
    /// codes differ or stopped, or the connection was lost.
    private func pairingConnectionClosed(id: UUID) {
        guard let current = exchange, current.connectionID == id, !current.keySent else { return }
        exchange = nil
        guard current.code != nil else { return }
        // A code was showing. It means nothing now, so the window closes with it.
        closePairingWindow()
        eventSink.yield(.pairingFinished(.pairingStopped))
    }

    private func pairingKeySent(id: UUID, sent: Bool) {
        guard sent else {
            // The key never arrived, so nothing holds it: it is not kept.
            if let keyID = exchange?.keyID { try? forgetHeadset(keyID) }
            closePairingWindow()
            eventSink.yield(.pairingFinished(.connectionLost))
            return
        }
        let lastPairedKeyID = exchange?.keyID
        closeWindow(keeping: id)
        eventSink.yield(.pairingFinished(nil))
        if let keyID = lastPairedKeyID {
            newestKeyID = keyID
            startPairedListener(keyID: keyID)
        }
        // The headset closes this connection. This covers one that doesn't.
        if let channel = connections[id]?.channel {
            Task {
                try? await Task.sleep(for: .seconds(5))
                channel.close()
            }
        }
    }

    // MARK: Listeners

    private func listenerPort(for kind: ListenerKind) -> NWEndpoint.Port {
        guard case .fixedPort(let port) = options.discovery, port != 0 else { return .any }
        let ports = LinkPorts(fixedPort: port)
        switch kind {
        case .pairing: return NWEndpoint.Port(rawValue: ports.pairing) ?? .any
        // One listener can have the fixed port: the headset paired last.
        case .paired(let id): return id == newestKeyID ? NWEndpoint.Port(rawValue: ports.paired) ?? .any : .any
        case .sound: return .any
        }
    }

    private func makeListener(_ kind: ListenerKind, key: Data, identity: String, port: NWEndpoint.Port, serviceName: String?, windowID: UUID? = nil) -> NWListener? {
        let parameters = SecureTransport.parameters(key: key, identity: identity, reusesPort: port != .any)
        // The sound goes from the Mac to the headset, so it's the Mac's end that
        // has to mark it as voice for Wi-Fi to send it promptly. A connection
        // takes its class from its listener, hence a listener of its own.
        if kind.isSound { parameters.serviceClass = .interactiveVoice }
        if cableOnly { parameters.prohibitedInterfaceTypes = [.wifi] }
        guard let listener = try? NWListener(using: parameters, on: port) else { return nil }
        if let serviceName {
            listener.service = NWListener.Service(name: serviceName, type: kind.isPaired ? LinkService.paired : LinkService.pairing)
        }
        let sink = inputs
        listener.stateUpdateHandler = { [weak listener] state in
            sink.yield(.listener(state, listener?.port, kind, listener.map { ObjectIdentifier($0) }))
        }
        listener.newConnectionHandler = { connection in
            sink.yield(.accepted(connection, kind, windowID: windowID))
        }
        listener.start(queue: DispatchQueue(label: "VisionHDMI.HostLink.listener"))
        return listener
    }

    /// False if the listener failed, or was still waiting after 5 seconds, which
    /// is what happens with no network. A listener that's only slow still starts.
    private func waitUntilReady(_ kind: ListenerKind) async -> Bool {
        readyLimits[kind]?.cancel()
        readyLimits[kind] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.resumeWaiters(kind, ready: false)
        }
        return await withCheckedContinuation { continuation in
            readyWaiters[kind, default: []].append(continuation)
        }
    }

    /// Never waits for the listener here: this can run inside the input pump,
    /// which is what delivers the "ready" news.
    private func startPairedListener(keyID id: String) {
        guard let held = keys[id] else { return }
        keys[id]?.listener?.cancel()
        keys[id]?.port = nil
        let name = options.discovery == .bonjour ? id : nil
        guard let listener = makeListener(.paired(id), key: held.key, identity: id, port: listenerPort(for: .paired(id)), serviceName: name) else {
            setState(.failed(.listenerFailed))
            return
        }
        keys[id]?.listener = listener
        // With no sound listener, a headset opens its sound stream on the paired one.
        if keys[id]?.soundListener == nil {
            keys[id]?.soundListener = makeListener(.sound(id), key: held.key, identity: id, port: .any, serviceName: nil)
        }
    }

    private func restartSoundListener(keyID id: String) {
        guard isRunning, let held = keys[id], held.listener != nil, held.soundListener == nil else { return }
        keys[id]?.soundListener = makeListener(.sound(id), key: held.key, identity: id, port: .any, serviceName: nil)
    }

    private func stopSoundListener(keyID id: String) {
        keys[id]?.soundListener?.cancel()
        keys[id]?.soundListener = nil
        guard keys[id]?.soundPort != nil else { return }
        keys[id]?.soundPort = nil
        broadcastFacts(keyID: id)
    }

    /// What this Mac tells a headset, with where that headset opens a sound stream.
    private func factsToSend(keyID: String?) -> SetupFacts {
        var facts = facts
        facts.mac?.soundPort = keyID.flatMap { keys[$0]?.soundPort }
        facts.mac?.soundDatagrams = true
        return facts
    }

    /// Sends the facts to every connected headset, or to those of one key.
    private func broadcastFacts(keyID: String? = nil) {
        for connection in connections.values where connection.peer != nil && (keyID == nil || connection.kind.keyID == keyID) {
            connection.channel.send(.factsUpdate(factsToSend(keyID: connection.kind.keyID)))
        }
    }

    private func listenerChanged(_ listenerState: NWListener.State, port: NWEndpoint.Port?, kind: ListenerKind) {
        if case .sound(let id) = kind {
            switch listenerState {
            case .ready:
                keys[id]?.soundPort = port?.rawValue
                broadcastFacts(keyID: id)
            case .failed:
                stopSoundListener(keyID: id)
                // Like the paired listener, it can fail when the Mac sleeps or
                // changes network. Until it's back, sound goes by the paired one.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    await self?.restartSoundListener(keyID: id)
                }
            default:
                break
            }
            return
        }
        switch listenerState {
        case .ready:
            if case .paired(let id) = kind {
                keys[id]?.port = port?.rawValue
                if connectedPeers.isEmpty { setState(.searching) }
            } else {
                pairingPort = port?.rawValue
            }
            resumeWaiters(kind, ready: true)
        case .failed(let error):
            resumeWaiters(kind, ready: false)
            listenerFailed(error, kind: kind)
        case .waiting(let error) where error.isLocalNetworkDenied:
            resumeWaiters(kind, ready: false)
            listenerFailed(error, kind: kind)
        default:
            break
        }
    }

    private func resumeWaiters(_ kind: ListenerKind, ready: Bool) {
        readyLimits.removeValue(forKey: kind)?.cancel()
        readyWaiters.removeValue(forKey: kind)?.forEach { $0.resume(returning: ready) }
    }

    private func listenerFailed(_ error: NWError, kind: ListenerKind) {
        guard case .paired(let id) = kind else {
            // Nothing retries this one, so it has its own words.
            closePairingWindow()
            eventSink.yield(.pairingFinished(error.isLocalNetworkDenied ? .localNetworkDenied : .couldNotStartPairing))
            return
        }
        let failure: LinkFailure = error.isLocalNetworkDenied ? .localNetworkDenied : .listenerFailed
        stopListeners(keyID: id)
        setState(.failed(failure))
        // A listener can fail when the Mac sleeps or changes network, so keep trying.
        guard isRunning else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            await self?.restartPairedListener(keyID: id)
        }
    }

    /// Only where Bonjour finds this Mac: a fixed port is a test's, on one link.
    private func watchNetwork() {
        guard networkWatch == nil, options.discovery == .bonjour else { return }
        let watch = NWPathMonitor()
        let sink = inputs
        watch.pathUpdateHandler = { path in
            sink.yield(.network(CableChoice.kinds(of: path)))
        }
        watch.start(queue: DispatchQueue(label: "VisionHDMI.HostLink.network"))
        networkWatch = watch
    }

    /// The links changed. When that changes whether the cable alone is
    /// listened on, the listeners start again on the right links, and a
    /// Vision Pro connected over the Wi-Fi is closed so it comes back by cable.
    private func networkChanged(_ kinds: [String: NetworkLink.Kind]) {
        let links = CableChoice.links(kinds: kinds)
        wifiNames = CableChoice.wifiNames(links)
        let cable = CableChoice.cableSharesWiFisNetwork(links)
        guard cable != cableOnly else { return }
        cableOnly = cable
        LinkLog.logger.notice("Mac listens on \(cable ? "its cable only: it shares the Wi-Fi's network" : "every link", privacy: .public)")
        guard isRunning else { return }
        for id in keys.keys.sorted() where keys[id]?.listener != nil {
            stopListeners(keyID: id)
            startPairedListener(keyID: id)
        }
        guard cable else { return }
        for connection in connections.values where connection.kind != .pairing {
            if let name = connection.channel.interfaceName, wifiNames.contains(name) { connection.channel.close() }
        }
    }

    private func restartPairedListener(keyID id: String) {
        guard isRunning, let held = keys[id], held.listener == nil else { return }
        startPairedListener(keyID: id)
    }

    // MARK: Connections

    private func handle(_ input: Input) {
        switch input {
        case .accepted(let connection, let kind, let windowID):
            accept(connection, kind: kind, windowID: windowID)
        case .listener(let state, let port, let kind, let listener):
            // News from a sound listener that has since been replaced or stopped says nothing about now.
            // News from a listener that has since been replaced or stopped says nothing about now.
            switch kind {
            case .sound(let id):
                if listener != keys[id]?.soundListener.map({ ObjectIdentifier($0) }) { return }
            case .paired(let id):
                if listener != keys[id]?.listener.map({ ObjectIdentifier($0) }) { return }
            case .pairing:
                break
            }
            listenerChanged(state, port: port, kind: kind)
        case .channel(let id, let event):
            handle(event, id: id)
        case .pairingKeySent(let id, let sent):
            pairingKeySent(id: id, sent: sent)
        case .network(let kinds):
            networkChanged(kinds)
        }
    }

    private func accept(_ connection: NWConnection, kind: ListenerKind, windowID: UUID?) {
        let id = UUID()
        let sink = inputs
        let channel = SecureChannel(connection: connection) { event in
            sink.yield(.channel(id, event))
        }
        closeOldestUnintroduced()
        let seconds = options.introductionSeconds
        let limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.closeIfNotIntroduced(id)
        }
        connections[id] = Connection(channel: channel, kind: kind, windowID: windowID, acceptedAt: .now, introductionLimit: limit)
        channel.start()
    }

    /// Anything on the local network can connect with no key at all, so a silent
    /// connection can't be allowed to sit here. Dropping the oldest means a real
    /// headset still gets its turn while something else fills the list.
    private func closeOldestUnintroduced() {
        let waiting = connections.filter { !$0.value.hasIntroduced }
        guard waiting.count >= options.maximumUnintroduced,
              let oldest = waiting.min(by: { $0.value.acceptedAt < $1.value.acceptedAt }) else { return }
        // Removed now, not when its close arrives, so a burst doesn't pick it again.
        connections[oldest.key] = nil
        oldest.value.introductionLimit.cancel()
        oldest.value.channel.close()
    }

    /// Closing straight after a send can lose it, and the other side has to hear
    /// which version this is, or it can only keep retrying. It normally closes first.
    private func closeAfterReply(_ channel: SecureChannel) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            channel.close()
        }
    }

    private func closeIfNotIntroduced(_ id: UUID) {
        guard let connection = connections[id], !connection.hasIntroduced else { return }
        connection.channel.close()
    }

    private func introduced(_ id: UUID) {
        connections[id]?.hasIntroduced = true
        connections[id]?.introductionLimit.cancel()
    }

    private func handle(_ event: SecureChannel.Event, id: UUID) {
        guard let connection = connections[id] else { return }
        switch event {
        case .ready:
            connections[id]?.isReady = true
            if connection.kind.isPaired, connectedPeers.isEmpty {
                setState(.connecting)
            }
        case .message(let message):
            if connection.kind == .pairing {
                handlePairing(message, id: id, connection: connection)
            } else {
                handle(message, id: id, connection: connection)
            }
        case .closed(let failure):
            closed(id: id, connection: connection, failure: failure)
        }
    }

    private func handle(_ message: LinkMessage, id: UUID, connection: Connection) {
        let channel = connection.channel
        // The sound listener takes sound streams and nothing else.
        if connection.kind.isSound, message != .soundStream {
            channel.close()
            return
        }
        switch message {
        case .hello(let version, let role, let facts):
            introduced(id)
            channel.send(.hello(protocolVersion: options.protocolVersion, role: .mac, facts: factsToSend(keyID: connection.kind.keyID)))
            guard version == options.protocolVersion else {
                if connectedPeers.isEmpty { setState(.failed(.versionMismatch)) }
                closeAfterReply(channel)
                return
            }
            let peer = LinkPeer(id: id, role: role, name: LinkNames.peerName(facts), pairingID: connection.kind.keyID)
            connections[id]?.peer = peer
            peerOrder.append(id)
            setState(.connected(peer))
            eventSink.yield(.peerFactsChanged(peer, facts))
            if headsetRequest != .none {
                channel.send(.headsetRequest(headsetRequest))
            }
        case .soundStream where connection.peer == nil && !connection.hasIntroduced:
            // A connection opened by the headset to hear the capture card.
            introduced(id)
            guard let soundStreamHandler else {
                channel.close()
                return
            }
            let sender = SoundStreamSender(channel: channel, isMarkedAsVoice: connection.kind.isSound)
            soundStreams[id] = sender
            soundStreamHandler(sender)
        case .runNetworkTest(let request) where connection.peer == nil && !connection.hasIntroduced:
            // A second connection, opened by the headset to receive test data.
            introduced(id)
            // The stream test follows the network test by itself, and its
            // result comes back with the Vision Pro's other results.
            if let stream = request.plan.stream {
                StreamTestSender.run(over: channel, plan: stream)
                return
            }
            testInterface = channel.interfaceName
            eventSink.yield(.networkTestStarted)
            NetworkTestSender.run(over: channel, plan: request.plan)
        case .factsUpdate(let facts):
            if let peer = connection.peer {
                eventSink.yield(.peerFactsChanged(peer, facts))
            }
        case .ping(let value):
            channel.send(.pong(value))
        case .networkTestResult(var result):
            // The headset measured it. Which way it left this Mac is only known here.
            result.macInterface = testInterface ?? channel.interfaceName
            testInterface = nil
            eventSink.yield(.networkTestFinished(result))
            // Another headset's own test doesn't answer the one waiting here.
            guard let pending = pendingTest, pending.peerID == connection.peer?.id else { return }
            pendingTest = nil
            pending.limit?.cancel()
            pending.continuation.resume(returning: result)
        case .testResult(let results):
            eventSink.yield(.testResultsReceived(results))
        case .soundDatagrams(let port, let key):
            // Only from a headset that has said hello on the paired connection,
            // to the address it's connected from.
            guard connection.peer != nil, connection.kind.isPaired, let soundStreamHandler,
                  let host = channel.remoteHost, let port = NWEndpoint.Port(rawValue: port), key.count == 32 else { break }
            endSoundDatagrams(for: id)
            let sender = SoundStreamSender(datagrams: SoundDatagramSender(host: host, port: port, key: key))
            soundDatagramSenders[id] = sender
            soundStreamHandler(sender)
        case .soundDatagramsStop:
            endSoundDatagrams(for: id)
        case .pairingKey, .pairingCommit, .pairingOffer, .pairingReveal, .pairingMatch, .pong, .runNetworkTest, .headsetRequest, .soundStream, .remotePlayHandover:
            break
        case .remotePlayHandoverTaken(let taken):
            guard let peer = connection.peer else { break }
            answerHandover(peerID: peer.id, taken: taken)
        }
    }

    private func endSoundDatagrams(for id: UUID) {
        guard let sender = soundDatagramSenders.removeValue(forKey: id) else { return }
        sender.close()
        sender.didEnd()
    }

    private func closed(id: UUID, connection: Connection, failure: LinkFailure?) {
        endSoundDatagrams(for: id)
        LinkLog.logger.notice("Mac \(connection.kind.isPaired ? "paired" : connection.kind.isSound ? "sound" : "pairing", privacy: .public) connection closed: \(failure?.rawValue ?? "no failure", privacy: .public)")
        connection.introductionLimit.cancel()
        connections[id] = nil
        peerOrder.removeAll { $0 == id }
        if let sound = soundStreams.removeValue(forKey: id) {
            sound.didEnd()
            return
        }
        if connection.kind == .pairing {
            pairingConnectionClosed(id: id)
            return
        }
        if let peer = connection.peer, pendingTest?.peerID == peer.id {
            failPendingTest()
        }
        if let peer = connection.peer { answerHandover(peerID: peer.id, taken: nil) }
        // A headset whose key was just forgotten is still closing: it doesn't count.
        if let last = connectedPeers.last(where: { $0.pairingID.map { keys[$0] != nil } ?? true }) {
            setState(.connected(last))
        } else if case .failed = state {
            // Keep showing the failure until something changes it.
        } else {
            setState(keys.isEmpty ? .notPaired : .searching)
        }
    }

    private func setState(_ newState: LinkState) {
        guard newState != state else { return }
        state = newState
        LinkLog.logger.notice("Mac link: \(LinkLog.words(newState), privacy: .public)")
        eventSink.yield(.stateChanged(newState))
    }

    // MARK: Network test

    /// Runs the test from here. The data flows to the headset, which measures it
    /// and sends back the result.
    ///
    /// - Parameter peerID: Which headset. Leave out to use the most recent one.
    public func runNetworkTest(plan: NetworkTestPlan = .standard, peerID: UUID? = nil) async throws -> NetworkTestResult {
        let peers = connectedPeers
        guard let peer = peerID.flatMap({ id in peers.first { $0.id == id } }) ?? peers.last,
              let channel = connections[peer.id]?.channel else {
            throw LinkFailure.notConnected
        }
        guard pendingTest == nil else { throw LinkFailure.testAlreadyRunning }

        return try await withCheckedThrowingContinuation { continuation in
            var pending = PendingTest(peerID: peer.id, continuation: continuation)
            let testID = pending.id
            let seconds = plan.durationSeconds + options.testLimitMarginSeconds
            pending.limit = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                await self?.testTimedOut(testID)
            }
            pendingTest = pending
            channel.send(.runNetworkTest(NetworkTestRequest(plan: plan)))
        }
    }

    /// A limit belongs to one test. If that test has ended, it must leave the next alone.
    private func testTimedOut(_ testID: UUID) {
        guard pendingTest?.id == testID else { return }
        failPendingTest()
    }

    private func failPendingTest() {
        guard let pending = pendingTest else { return }
        pendingTest = nil
        pending.limit?.cancel()
        pending.continuation.resume(throwing: LinkFailure.testFailed)
        eventSink.yield(.networkTestFailed(.testFailed))
    }

    // MARK: For tests

    /// Drops every connection, as a network fault would.
    func dropConnections() {
        connections.values.forEach { $0.channel.close() }
    }

    /// Everything held open, including connections that haven't said who they are.
    var connectionCount: Int { connections.count }

    /// Changes `introductionSeconds` for connections accepted from now on, so a
    /// test can hold its own silent connection to a short limit without holding
    /// a real headset's handshakes to it too.
    func useIntroductionSeconds(_ seconds: Double) {
        options.introductionSeconds = seconds
    }

    /// Changes `pairingWindowSeconds` and gives an open window that long from
    /// now, so a test can let a window run out soon without racing a real
    /// pairing's handshake and messages against the short limit.
    func usePairingWindowSeconds(_ seconds: Double) {
        options.pairingWindowSeconds = seconds
        guard pairingWindow != nil else { return }
        _ = restartExpiry()
        showExchange()
    }
}

enum LinkNames {
    /// A model name, never a person's device name.
    static func peerName(_ facts: SetupFacts) -> String {
        facts.headset?.modelIdentifier ?? facts.mac?.friendlyName ?? facts.mac?.modelIdentifier ?? "Device"
    }
}
