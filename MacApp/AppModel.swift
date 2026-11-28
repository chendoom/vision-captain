// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import GameController
import Observation
import VisionHDMICore

/// Where pairing has got to.
enum PairingPhase: Equatable {
    /// Explains the Local Network prompt before it appears.
    case intro
    case opening
    case showingCode(PairingWindow)
    case paired
    case expired
    case failed(LinkFailure)
}

/// Whether this Mac is sending a capture device's sound to the Vision Pro.
enum SoundSending: Equatable {
    case idle
    case sending
    /// Playing through this Mac's own output, because the Vision Pro's viewer said so.
    case playingHere
    /// macOS is asking whether this app may use the microphone, and the sound waits for the answer.
    case waitingForMicrophone
}

enum NetworkTestStatus: Equatable {
    case idle
    case running(startedAt: Date)
    case failed(LinkFailure)
}

enum InternetTestStatus: Equatable {
    case idle, running, failed
}

enum EncodeTestStatus: Equatable {
    case idle
    case running(EncodeProgress)
    case failed
}

/// Everything the app knows, and everything it can do. Guidance is worked out
/// fresh from these facts, so nothing on screen can drift from them.
@MainActor
@Observable
final class AppModel {
    let store: CatalogueStore

    /// True once the two apps have connected. Until then the Vision Pro is
    /// never asked for anything, and a lost connection goes nowhere.
    var hasFinishedSetup: Bool { didSet { save(); syncHeadsetRequest() } }
    /// The platform chosen and the parts open, the same in the Vision Pro and
    /// kept between launches, so opening the app to play lands on it.
    var screenState = ScreenState() {
        didSet {
            guard screenState != oldValue else { return }
            save()
            shareFacts()
        }
    }
    /// A test running in the Vision Pro, asked for from its row. It ends when its result arrives.
    var headsetTest: SetupTest? { didSet { syncHeadsetRequest() } }
    /// The results when that test was asked for, so a new one can end it.
    @ObservationIgnored var resultsAtHeadsetTest = TestResults()
    /// The Vision Pro's internet test, asked of it, gave no result in time.
    var headsetInternetTestFailed = false
    var answers: PersonAnswers { didSet { answersChanged(from: oldValue) } }

    var mac: MacFacts?
    var isDetecting = false
    var testResults: TestResults { didSet { recordHistory() } }
    /// Every test's past runs, with the setup each ran on.
    var testHistory: TestHistory
    /// The last headset seen, kept so routes stay open when it's away.
    var lastHeadset: HeadsetFacts?
    /// Controllers seen connected here before, kept between launches.
    @ObservationIgnored var rememberedControllers: [ControllerFact] = []
    var networkResultConnection: NetworkResultConnection?

    var linkState: LinkState = .notPaired { didSet { connectionChanged() } }
    var connectedPeers: [LinkPeer] = []
    /// Every headset paired with this Mac, each with a key of its own.
    var pairedHeadsets: [PairedHeadset] = []
    /// The last Forget couldn't be done: the Keychain refused.
    var forgetFailed = false
    /// What each paired headset was called when it last connected, by its
    /// key's public id, so the list can name one that isn't here now.
    var pairedHeadsetNames = UserDefaults.standard.dictionary(forKey: "pairedHeadsetNames") as? [String: String] ?? [:]

    var peerHeadsets: [UUID: HeadsetFacts] = [:]
    var pairingPhase: PairingPhase?

    var networkTest: NetworkTestStatus = .idle
    var encodeTest: EncodeTestStatus = .idle
    /// What changed, newest first, and what each change did to each platform.
    var changeLog: ChangeLog
    @ObservationIgnored var changeLogTask: Task<Void, Never>?

    /// Vision Pros with Vision HDMI open and not connected. The code waits for one.
    var seenHeadsets: [SeenHeadset] = [] { didSet { syncPairing() } }
    /// Local Network access was refused, so no Vision Pro can be seen.
    var presenceDenied = false
    /// Set once a Vision Pro with a saved pairing has had its seconds to reconnect.
    var reconnectHadItsChance = false { didSet { syncPairing() } }
    @ObservationIgnored var reconnectChance: Task<Void, Never>?
    let presence = HeadsetPresenceSearch()

    let stateFile: StateFile?
    private let keyStore: any PairingKeyStore
    private let discovery: LinkDiscovery
    private let watcher = DeviceWatcher()
    /// Watched, because the Pair buttons wake up when this is set.
    var link: HostLink?
    let soundRelay = SoundRelay()
    /// The sync test's reading at this Mac, while the Vision Pro measures.
    var syncAtMac: SyncReading?
    var syncTask: Task<Void, Never>?
    /// This Mac's load and dropped sound, sent with the sync reading.
    var soundStats: MacSoundStats?
    /// Whether this Mac's link for Mac Virtual Display is up, looked at with the stats.
    var desktopLinkUp: Bool?
    let processorLoad = ProcessorLoad()
    /// Shown on this Mac for as long as sound is going out. Whether it goes is
    /// the Vision Pro's switch, under its capture viewer (decided 19 Nov 2026).
    var soundSending = SoundSending.idle {
        // The headset waits while macOS asks: see `MacFacts.soundNeedsMicrophone`.
        didSet { if soundSending != oldValue { shareFacts() } }
    }
    /// Requests for the headset, sent in order by one task.
    @ObservationIgnored private let headsetRequests: AsyncStream<HeadsetRequest>.Continuation
    @ObservationIgnored private let headsetRequestStream: AsyncStream<HeadsetRequest>
    @ObservationIgnored var detectTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored var lastSharedFacts: SetupFacts?
    @ObservationIgnored var networkActivity: (any NSObjectProtocol)?
    /// True while a change to `answers` shouldn't count as the person's own.
    @ObservationIgnored var isUpdatingAnswers = false

    #if DEBUG
    let debug: DebugLaunch
    @ObservationIgnored var debugTestStarted = false
    #endif

    /// Counts the Vision Pro's internet tests asked for and stopped here, so
    /// each one's time limit knows its own.
    @ObservationIgnored var headsetInternetRun = 0

    var internetTest = InternetTestStatus.idle

    @ObservationIgnored var pairedChance: Task<Void, Never>?

    #if DEBUG
    /// Shows the Vision Pro as connected, for `--guide connected`.
    @ObservationIgnored var debugConnected = false
    /// Vision Pros shown as seen, for `--guide code`.
    @ObservationIgnored var debugSeen: [SeenHeadset]?
    #endif

    init() {
        #if DEBUG
        let debug = DebugLaunch.current
        self.debug = debug
        // A debug link run must leave the person's saved results and Keychain alone.
        stateFile = debug.keepsStateInMemory ? nil : StateFile.standard
        keyStore = debug.makeKeyStore()
        discovery = debug.listenPort.map(LinkDiscovery.fixedPort) ?? .bonjour
        #else
        stateFile = StateFile.standard
        keyStore = KeychainKeyStore()
        discovery = .bonjour
        #endif

        let saved = stateFile?.load() ?? SavedState()
        let catalogueStore = CatalogueStore()
        store = catalogueStore
        // Remote Play takes its words from the same catalogue.
        RemotePlayCenter.shared.catalogueSource = { [catalogueStore] in catalogueStore.catalogue }
        hasFinishedSetup = saved.hasFinishedSetup
        changeLog = saved.changeLog
        (headsetRequestStream, headsetRequests) = AsyncStream.makeStream()
        answers = saved.answers
        var results = saved.testResults
        if results.networkByConnection == nil {
            results.networkByConnection = Self.resultsByConnection(saved.testHistory, current: results.network, on: saved.networkResultConnection, strap: catalogueStore.catalogue.strap)
        }
        testResults = results
        lastHeadset = saved.lastHeadset
        rememberedControllers = saved.knownControllers ?? []
        networkResultConnection = saved.networkResultConnection
        testHistory = saved.testHistory
        screenState = saved.screen ?? ScreenState(platform: saved.lastPlatform.flatMap(PlayTarget.init(rawValue:)))

        #if DEBUG
        // A link run skips setup, unless it's there to test a setup screen.
        if debug.usesLink, debug.guide == nil { hasFinishedSetup = true }
        debug.guide.map(openForDebug)
        #endif
    }

    // MARK: Worked out from the facts

    /// The headset to advise on: the newest one connected, or the last one seen,
    /// marked as old so nothing it said about heat or display rate reads as current.
    var headset: HeadsetFacts? {
        #if DEBUG
        if let wired = debug.sampleHeadset {
            var sample = ScreenshotSample.headset(onEthernet: wired)
            if debug.sampleCardStrap {
                sample.captureDevices = [CaptureDeviceFact(name: "Elgato 4K X", modelID: "UVC Camera VendorID_4057 ProductID_156")]
                sample.captureSignal = true
            }
            return sample
        }
        #endif
        if let live = connectedPeers.last.flatMap({ peerHeadsets[$0.id] }) { return live }
        var saved = lastHeadset
        saved?.isFromEarlier = true
        return saved
    }

    /// Everything known, with the network result for the way the two are
    /// connected now: that connection's own latest, when one was kept.
    var facts: SetupFacts {
        currentConnectionFacts(allFacts, catalogue: store.catalogue).facts
    }

    /// Everything known, with the newest network result whatever it was measured on.
    var allFacts: SetupFacts {
        SetupFacts(mac: mac, headset: headset, answers: answers, testResults: testResults)
    }

    var isConnected: Bool {
        if case .connected = linkState { true } else { false }
    }

    /// False until the link is ready, which is only a moment after launch.
    var canPair: Bool { link != nil }

    var hasPairedHeadset: Bool {
        linkState != .notPaired
    }

    /// One plain line about the connection.
    var connectionLine: String {
        switch linkState {
        case .notPaired: "No headset paired"
        case .searching: "Waiting for your headset"
        case .connecting: "Connecting to your headset"
        case .connected(let peer): "\(name(of: peer)) connected"
        case .failed(let failure): failure.message(in: store.catalogue)
        }
    }

    func name(of peer: LinkPeer) -> String {
        peerHeadsets[peer.id].map(store.catalogue.headsetTitle(for:)) ?? "Your headset"
    }

    // MARK: Launch

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        // Controllers connect and wake while another app, such as a game, is in front.
        GCController.shouldMonitorBackgroundEvents = true
        watcher.start { [weak self] in self?.somethingChanged() }
        await detect()
        // The GameController framework tells of controllers already connected only
        // a moment after it's first asked, so look again as things settle.
        somethingChanged()
        await startLink()
        startPresence()
        #if DEBUG
        if debug.runInternetTest { runInternetTest() }
        if debug.autoTest { Task { await runAutoTest() } }
        guard !debug.usesLink else { return }
        #endif
        await refreshGuidance(always: false)
    }

    private func startLink() async {
        // The Mac's model, never its computer name, which often holds a person's name.
        let displayName = mac.map { store.catalogue.macTitle(forIdentifier: $0.modelIdentifier) } ?? "Mac"
        let link = HostLink(keyStore: keyStore, facts: sharedFacts, options: LinkOptions(discovery: discovery, displayName: displayName))
        self.link = link
        Task { [weak self] in
            for await event in link.events {
                self?.handle(event)
            }
        }
        let requests = headsetRequestStream
        Task {
            for await request in requests {
                await link.setHeadsetRequest(request)
            }
        }
        syncHeadsetRequest()
        await link.setSoundStreamHandler { [weak self] sender in
            Task { @MainActor in
                guard let self else {
                    sender.close()
                    return
                }
                // The paired Vision Pro asks only while its viewer is open and
                // its sound switch is on.
                self.soundRelay.start(sender, cardNames: self.soundCardNames, smallPieces: self.liveHeadset?.soundInSmallPieces == true)
            }
        }
        soundRelay.whenRunningChanges { [weak self] running in
            Task { @MainActor [weak self] in
                self?.soundSending = running
            }
        }
        await link.start()
        linkState = await link.state
        syncPairing()

        #if DEBUG
        DebugLaunch.log("link state: \(DebugLaunch.describe(linkState))")
        // With `--guide`, the setup screen opens pairing itself.
        if debug.autoPairCode != nil, debug.guide == nil {
            do {
                try await link.openPairingWindow()
                DebugLaunch.log("pairing window open")
            } catch {
                DebugLaunch.fail("could not open pairing: \(error)")
            }
        }
        #endif
    }

    // MARK: Connecting

    /// Connected once means setup is done. A test asked of the Vision Pro ends
    /// when it goes away, so it isn't waiting there when it comes back.
    private func connectionChanged() {
        syncPairing()
        if isConnected {
            if !hasFinishedSetup { hasFinishedSetup = true }
        } else if headsetTest != nil {
            headsetTest = nil
        }
    }

    // MARK: The network picture

    /// The connection the current network result was measured on, if known.
    var networkTestedOn: String? {
        if let key = currentConnectionFacts(allFacts, catalogue: store.catalogue).testedOn { return key }
        guard let result = testResults.network, let known = networkResultConnection, known.measuredOn == result.measuredOn else { return nil }
        return known.macKey
    }

    /// What the tests found, as the fit rules read them.
    var findings: TestFindings {
        makeFindings(facts: facts, testedOn: networkTestedOn, catalogue: store.catalogue)
    }

    /// Why the headset isn't connected, when the link knows. Nil while it's only waiting.
    var linkProblem: String? {
        if case .failed(let failure) = linkState { return failure.message(in: store.catalogue) }
        return nil
    }

    /// What the Vision Pro is asked to show: a test asked for from its row, or nothing.
    private var wantedHeadsetRequest: HeadsetRequest {
        guard hasFinishedSetup, isConnected else { return .none }
        switch headsetTest {
        case .sharpness: return .sharpnessTest
        case .smoothness: return .smoothnessTest
        case .headsetInternet: return .internetTest
        case .network, .encode, .internet, nil: return .none
        }
    }

    private func syncHeadsetRequest() {
        headsetRequests.yield(wantedHeadsetRequest)
    }

}

// MARK: - The platform screen

extension AppModel: PlatformScreenSource {
    var catalogue: Catalogue { store.catalogue }
    var latestChange: SetupChange? { changeLog.latest }
    var networkTestFailure: LinkFailure? {
        if case .failed(let failure) = networkTest { failure } else { nil }
    }
    var encodeProgress: EncodeProgress? {
        if case .running(let progress) = encodeTest { progress } else { nil }
    }
    var isHeadset: Bool { false }
    var isInternetTestRunning: Bool { internetTest == .running }
    var internetTestFailed: Bool { internetTest == .failed }
    var isHeadsetInternetTestRunning: Bool { headsetTest == .headsetInternet }
}
