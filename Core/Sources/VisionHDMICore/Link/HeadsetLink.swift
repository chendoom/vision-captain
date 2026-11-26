// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation
import os
import Network

/// The headset's side of the link. It finds a Mac, pairs with a code, then
/// reconnects by itself using the stored key.
public actor HeadsetLink {
    /// Read this in one place. See `LinkEvent`.
    public nonisolated let events: AsyncStream<LinkEvent>

    public private(set) var state: LinkState = .notPaired
    /// Macs offering to pair right now.
    public private(set) var discoveredMacs: [DiscoveredMac] = []

    private enum BrowserKind: Sendable {
        case paired, pairing
    }

    private enum Input: Sendable {
        case channel(UUID, SecureChannel.Event)
        case pairedServices([String: NWEndpoint])
        case pairingServices([String: NWEndpoint])
        /// `ended` means this browser will never report anything again.
        case browserFailed(BrowserKind, NWError, ended: Bool)
    }

    private enum Target: Sendable {
        case bonjour
        case fixed(host: String, port: UInt16)
    }

    private let keyStore: any PairingKeyStore
    private let protocolVersion: Int
    private let eventSink: AsyncStream<LinkEvent>.Continuation
    private let inputs: AsyncStream<Input>.Continuation

    private var facts: SetupFacts
    /// True when the connected Mac's app can send the stream test.
    private var macStreams = false
    /// The Mac's port for sound streams, from its facts.
    private var macSoundPort: UInt16?
    private var macSoundDatagrams = false
    /// Set when a stream on the Mac's sound port ended with no sound, so the
    /// next one tries where the control connection went, then this clears.
    private var soundPortGaveNothing = false
    private var activeStream: StreamTestReceiver?
    private var streamPlan = StreamTestPlan.standard

    /// For tests: a shorter stream test than the usual one.
    func useStreamPlan(_ plan: StreamTestPlan) {
        streamPlan = plan
    }
    /// The facts the last hello carried.
    private var greetedFacts: SetupFacts?
    private var target = Target.bonjour
    private var isRunning = false
    /// Set after a failure that retrying can't fix.
    private var isBlocked = false
    private var pairedBrowser: NWBrowser?
    private var pairingBrowser: NWBrowser?
    private var wantsPairingSearch = false
    private var pairedServices: [String: NWEndpoint] = [:]

    private var control: SecureChannel?
    private var controlID: UUID?
    private var peer: LinkPeer?
    private var controlEndpoint: NWEndpoint?
    private var controlKey: StoredPairingKey?
    private var activeTest: NetworkTestReceiver?

    private static let browserRetryDelay = Duration.seconds(2)

    private var retryCount = 0
    private var retryTask: Task<Void, Never>?
    private var dialLimit: Task<Void, Never>?

    public init(keyStore: any PairingKeyStore, facts: SetupFacts) {
        self.init(keyStore: keyStore, facts: facts, protocolVersion: VisionHDMICore.protocolVersion)
    }

    init(keyStore: any PairingKeyStore, facts: SetupFacts, protocolVersion: Int) {
        self.keyStore = keyStore
        self.facts = facts
        self.protocolVersion = protocolVersion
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

    /// Starts looking for a paired Mac on the network. With no pairing yet this
    /// uses no network, so the Local Network prompt can wait until the person
    /// chooses to pair.
    public func start() {
        target = .bonjour
        isRunning = true
        isBlocked = false
        guard hasKeys else {
            setState(.notPaired)
            return
        }
        startPairedBrowser()
        setState(.searching)
        dial()
    }

    /// Tries the Mac again now, without waiting for the next retry. For when the
    /// app comes back to the front or the network changes. A failure that stopped
    /// retrying gets one more go, because the person may have fixed it, such as
    /// allowing Local Network access. A key that's still wrong stops again.
    public func retryNow() {
        guard isRunning, peer == nil else { return }
        isBlocked = false
        retryCount = 0
        if case .bonjour = target, hasKeys, pairedBrowser == nil {
            startPairedBrowser()
        }
        guard control == nil else { return }
        retryTask?.cancel()
        retryTask = nil
        if hasKeys, state != .searching, state != .connecting { setState(.searching) }
        dial()
    }

    /// Connects to a known address instead of searching. For tests and
    /// `--connect`. It reconnects by itself, the same as the Bonjour path.
    public func connect(host: String, port: UInt16) {
        target = .fixed(host: host, port: port)
        isRunning = true
        isBlocked = false
        guard hasKeys else {
            setState(.notPaired)
            return
        }
        setState(.searching)
        dial()
    }

    public func stop() {
        isRunning = false
        retryTask?.cancel()
        retryTask = nil
        dialLimit?.cancel()
        dialLimit = nil
        pairedBrowser?.cancel()
        pairedBrowser = nil
        pairedServices = [:]
        stopPairingSearch()
        control?.close()
        setState(hasKeys ? .searching : .notPaired)
    }

    /// Removes every stored key. This headset will need pairing again.
    public func forgetPairing() throws {
        do {
            for key in try keyStore.allKeys() {
                try keyStore.deleteKey(id: key.id)
            }
        } catch {
            throw LinkFailure.keyStorageFailed
        }
        retryTask?.cancel()
        retryTask = nil
        // A running browser only reports changes. It would never report the same
        // Mac again, so the next pairing needs a new one.
        pairedBrowser?.cancel()
        pairedBrowser = nil
        pairedServices = [:]
        control?.close()
        setState(.notPaired)
    }

    /// Replaces what this headset tells the Mac, and sends it if connected.
    public func updateFacts(_ facts: SetupFacts) {
        self.facts = facts
        if peer != nil { control?.send(.factsUpdate(facts)) }
    }

    public func sendTestResults(_ results: TestResults) {
        if peer != nil { control?.send(.testResult(results)) }
    }

    /// Tells the Mac whether its Remote Play hand-over was taken.
    public func answerRemotePlayHandover(taken: Bool) {
        if peer != nil { control?.send(.remotePlayHandoverTaken(taken)) }
    }

    private var hasKeys: Bool {
        (try? keyStore.allKeys().isEmpty == false) ?? false
    }

    // MARK: Pairing

    /// Starts looking for Macs with a pairing window open. See `discoveredMacs`.
    public func startPairingSearch() {
        wantsPairingSearch = true
        guard pairingBrowser == nil else { return }
        let sink = inputs
        pairingBrowser = makeBrowser(.pairing) { services in
            sink.yield(.pairingServices(services))
        }
    }

    public func stopPairingSearch() {
        wantsPairingSearch = false
        pairingBrowser?.cancel()
        pairingBrowser = nil
        discoveredMacs = []
    }

    /// Pairs with a Mac found by the search.
    ///
    /// - Parameter codesMatch: Called with the code to show beside the Mac's.
    ///   It returns the person's answer: true only if they say the Mac shows
    ///   the same code. It may take as long as the person does; if pairing ends
    ///   first, this call throws and the answer is ignored.
    public func pair(with mac: DiscoveredMac, codesMatch: @escaping @Sendable (String) async -> Bool) async throws {
        try await pair(endpoint: mac.endpoint, codesMatch: codesMatch)
    }

    /// Pairs using a known address, with no Bonjour. `port` is the Mac's pairing port.
    public func pair(host: String, port: UInt16, codesMatch: @escaping @Sendable (String) async -> Bool) async throws {
        guard let port = NWEndpoint.Port(rawValue: port) else { throw LinkFailure.couldNotReach }
        try await pair(endpoint: .hostPort(host: NWEndpoint.Host(host), port: port), codesMatch: codesMatch)
    }

    private func pair(endpoint: NWEndpoint, codesMatch: @escaping @Sendable (String) async -> Bool) async throws {
        do {
            try await exchangeKey(endpoint: endpoint, codesMatch: codesMatch)
        } catch {
            let failure = error as? LinkFailure ?? .couldNotReach
            if control == nil { setState(.failed(failure)) }
            eventSink.yield(.pairingFinished(failure))
            throw failure
        }
        eventSink.yield(.pairingFinished(nil))
        stopPairingSearch()
        isBlocked = false
        guard isRunning else { return }
        if case .bonjour = target { startPairedBrowser() }
        setState(.searching)
        dial()
    }

    private enum PairingStep: Sendable {
        case channel(SecureChannel.Event)
        /// The person's answer to "is this the code on your Mac?"
        case answer(Bool)
    }

    /// The Vision Pro's side of `PairingExchange`.
    private func exchangeKey(endpoint: NWEndpoint, codesMatch: @escaping @Sendable (String) async -> Bool) async throws {
        let parameters = SecureTransport.parameters(key: PairingSecrets.pairingTransportKey, identity: PairingSecrets.pairingIdentity)
        let (stream, sink) = AsyncStream<PairingStep>.makeStream()
        // This device's facts are not sent here: nothing has proven the Mac yet.
        let channel = SecureChannel(
            connection: NWConnection(to: endpoint, using: parameters),
            greeting: .hello(protocolVersion: protocolVersion, role: .headset, facts: SetupFacts())
        ) { event in
            sink.yield(.channel(event))
        }
        channel.start()
        // Until the code is on screen. After that the person takes as long as
        // they take, and the Mac's window closing ends it.
        let limit = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { channel.close() }
        }
        var asking: Task<Void, Never>?
        defer {
            limit.cancel()
            asking?.cancel()
            channel.close()
            sink.finish()
        }

        let share = PairingExchange.Share()
        var tlsFinished = false
        var sealingKey: SymmetricKey?
        var sealed: Data?
        var personSaidYes = false

        for await step in stream {
            switch step {
            case .channel(.ready):
                tlsFinished = true
            case .channel(.message(.hello(let version, _, _))):
                guard version == protocolVersion else { throw LinkFailure.versionMismatch }
                channel.send(.pairingCommit(share.commitment))
            case .channel(.message(.pairingOffer(let macKey, let macNonce))):
                guard sealingKey == nil else { break }
                guard PairingExchange.isWellFormed(publicKey: macKey, nonce: macNonce),
                      let key = PairingExchange.sealingKey(
                          mine: share.privateKey, theirs: macKey,
                          headsetKey: share.publicKey, headsetNonce: share.nonce, macKey: macKey, macNonce: macNonce
                      ) else { throw LinkFailure.connectionLost }
                sealingKey = key
                limit.cancel()
                channel.send(.pairingReveal(publicKey: share.publicKey, nonce: share.nonce))
                let code = PairingExchange.code(headsetKey: share.publicKey, headsetNonce: share.nonce, macKey: macKey, macNonce: macNonce)
                asking = Task {
                    let answer = await codesMatch(code)
                    if !Task.isCancelled { sink.yield(.answer(answer)) }
                }
            case .channel(.message(.pairingKey(let box))):
                // Kept unopened until this device's own person has said yes.
                guard sealingKey != nil, sealed == nil else { break }
                sealed = box
                if personSaidYes { return try keep(box, with: sealingKey) }
            case .answer(let yes):
                guard yes else { throw LinkFailure.pairingStopped }
                personSaidYes = true
                channel.send(.pairingMatch)
                if let sealed { return try keep(sealed, with: sealingKey) }
            case .channel(.closed(let failure)):
                // The Mac closes once it has sent the key. With the key here,
                // only this device's person is still to answer.
                if sealed != nil { break }
                if sealingKey != nil { throw LinkFailure.pairingStopped }
                throw Self.pairingFailure(closedWith: failure, endpoint: endpoint, tlsFinished: tlsFinished)
            default:
                break
            }
        }
        throw LinkFailure.pairingNotOpen
    }

    /// Opens the sealed long-term key and stores it. Only a Mac holding the
    /// one-time key that made the code could have sealed it.
    private func keep(_ sealed: Data, with sealingKey: SymmetricKey?) throws {
        guard let sealingKey, let key = PairingExchange.open(sealed, with: sealingKey), key.count == PairingSecrets.keyBytes else {
            throw LinkFailure.pairingStopped
        }
        do {
            try keyStore.save(StoredPairingKey(id: PairingSecrets.keyID(for: key), key: key))
        } catch {
            throw LinkFailure.keyStorageFailed
        }
    }

    /// What a pairing connection that closed before a code was shown means.
    ///
    /// The pairing connection's key is the same in every copy of this version,
    /// so a key that doesn't fit means the Mac's app pairs another way: it is a
    /// different version. A known address reports that at once. A Bonjour
    /// service doesn't: the connection stays in `preparing` with no error until
    /// the time limit closes it, so the limit firing there, with a Mac offering
    /// to pair and TLS never finished, most likely means the same.
    static func pairingFailure(closedWith failure: LinkFailure?, endpoint: NWEndpoint, tlsFinished: Bool) -> LinkFailure {
        switch failure {
        case .keyRejected:
            return .versionMismatch
        case .connectionLost:
            return .pairingNotOpen
        case .some(let other):
            return other
        case nil:
            if case .service = endpoint, !tlsFinished { return .versionMismatch }
            return .pairingTimedOut
        }
    }

    // MARK: Browsing

    private func makeBrowser(_ kind: BrowserKind, onChange: @escaping @Sendable ([String: NWEndpoint]) -> Void) -> NWBrowser {
        let type = kind == .paired ? LinkService.paired : LinkService.pairing
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { results, _ in
            var services: [String: NWEndpoint] = [:]
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    services[name] = result.endpoint
                }
            }
            onChange(services)
        }
        let sink = inputs
        browser.stateUpdateHandler = { state in
            switch state {
            case .failed(let error):
                sink.yield(.browserFailed(kind, error, ended: true))
            case .waiting(let error):
                sink.yield(.browserFailed(kind, error, ended: false))
            default:
                break
            }
        }
        browser.start(queue: DispatchQueue(label: "VisionHDMI.HeadsetLink.browser"))
        return browser
    }

    private func startPairedBrowser() {
        guard pairedBrowser == nil else { return }
        let sink = inputs
        pairedBrowser = makeBrowser(.paired) { services in
            sink.yield(.pairedServices(services))
        }
    }

    /// A failed browser reports nothing more, so it has to be replaced. Refused
    /// Local Network access stays as it is, because retrying can't fix that.
    private func browserEnded(_ kind: BrowserKind, retry: Bool) {
        switch kind {
        case .paired:
            pairedBrowser?.cancel()
            pairedBrowser = nil
            pairedServices = [:]
        case .pairing:
            pairingBrowser?.cancel()
            pairingBrowser = nil
        }
        guard retry else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.browserRetryDelay)
            await self?.restartBrowser(kind)
        }
    }

    private func restartBrowser(_ kind: BrowserKind) {
        switch kind {
        case .paired:
            guard isRunning, case .bonjour = target, hasKeys else { return }
            startPairedBrowser()
        case .pairing:
            guard wantsPairingSearch else { return }
            startPairingSearch()
        }
    }

    // MARK: Connecting

    private func handle(_ input: Input) {
        switch input {
        case .channel(let id, let event):
            guard id == controlID else { return }
            handle(event)
        case .pairedServices(let services):
            pairedServices = services
            let ids = Set((try? keyStore.allKeys())?.map(\.id) ?? [])
            LinkLog.logger.notice("headset sees \(services.count, privacy: .public) paired Macs, its own among them: \(services.keys.contains(where: ids.contains), privacy: .public)")
            dial()
        case .pairingServices(let services):
            discoveredMacs = services
                .map { DiscoveredMac(name: $0.key, endpoint: $0.value) }
                .sorted { $0.name < $1.name }
            eventSink.yield(.macsFound(discoveredMacs))
        case .browserFailed(let kind, let error, let ended):
            if error.isLocalNetworkDenied { setState(.failed(.localNetworkDenied)) }
            if ended { browserEnded(kind, retry: !error.isLocalNetworkDenied) }
        }
    }

    private func nextTarget() -> (NWEndpoint, StoredPairingKey)? {
        guard let keys = try? keyStore.allKeys(), !keys.isEmpty else { return nil }
        switch target {
        case .fixed(let host, let port):
            guard let port = NWEndpoint.Port(rawValue: port) else { return nil }
            return (.hostPort(host: NWEndpoint.Host(host), port: port), keys[0])
        case .bonjour:
            for key in keys {
                if let endpoint = pairedServices[key.id] { return (endpoint, key) }
            }
            return nil
        }
    }

    private func dial() {
        guard isRunning, !isBlocked, control == nil else { return }
        guard let (endpoint, key) = nextTarget() else { return }
        retryTask?.cancel()
        retryTask = nil
        setState(.connecting)

        let id = UUID()
        let sink = inputs
        greetedFacts = facts
        let parameters = SecureTransport.parameters(key: key.key, identity: key.id)
        let channel = SecureChannel(
            connection: NWConnection(to: endpoint, using: parameters),
            greeting: .hello(protocolVersion: protocolVersion, role: .headset, facts: facts)
        ) { event in
            sink.yield(.channel(id, event))
        }
        control = channel
        controlID = id
        controlEndpoint = endpoint
        controlKey = key
        channel.start()

        dialLimit = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { channel.close() }
        }
    }

    private func handle(_ event: SecureChannel.Event) {
        switch event {
        case .ready:
            break
        case .message(let message):
            handle(message)
        case .closed(let failure):
            controlClosed(failure)
        }
    }

    private func handle(_ message: LinkMessage) {
        switch message {
        case .hello(let version, let role, let peerFacts):
            guard version == protocolVersion else {
                isBlocked = true
                setState(.failed(.versionMismatch))
                control?.close()
                return
            }
            dialLimit?.cancel()
            retryCount = 0
            let connected = LinkPeer(id: controlID ?? UUID(), role: role, name: LinkNames.peerName(peerFacts))
            peer = connected
            setState(.connected(connected))
            // What changed here while the two were saying hello was never sent:
            // updates go only once connected, and the hello held the facts from
            // when the dial began.
            if facts != greetedFacts { control?.send(.factsUpdate(facts)) }
            macStreams = peerFacts.mac?.streamTest == true
            macSoundPort = peerFacts.mac?.soundPort
            macSoundDatagrams = peerFacts.mac?.soundDatagrams == true
            eventSink.yield(.peerFactsChanged(connected, peerFacts))
        case .factsUpdate(let peerFacts):
            if peerFacts.mac != nil {
                macStreams = peerFacts.mac?.streamTest == true
                macSoundPort = peerFacts.mac?.soundPort
                macSoundDatagrams = peerFacts.mac?.soundDatagrams == true
            }
            if let peer { eventSink.yield(.peerFactsChanged(peer, peerFacts)) }
        case .ping(let value):
            control?.send(.pong(value))
        case .pong(let value):
            activeTest?.pongReceived(value)
        case .runNetworkTest(let request):
            // The Mac asked for a test. Its result goes back over this connection.
            Task { try? await performTest(request) }
        case .networkTestResult(let result):
            eventSink.yield(.networkTestFinished(result))
        case .testResult(let results):
            eventSink.yield(.testResultsReceived(results))
        case .headsetRequest(let request):
            eventSink.yield(.headsetRequestChanged(request))
        case .remotePlayHandover(let text):
            eventSink.yield(.remotePlayHandover(text))
        case .remotePlayHandoverTaken:
            break
        case .pairingKey, .pairingCommit, .pairingOffer, .pairingReveal, .pairingMatch, .soundStream, .soundDatagrams, .soundDatagramsStop:
            break
        }
    }

    private func controlClosed(_ failure: LinkFailure?) {
        LinkLog.logger.notice("headset connection closed: \(failure?.rawValue ?? "no failure", privacy: .public)")
        control = nil
        controlID = nil
        peer = nil
        dialLimit?.cancel()
        dialLimit = nil
        activeTest?.cancel()

        guard isRunning else { return }
        if isBlocked { return }
        switch failure {
        case .keyRejected, .localNetworkDenied:
            // Retrying can't fix these, so stop and say why.
            isBlocked = true
            setState(.failed(failure ?? .connectionLost))
        default:
            guard hasKeys else {
                setState(.notPaired)
                return
            }
            setState(.searching)
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        let delay = min(0.25 * pow(2, Double(retryCount)), 5)
        retryCount += 1
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.retry()
        }
    }

    private func retry() {
        dial()
        // Nothing to dial yet, such as a Mac not on the network. Keep checking.
        if control == nil, isRunning, !isBlocked, hasKeys, case .fixed = target {
            scheduleRetry()
        }
    }

    private func setState(_ newState: LinkState) {
        guard newState != state else { return }
        state = newState
        LinkLog.logger.notice("headset link: \(LinkLog.words(newState), privacy: .public)")
        eventSink.yield(.stateChanged(newState))
    }

    // MARK: Network test

    /// Runs the test from here. Tell the person to look around while it runs,
    /// using `Wording.networkTestTip`.
    public func runNetworkTest(plan: NetworkTestPlan = .standard) async throws -> NetworkTestResult {
        try await performTest(NetworkTestRequest(plan: plan))
    }

    private func performTest(_ request: NetworkTestRequest) async throws -> NetworkTestResult {
        guard let control, peer != nil, let controlEndpoint, let controlKey else {
            throw LinkFailure.notConnected
        }
        guard activeTest == nil else { throw LinkFailure.testAlreadyRunning }
        // A stream test still running from the last network test would share the
        // connection and spoil this one's numbers.
        activeStream?.cancel()

        let queue = DispatchQueue(label: "VisionHDMI.NetworkTest")
        let receiver = NetworkTestReceiver(plan: request.plan, queue: queue) { value in
            control.send(.ping(value))
        }
        let channel = SecureChannel(
            connection: NWConnection(to: controlEndpoint, using: SecureTransport.parameters(key: controlKey.key, identity: controlKey.id)),
            receiving: .raw { receiver.addBytes($0) },
            greeting: .runNetworkTest(request),
            queue: queue
        ) { event in
            if case .closed(let failure) = event {
                receiver.dataEnded(failure: failure)
            }
        }
        activeTest = receiver
        eventSink.yield(.networkTestStarted)
        receiver.start()
        channel.start()
        defer {
            activeTest = nil
            channel.close()
        }

        do {
            let result = try await receiver.wait()
            control.send(.networkTestResult(result))
            eventSink.yield(.networkTestFinished(result))
            // Then how steadily it carries a stream, without holding up this result.
            if macStreams { Task { await self.runStreamTest() } }
            return result
        } catch {
            eventSink.yield(.networkTestFailed(.testFailed))
            throw error
        }
    }

    // MARK: The stream test

    /// Asks the Mac for frames at a few rates and times their arrival. Its
    /// result joins the other test results, here and on the Mac. Nothing is
    /// said if too little arrives to judge.
    private func runStreamTest() async {
        let plan = streamPlan
        guard let control, peer != nil, let controlEndpoint, let controlKey, activeTest == nil, activeStream == nil else { return }
        let queue = DispatchQueue(label: "VisionHDMI.StreamTest")
        let receiver = StreamTestReceiver(plan: plan, queue: queue)
        var request = NetworkTestRequest()
        request.plan.stream = plan
        let channel = SecureChannel(
            connection: NWConnection(to: controlEndpoint, using: SecureTransport.parameters(key: controlKey.key, identity: controlKey.id)),
            receiving: .raw { receiver.addBytes($0) },
            greeting: .runNetworkTest(request),
            queue: queue
        ) { event in
            if case .closed = event { receiver.dataEnded() }
        }
        activeStream = receiver
        receiver.start()
        channel.start()
        let result = await receiver.wait()
        channel.close()
        if activeStream === receiver { activeStream = nil }
        guard let result, self.control === control else { return }
        let results = TestResults(stream: result)
        control.send(.testResult(results))
        eventSink.yield(.testResultsReceived(results))
    }

    // MARK: Sound

    /// Opens a connection on which the Mac sends the capture card's sound, as raw
    /// PCM in `SoundStreamFormat`. `onEnd` runs once, when it closes for any reason.
    public func openSoundStream(onBytes: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable () -> Void) throws -> SoundStreamReceiver {
        guard let control, peer != nil, let controlEndpoint, let controlKey else {
            throw LinkFailure.notConnected
        }
        // The Mac's own port for sound, where it marks what it sends as voice,
        // at the address the control connection reached it. An older Mac app
        // has none, and takes the stream where it took the control connection.
        var endpoint = controlEndpoint
        var isOnVoicePort = false
        if soundPortGaveNothing {
            // The sound port may be unreachable or gone: this one goes the old
            // way, and the one after tries the sound port again.
            soundPortGaveNothing = false
        } else if let macSoundPort, let port = NWEndpoint.Port(rawValue: macSoundPort), let host = control.remoteHost {
            endpoint = .hostPort(host: host, port: port)
            isOnVoicePort = true
        }
        let gotSound = OSAllocatedUnfairLock(initialState: false)
        let onBytes: @Sendable (Data) -> Void = { [onBytes] data in
            gotSound.withLock { $0 = true }
            onBytes(data)
        }
        let onEnd: @Sendable () -> Void = { [onEnd, isOnVoicePort, weak self] in
            if isOnVoicePort, !gotSound.withLock({ $0 }) {
                Task { await self?.noteSoundPortGaveNothing() }
            }
            onEnd()
        }
        let parameters = SecureTransport.parameters(key: controlKey.key, identity: controlKey.id)
        // Voice traffic, so Wi-Fi delivers it promptly rather than in bursts.
        parameters.serviceClass = .interactiveVoice
        let channel = SecureChannel(
            connection: NWConnection(to: endpoint, using: parameters),
            receiving: .data(onBytes),
            greeting: .soundStream,
            queue: DispatchQueue(label: "VisionHDMI.Sound", qos: .userInteractive)
        ) { event in
            if case .closed = event { onEnd() }
        }
        channel.start()
        return SoundStreamReceiver(channel: channel, isOnVoicePort: isOnVoicePort)
    }

    /// True when the connected Mac can send the sound in datagrams.
    public var macSendsSoundDatagrams: Bool { peer != nil && macSoundDatagrams }

    /// Asks the Mac for the sound in datagrams, each sent once: see
    /// `SoundDatagram`. `onBytes` gets the sound in order, with silence where a
    /// piece was lost. `onEnd` runs once, when it closes or nothing has come
    /// for a few seconds.
    public func openSoundDatagrams(onBytes: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable () -> Void) async throws -> SoundStreamReceiver {
        guard let control, peer != nil, macSoundDatagrams else { throw LinkFailure.notConnected }
        let key = SymmetricKey(size: .bits256)
        let receiver = SoundDatagramReceiver(key: key, onBytes: onBytes, onEnd: onEnd)
        guard let port = await receiver.start() else {
            receiver.close()
            throw LinkFailure.couldNotReach
        }
        // The paired connection may have gone while the port was being opened.
        guard self.control === control, peer != nil else {
            receiver.close()
            throw LinkFailure.notConnected
        }
        control.send(.soundDatagrams(port: port, key: key.withUnsafeBytes { Data($0) }))
        return SoundStreamReceiver(datagrams: receiver) { [weak control] in control?.send(.soundDatagramsStop) }
    }

    private func noteSoundPortGaveNothing() {
        soundPortGaveNothing = true
    }

    // MARK: For tests

    /// Points sound streams at this port, as a Mac's facts would.
    func useSoundPort(_ port: UInt16?) {
        macSoundPort = port
    }

    /// The Mac's sound port, once its facts have told it.
    var knownSoundPort: UInt16? { macSoundPort }

    /// Fails both browsers, as a restart of the system's Bonjour service would.
    func failBrowsers() {
        for kind in [BrowserKind.paired, .pairing] {
            handle(.browserFailed(kind, .posix(.ECONNRESET), ended: true))
        }
    }

    var hasPairedBrowser: Bool { pairedBrowser != nil }
    var hasPairingBrowser: Bool { pairingBrowser != nil }
}
