// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import Foundation
import GameController
import Network
import Observation
import VisionHDMICore

/// Where the capture viewer's sound plays, chosen under its picture.
enum CaptureSoundOutput: String, CaseIterable {
    /// Relayed from the Mac and played here.
    case visionPro
    /// Played by the Mac itself, such as to Bluetooth headphones on it.
    case mac
    case off
}

enum NetworkTestStatus: Equatable {
    case idle, running
    case failed(LinkFailure)
}

/// Everything the app knows. Views read this, and it's the only thing that talks
/// to the link.
/// The Vision Pro's own internet test.
enum HeadsetInternetTestStatus: Equatable {
    case idle, running, failed
}

@MainActor
@Observable
final class AppModel {
    let store = CatalogueStore(reader: .headset)
    /// What the capture viewer saw and did, and the link and heat, for a tester to share.
    let diary = ViewerDiary()
    /// The capture viewer while its window is open, for its menu's window.
    var viewer: CaptureViewerModel?

    /// What this person told us. Saved and sent to the Mac on every change.
    var answers: PersonAnswers {
        didSet { answersChanged(from: oldValue) }
    }
    private(set) var results: TestResults
    /// The last facts heard from the paired Mac.
    private(set) var macFacts: SetupFacts?
    private(set) var linkState = LinkState.notPaired
    private(set) var hasPairing = false
    private(set) var foundMacs: [DiscoveredMac] = []
    /// The Mac's Remote Play sign-in and pairings, sent from there and waiting
    /// for this device's person to say whether to use them. Never shown or logged.
    private(set) var remotePlayHandover: String?
    var asksAboutHandover: Bool { remotePlayHandover != nil }

    /// The person's answer to the Mac's hand-over, told to the Mac.
    func answerHandover(use: Bool) {
        guard let text = remotePlayHandover else { return }
        remotePlayHandover = nil
        let taken = use && RemotePlayCenter.shared.adopt(text)
        Task { await link.answerRemotePlayHandover(taken: taken) }
    }
    /// The code to compare with the Mac's, while pairing waits for the person.
    private(set) var pairingCode: String?
    /// True once the person here has said the codes match, until pairing ends.
    private(set) var pairingMatched = false
    @ObservationIgnored private var pairingAnswer: CheckedContinuation<Bool, Never>?
    private(set) var networkTest = NetworkTestStatus.idle
    private(set) var forgetFailure: LinkFailure?
    /// What the Mac's current step needs here. Nothing, unless it's a headset test.
    private(set) var headsetRequest = HeadsetRequest.none
    /// A test started here, from its part on the platform screen.
    var localTest: SetupTest?
    /// This Vision Pro's own internet test, which runs here without a screen of its own.
    private(set) var internetTest = HeadsetInternetTestStatus.idle
    /// The platform chosen and the parts open, the same on the Mac and kept
    /// between launches.
    var screenState = ScreenState() {
        didSet {
            guard screenState != oldValue else { return }
            save()
            sendFacts()
        }
    }
    /// The Mac's connection, as `networkConnectionKey`, when the network result
    /// arrived, and that result's time.
    private var networkResultConnection: (key: String, measuredOn: Date)?

    /// Detected facts. `headset` adds the model from the current catalogue.
    private var detected: HeadsetFacts

    /// A capture card on the strap. The capture viewer opens while there is one.
    var hasCaptureCard: Bool {
        detected.captureDevices.contains { !$0.isPersonalDevice }
    }

    @ObservationIgnored private let keyStore: any PairingKeyStore
    @ObservationIgnored private let link: HeadsetLink

    /// True while the connected Mac has a capture device's sound it can send,
    /// such as a USB HDMI stick on the card's HDMI out. The viewer's sound
    /// switch shows only then. False from a Mac app that sent sound only after
    /// a yes on the Mac: asking would only be ignored, again and again.
    var macHasCaptureSound: Bool {
        isConnected && macFacts?.mac?.captureSound == true
    }

    /// True while the connected Mac may not use the microphone, so it can't
    /// read its capture device's sound: macOS is asking there, or the answer was no.
    var macNeedsMicrophone: Bool {
        isConnected && macFacts?.mac?.soundNeedsMicrophone == true
    }

    /// Where the capture viewer's sound plays: here, on the Mac, or nowhere.
    /// The Vision Pro until the person picks another, and kept between launches
    /// (decided 19 Nov 2026).
    var soundOutput: CaptureSoundOutput {
        didSet {
            guard soundOutput != oldValue else { return }
            save()
        }
    }

    /// How the capture viewer plays the Mac's sound, from the Logs' sound tests
    /// in a debug build. Kept between launches; the default is what ships.
    var soundLab: SoundLab {
        didSet {
            guard soundLab != oldValue else { return }
            save()
        }
    }
    /// How the viewer's picture and screen were last set: Curved and its
    /// amount, 3D and its strength, Smooth motion, a card's picture size.
    /// Kept between launches.
    var viewerLook = ViewerLook() {
        didSet {
            guard viewerLook != oldValue else { return }
            save()
        }
    }
    /// Where the sound's two points sit when it comes from the picture's
    /// edges, as moved by hand in Sound & picture. Kept between launches.
    var soundSpread: SoundSpread {
        didSet {
            guard soundSpread != oldValue else { return }
            save()
        }
    }
    /// The sound tests' live line: the last few seconds' counts.
    var soundLabStatus = ""
    /// Two more of the Logs' tests, off at each launch: the sound fading around
    /// a gap, and 3D's depth held steadier.
    var softGaps = false
    var steadyDepth = false
    var gentleCatchUp = false
    /// The Vision Pro sends a little every 20 ms to keep its Wi-Fi awake for
    /// the sound. See `SoundStreamReceiver.keepLinkAwake`.
    var keepLinkAwake = false
    /// The sound comes in datagrams, each sent once, instead of on a
    /// connection that resends. On unless switched off in the tests: on the
    /// connection, one brief absence of the Vision Pro's radio left a third
    /// of the sound being resent for a minute or more, and in datagrams the
    /// rounds had no breaks (20 Nov 2026). A Mac app that can't send them, or
    /// a network that won't carry them, gets the connection as before.
    var soundWithoutResends = true
    /// The viewer starts its sound again by itself when it comes in gulps
    /// (decided 20 Nov 2026). On unless switched off in the tests.
    var soundStartsAgain = true
    /// Asks the Mac to capture its sound in smaller pieces. See `HeadsetFacts.soundInSmallPieces`.
    var smallMacPieces = false {
        didSet {
            guard smallMacPieces != oldValue else { return }
            updateDetected { $0.soundInSmallPieces = smallMacPieces ? true : nil }
        }
    }

    /// The Logs' sync test: times the sync test video's flashes and beeps, and
    /// asks the Mac to do the same. Off at each launch.
    var measuringSync = false {
        didSet {
            guard measuringSync != oldValue else { return }
            updateDetected { $0.measuringSync = measuringSync ? true : nil }
        }
    }
    @ObservationIgnored let syncBench = SyncBench()
    /// What the Mac said of its own load and dropped sound, the last ten minutes of it.
    var macSoundHistory: [MacSoundSample] = []
    /// Each round of the test video heard so far, the newest last.
    var syncRounds: [SyncRound] = []
    /// When Mac Virtual Display last stopped showing the Mac's desktop here,
    /// if it has since the app opened. Its effect on the sound outlasts it.
    @ObservationIgnored var desktopClosedAt: ContinuousClock.Instant?

    /// Tells the Mac whether to play its capture device's sound itself, while
    /// the viewer is open with its sound set to the Mac.
    func setSoundOnMac(_ on: Bool) {
        updateDetected { $0.soundOnMac = on ? true : nil }
    }

    func openSoundStream(onBytes: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable () -> Void) async -> SoundStreamReceiver? {
        try? await link.openSoundStream(onBytes: onBytes, onEnd: onEnd)
    }

    /// The sound in datagrams, each sent once. Nil when the Mac's app can't, or it couldn't be opened.
    func openSoundDatagrams(onBytes: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable () -> Void) async -> SoundStreamReceiver? {
        guard await link.macSendsSoundDatagrams else { return nil }
        return try? await link.openSoundDatagrams(onBytes: onBytes, onEnd: onEnd)
    }
    /// Says on the local network that Vision HDMI is open here, while not connected.
    @ObservationIgnored private let presence = HeadsetPresence()
    /// True while the connect page shows, so the announcement follows the pairing.
    @ObservationIgnored private var isAnnouncing = false
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var hasStarted = false
    /// True while a change to `answers` shouldn't count as the person's own.
    @ObservationIgnored private var isUpdatingAnswers = false
    #if DEBUG
    @ObservationIgnored private var debugPairingStarted = false
    @ObservationIgnored private var debugTestStarted = false
    #endif

    init() {
        let saved = SavedSetup.load()
        answers = saved.answers
        results = saved.testResults
        macFacts = saved.macFacts
        soundOutput = saved.soundOutput.flatMap(CaptureSoundOutput.init(rawValue:)) ?? .visionPro
        // Only the buffer's size is left to set: the other kinds of buffer
        // were tried and dropped (decided 21 Nov 2026).
        var lab = saved.soundLab ?? SoundLab()
        if lab.buffer != .manual || lab.manualMilliseconds == nil {
            lab.buffer = .manual
            lab.manualMilliseconds = lab.manualMilliseconds ?? SoundLab.withoutResendsMilliseconds
        }
        soundLab = lab
        soundSpread = saved.soundSpread ?? SoundSpread()
        viewerLook = saved.viewerLook ?? ViewerLook()
        screenState = saved.screen ?? ScreenState(platform: saved.lastPlatform.flatMap(PlayTarget.init(rawValue:)))
        if let key = saved.networkTestedOn, let measuredOn = saved.networkTestedAt {
            networkResultConnection = (key, measuredOn)
        }

        // Remote Play takes its words from the same catalogue.
        RemotePlayCenter.shared.catalogueSource = { [store] in store.catalogue }
        let catalogue = store.catalogue
        var facts = HeadsetFacts(
            model: .unknown,
            modelIdentifier: HeadsetDetector.modelIdentifier(),
            visionOSVersion: HeadsetDetector.visionOSVersion(),
            hardwareAV1Decode: HeadsetDetector.hasHardwareAV1Decode(),
            captureDevices: HeadsetDetector.captureDevices(catalogue: catalogue),
            networkInterfaceTypes: [],
            thermalState: HeadsetDetector.thermalState(),
            measuredDisplayRateHz: saved.testResults.smoothness?.measuredRateBeforeHz,
            controllers: HeadsetDetector.controllers(),
            knownControllers: saved.knownControllers
        )
        facts.appVersion = Catalogue.appVersion
        detected = facts

        let keys = Self.makeKeyStore()
        keyStore = keys
        // The first thing the Mac hears, so the model has to be right already.
        let identified = Self.identified(facts, in: catalogue)
        link = HeadsetLink(keyStore: keys, facts: SetupFacts(headset: identified, answers: saved.answers, testResults: saved.testResults, screen: saved.screen))
        hasPairing = Self.hasKey(in: keys)
        #if DEBUG
        let debug = DebugLaunch.current
        if let wired = debug.sampleMac {
            // App Store screenshots: a sample Mac, paired and connected, every test run.
            hasPairing = true
            detected = ScreenshotSample.headset(onEthernet: wired)
            var mac = ScreenshotSample.mac()
            if debug.samplePlaying {
                detected.captureDevices = [CaptureDeviceFact(name: "Elgato 4K X", modelID: "UVC Camera VendorID_4057 ProductID_156")]
                detected.captureSignal = true
                detected.soundFromMac = true
                answers.strap = .gen2
                answers.soundWay = .fromMac
                mac.ethernet = [EthernetFact(name: "en9", linkSpeedMbps: 1000)]
                mac.wifi = nil
                mac.displayNames = ["Built-in Retina Display"]
                mac.visionVirtualDisplayActive = false
                mac.virtualDisplaySize = nil
                mac.captureSound = true
            }
            macFacts = SetupFacts(mac: mac, answers: answers)
            results = ScreenshotSample.results(for: setup, catalogue: catalogue)
        }
        if let platform = debug.platform.flatMap(PlayTarget.init(rawValue:)) {
            answers.wants.insert(platform)
            screenState.platform = platform
            if let way = debug.way { answers.chosenWays[platform.rawValue] = way }
        }
        if debug.simplePicture { screenState.simplePicture = true }
        if debug.multiplayer { answers.playsMultiplayer = true }
        #endif
    }

    /// An unsigned simulator build can't reach the Keychain, so it keeps the key
    /// in memory and pairing won't survive a relaunch. A real headset always uses
    /// the Keychain.
    private static func makeKeyStore() -> any PairingKeyStore {
        let keychain = KeychainKeyStore()
        #if targetEnvironment(simulator)
        if (try? keychain.allKeys()) == nil {
            return InMemoryKeyStore()
        }
        #endif
        return keychain
    }

    private static func hasKey(in keys: any PairingKeyStore) -> Bool {
        (try? keys.allKeys().isEmpty == false) ?? false
    }

    // MARK: Reading

    var catalogue: Catalogue { store.catalogue }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// Read from the catalogue each time, so a new headset needs no release.
    var headset: HeadsetFacts {
        Self.identified(detected, in: catalogue)
    }

    private static func identified(_ facts: HeadsetFacts, in catalogue: Catalogue) -> HeadsetFacts {
        var facts = facts
        var simulated = isSimulator
        #if DEBUG
        // A sample for screenshots is a real Vision Pro (M5), even in the simulator.
        if DebugLaunch.current.sampleMac != nil { simulated = false }
        #endif
        facts.model = simulated ? .simulator : catalogue.headsetModel(forIdentifier: facts.modelIdentifier)
        return facts
    }

    var headsetName: String {
        catalogue.headsetTitle(for: headset)
    }

    var isConnected: Bool {
        #if DEBUG
        if DebugLaunch.current.sampleMac != nil { return true }
        #endif
        if case .connected = linkState { return true } else { return false }
    }

    /// What this headset tells the Mac.
    private var ownFacts: SetupFacts {
        SetupFacts(headset: headset, answers: answers, testResults: results, screen: screenState)
    }

    /// Both sets of facts when paired, or the headset's alone.
    var setup: SetupFacts {
        guard hasPairing, var peer = macFacts else { return ownFacts }
        // Facts saved earlier can't prove the virtual display is on right now.
        if !isConnected { peer.mac?.visionVirtualDisplayActive = false }
        return ownFacts.merging(peer: peer)
    }

    var guidance: Guidance {
        makeGuidance(facts: setup, catalogue: catalogue)
    }

    /// The Mac's facts, if they're known.
    var mac: MacFacts? {
        hasPairing ? macFacts?.mac : nil
    }

    var macName: String? {
        mac.map { $0.friendlyName ?? catalogue.macTitle(forIdentifier: $0.modelIdentifier) }
    }

    // MARK: Starting up

    /// Safe to call more than once. The window that calls it can close and reopen.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        watchHardware()
        Task {
            for await event in link.events {
                handle(event)
            }
        }

        #if DEBUG
        let debug = DebugLaunch.current
        if debug.dumpFacts {
            await dumpFactsAndExit()
            return
        }
        if debug.sampleMac != nil {
            // A sample Mac: nothing to connect to.
        } else if debug.drivesLink {
            await startDebugLink(debug)
        } else {
            await link.start()
        }
        #else
        await link.start()
        #endif

        await store.refreshIfDue()
    }

    private func watchHardware() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let kinds = HeadsetDetector.interfaceKinds(in: path)
            Task { @MainActor in
                self?.updateDetected { $0.networkInterfaceTypes = kinds }
                // A new network is the moment a lost Mac is most likely back.
                self?.reconnectIfNeeded()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "VisionHDMI.path"))

        watch(ProcessInfo.thermalStateDidChangeNotification) { model in
            model.updateDetected { $0.thermalState = HeadsetDetector.thermalState() }
            model.diary.note(Self.heatWords(ProcessInfo.processInfo.thermalState))
        }
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            watch(name) { model in model.readControllers() }
        }
        // The GameController framework tells of controllers already connected only
        // a moment after it's first asked, so look again as things settle.
        Task { [weak self] in
            for wait in [Duration.seconds(1), .seconds(4)] {
                try? await Task.sleep(for: wait)
                self?.readControllers()
            }
        }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            watch(name) { model in
                let devices = HeadsetDetector.captureDevices(catalogue: model.catalogue)
                model.updateDetected { $0.captureDevices = devices }
            }
        }
    }

    /// The controllers connected now, and those that have connected before but
    /// aren't now, remembered across launches.
    private func readControllers() {
        let connected = HeadsetDetector.controllers()
        var known = detected.knownControllers ?? []
        known.removeAll { pad in connected.contains { $0.name == pad.name } }
        let everConnected = Set((detected.controllers ?? []).map(\.name)).union(connected.map(\.name))
        // A controller that was connected and isn't now is one to turn on.
        for name in everConnected where !connected.contains(where: { $0.name == name }) && !known.contains(where: { $0.name == name }) {
            known.append(ControllerFact(name: name))
        }
        // Read a moment after launch and at each controller notice, mostly
        // with nothing new: saved only when something is.
        guard detected.controllers != connected || detected.knownControllers != known else { return }
        updateDetected {
            $0.controllers = connected
            $0.knownControllers = known
        }
        save()
    }

    private func watch(_ name: Notification.Name, _ action: @escaping @MainActor (AppModel) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
    }

    /// Whether the capture viewer shows a picture from the card on the strap. The
    /// Mac turns its HDMI link green on it.
    func setCaptureSignal(_ signal: Bool) {
        updateDetected { $0.captureSignal = signal }
    }

    /// Whether the capture viewer plays the card's sound relayed by the Mac. The
    /// sound's part counts it as chosen while it does.
    func setSoundFromMac(_ playing: Bool) {
        updateDetected { $0.soundFromMac = playing }
    }

    private func updateDetected(_ change: (inout HeadsetFacts) -> Void) {
        #if DEBUG
        // A sample for screenshots stays as it is.
        if DebugLaunch.current.sampleMac != nil { return }
        #endif
        var facts = detected
        change(&facts)
        guard facts != detected else { return }
        detected = facts
        sendFacts()
    }

    // MARK: Link events

    private func handle(_ event: LinkEvent) {
        switch event {
        case .stateChanged(let state):
            noteLink(from: linkState, to: state)
            linkState = state
            hasPairing = Self.hasKey(in: keyStore)
            // A saved pairing found or lost changes what the Mac should wait for.
            if isAnnouncing, !isConnected {
                let presence = presence
                let hasKey = hasPairing
                Task { await presence.announce(hasKey: hasKey) }
            }
            // A Mac that's gone can't be asking for anything.
            if !isConnected { headsetRequest = .none }
            #if DEBUG
            debugStateChanged(state)
            #endif
        case .pairingWindowChanged:
            break
        case .pairingFinished:
            hasPairing = Self.hasKey(in: keyStore)
        case .macsFound(let macs):
            foundMacs = macs
            #if DEBUG
            debugPairIfWaiting(macs)
            #endif
        case .peerFactsChanged(_, let facts):
            if macFacts?.mac?.visionVirtualDisplayActive == true, facts.mac?.visionVirtualDisplayActive != true {
                desktopClosedAt = .now
            }
            macFacts = facts
            if let stats = facts.mac?.soundStats {
                macSoundHistory.append(MacSoundSample(at: SyncBench.now, stats: stats))
                if macSoundHistory.count > 120 { macSoundHistory.removeFirst(macSoundHistory.count - 120) }
            }
            results = results.merging(facts.testResults)
            // A Mac app from before the two told each other their versions drops
            // what it doesn't know, so its copy can't take those away here.
            let fromOlderApp = facts.mac?.appVersion == nil
            adoptAnswers(from: facts.answers, fromOlderApp: fromOlderApp)
            // What the Mac shows, when it changed there last.
            let newest = screenState.newest(facts.screen, fromOlderApp: fromOlderApp)
            if newest != screenState { screenState = newest }
            save()
            #if DEBUG
            DebugLaunch.log("peer facts: \(macName ?? "unknown Mac")")
            #endif
        case .testResultsReceived(let received):
            results = results.merging(received)
            save()
        case .networkTestStarted:
            networkTest = .running
        case .networkTestFinished(let result):
            networkTest = .idle
            // Kept as the newest and as this connection's own.
            let key = networkConnectionKey(setup, catalogue: catalogue)
            results.recordNetwork(result, on: key)
            if let key {
                networkResultConnection = (key, result.measuredOn)
            }
            save()
            sendFacts()
        case .networkTestFailed(let failure):
            networkTest = .failed(failure)
        case .remotePlayHandover(let text):
            // The Mac's sign-in and pairings, sent when asked for there.
            // Held until the person here says yes. While playing, pairing or
            // signing in it couldn't be taken anyway, so the Mac hears no at once.
            if RemotePlayCenter.shared.canAdopt, remotePlayHandover == nil {
                remotePlayHandover = text
            } else {
                Task { await link.answerRemotePlayHandover(taken: false) }
            }
        case .headsetRequestChanged(let request):
            headsetRequest = request
            #if DEBUG
            DebugLaunch.log("mac asks for: \(request.name)")
            #endif
            if request == .internetTest { runInternetTest() }
        }
    }

    /// The link's changes worth a line in the diary: connected, lost, and each new
    /// failure, not every retry while the Mac is away.
    private func noteLink(from old: LinkState, to new: LinkState) {
        let words: String
        switch (old, new) {
        case (.connected, .connected):
            return
        case (_, .connected(let peer)):
            words = "Connected to the Mac (\(peer.name))"
        case (.connected, _):
            words = "Lost the Mac; looking for it again"
        case (_, .failed(let failure)):
            words = "Couldn't connect to the Mac: \(failure.message(in: catalogue))"
        default:
            return
        }
        guard words != lastLinkNote else { return }
        lastLinkNote = words
        diary.note(words)
    }

    @ObservationIgnored private var lastLinkNote: String?

    static func heatWords(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Heat: back to normal"
        case .fair: "Heat: the headset is warming up (fair)"
        case .serious: "Heat: the headset is hot (serious), so visionOS may slow apps down"
        case .critical: "Heat: the headset is very hot (critical)"
        @unknown default: "Heat: changed"
        }
    }

    /// Tries the Mac at once, for when the app comes back to the front or the
    /// network changes, rather than waiting for the next retry.
    func reconnectIfNeeded() {
        guard hasStarted, hasPairing, !isConnected else { return }
        let link = link
        Task { await link.retryNow() }
    }

    // MARK: Pairing

    /// The connect page is showing: look for a Mac offering a code, and tell
    /// Macs nearby that Vision HDMI is open here, so a Mac shows its code only now.
    func beginPairing() async {
        // After a rejected key the old pairing is no use, so start clean.
        if case .failed(.keyRejected) = linkState {
            try? await link.forgetPairing()
            hasPairing = false
        }
        isAnnouncing = true
        await presence.announce(hasKey: hasPairing)
        await link.startPairingSearch()
    }

    func endPairing() async {
        isAnnouncing = false
        await presence.stop()
        await link.stopPairingSearch()
        foundMacs = []
    }

    /// Pairs with a Mac: shows `pairingCode` for the person to compare, waits
    /// for `answerPairing`, then saves the key and connects. The returned
    /// failure is nil when it worked.
    func pair(with mac: DiscoveredMac) async -> LinkFailure? {
        defer { endPairingQuestion() }
        do {
            try await link.pair(with: mac) { [weak self] code in
                await self?.askWhetherCodesMatch(code) ?? false
            }
            hasPairing = true
            return nil
        } catch {
            return error as? LinkFailure ?? .couldNotReach
        }
    }

    private func askWhetherCodesMatch(_ code: String) async -> Bool {
        endPairingQuestion()
        #if DEBUG
        // `--auto-pair` runs with nobody there to press.
        if DebugLaunch.current.autoPairCode != nil {
            DebugLaunch.log("pairing code shown; saying it matches")
            return true
        }
        #endif
        pairingCode = code
        return await withCheckedContinuation { pairingAnswer = $0 }
    }

    #if DEBUG
    /// `--pairing-sample`: a made-up code on screen, for screenshots.
    func showSamplePairing(matched: Bool) {
        pairingCode = "482913"
        pairingMatched = matched
    }
    #endif

    /// The person's answer: whether the Mac shows the same code.
    func answerPairing(codesMatch: Bool) {
        guard let answer = pairingAnswer else { return }
        pairingAnswer = nil
        pairingMatched = codesMatch
        if !codesMatch { pairingCode = nil }
        answer.resume(returning: codesMatch)
    }

    /// Pairing ended, by an answer or without one.
    private func endPairingQuestion() {
        pairingAnswer?.resume(returning: false)
        pairingAnswer = nil
        pairingCode = nil
        pairingMatched = false
    }

    func forgetMac() async {
        do {
            try await link.forgetPairing()
            forgetFailure = nil
            macFacts = nil
            hasPairing = false
            save()
        } catch {
            forgetFailure = error as? LinkFailure ?? .keyStorageFailed
        }
    }

    // MARK: Tests

    func runNetworkTest() {
        guard networkTest != .running else { return }
        networkTest = .running
        let plan = catalogue.networkTest
        Task {
            do {
                // The result arrives as an event, the same as a test started on the Mac.
                _ = try await link.runNetworkTest(plan: plan)
            } catch {
                networkTest = .failed(error as? LinkFailure ?? .testFailed)
            }
        }
    }

    func record(sharpness result: SharpnessResult) {
        results.sharpness = result
        resultsChanged()
    }

    func record(smoothness result: SmoothnessResult) {
        results.smoothness = result
        detected.measuredDisplayRateHz = result.measuredRateBeforeHz
        resultsChanged()
    }

    private func resultsChanged() {
        save()
        sendFacts()
        let results = results
        Task { await link.sendTestResults(results) }
    }

    /// Up to date with what the catalogue says now.
    func note(withPrefix prefix: String) -> GuidanceNote? {
        guidance.notes.first { $0.id.hasPrefix(prefix) }
    }

    // MARK: Saving and sending

    private func answersChanged(from old: PersonAnswers) {
        guard answers != old, !isUpdatingAnswers else { return }
        isUpdatingAnswers = true
        answers.changedOn = Date()
        isUpdatingAnswers = false
        save()
        sendFacts()
    }

    /// The person answers once, on either device, and the newest answers win.
    private func adoptAnswers(from peer: PersonAnswers, fromOlderApp: Bool) {
        let newest = answers.newest(peer, fromOlderApp: fromOlderApp)
        guard newest != answers else { return }
        isUpdatingAnswers = true
        answers = newest
        isUpdatingAnswers = false
        sendFacts()
    }

    private func save() {
        var saved = SavedSetup(answers: answers, testResults: results, macFacts: macFacts)
        saved.screen = screenState
        saved.lastPlatform = screenState.platform?.rawValue
        saved.networkTestedOn = networkResultConnection?.key
        saved.networkTestedAt = networkResultConnection?.measuredOn
        saved.knownControllers = Self.remembered(detected)
        saved.soundOutput = soundOutput == .visionPro ? nil : soundOutput.rawValue
        saved.soundLab = soundLab == SoundLab() ? nil : soundLab
        saved.soundSpread = soundSpread == SoundSpread() ? nil : soundSpread
        saved.viewerLook = viewerLook == ViewerLook() ? nil : viewerLook
        saved.save()
    }

    /// Every controller this Vision Pro has seen, connected now or not.
    private static func remembered(_ facts: HeadsetFacts) -> [ControllerFact] {
        var all = facts.knownControllers ?? []
        for pad in facts.controllers ?? [] where !all.contains(where: { $0.name == pad.name }) { all.append(pad) }
        return all
    }

    private func sendFacts() {
        let facts = ownFacts
        Task { await link.updateFacts(facts) }
    }

    // MARK: Debug launch arguments

    #if DEBUG
    private func dumpFactsAndExit() async {
        // The network path arrives a moment after launch.
        for _ in 0..<40 where detected.networkInterfaceTypes.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        DebugLaunch.printJSON(headset)
        exit(0)
    }

    private func startDebugLink(_ debug: DebugLaunch) async {
        guard let connect = debug.connect else {
            await link.start()
            if debug.autoPairCode != nil, !Self.hasKey(in: keyStore) {
                await link.startPairingSearch()
            }
            return
        }
        if debug.autoPairCode != nil, !Self.hasKey(in: keyStore) {
            await pairDirectly(host: connect.host, port: LinkPorts(fixedPort: connect.port).pairing)
        }
        await link.connect(host: connect.host, port: connect.port)
    }

    /// The Mac may still be starting, so this keeps trying for a minute.
    private func pairDirectly(host: String, port: UInt16) async {
        for _ in 0..<60 {
            do {
                try await link.pair(host: host, port: port) { code in
                    DebugLaunch.log("pairing code shown; saying it matches")
                    return true
                }
                hasPairing = true
                DebugLaunch.log("paired")
                return
            } catch LinkFailure.pairingStopped {
                DebugLaunch.log("pairing failed: pairingStopped")
                return
            } catch {
                try? await Task.sleep(for: .seconds(1))
            }
        }
        DebugLaunch.log("pairing failed: gave up")
    }

    private func debugPairIfWaiting(_ macs: [DiscoveredMac]) {
        guard let mac = macs.first, DebugLaunch.current.autoPairCode != nil, !debugPairingStarted else { return }
        debugPairingStarted = true
        DebugLaunch.log("found: \(mac.name)")
        Task {
            let failure = await pair(with: mac)
            DebugLaunch.log(failure.map { "pairing failed: \($0.rawValue)" } ?? "paired")
        }
    }

    private func debugStateChanged(_ state: LinkState) {
        switch state {
        case .notPaired: DebugLaunch.log("link: notPaired")
        case .searching: DebugLaunch.log("link: searching")
        case .connecting: DebugLaunch.log("link: connecting")
        case .connected(let peer): DebugLaunch.log("link: connected to \(peer.name)")
        case .failed(let failure): DebugLaunch.log("link: failed \(failure.rawValue)")
        }
        guard case .connected = state, DebugLaunch.current.runNetworkTest, !debugTestStarted else { return }
        debugTestStarted = true
        let plan = catalogue.networkTest
        Task {
            do {
                let result = try await link.runNetworkTest(plan: plan)
                DebugLaunch.printJSON(result)
                // Long enough for the result to reach the Mac.
                try await Task.sleep(for: .seconds(1))
                exit(0)
            } catch {
                DebugLaunch.log("network test failed: \(error)")
                exit(1)
            }
        }
    }
    #endif
}

// MARK: - The platform screen

extension AppModel: PlatformScreenSource {
    var syncAtMac: SyncReading? { mac?.syncAtMac }

    /// With the network result for the way the two are connected now: that
    /// connection's own latest, when one was kept.
    var facts: SetupFacts { currentConnectionFacts(setup, catalogue: catalogue).facts }

    /// The Mac's facts count as now only while it's connected.
    var findings: TestFindings {
        makeFindings(facts: facts, testedOn: networkTestedOn, macIsLive: isConnected, catalogue: catalogue)
    }

    var networkTestedOn: String? {
        if let key = currentConnectionFacts(setup, catalogue: catalogue).testedOn { return key }
        guard let known = networkResultConnection, known.measuredOn == results.network?.measuredOn else { return nil }
        return known.key
    }

    /// This is the Vision Pro app, so it's open; connected or not is the Mac's side.
    var headsetApp: LinkSituation.HeadsetApp {
        isConnected ? .connected : .seen(hasKey: hasPairing)
    }

    var latestChange: SetupChange? { nil }
    var isNetworkTestRunning: Bool { networkTest == .running }
    var networkTestFailure: LinkFailure? {
        if case .failed(let failure) = networkTest { failure } else { nil }
    }
    var encodeProgress: EncodeProgress? { nil }
    /// Tests started here take over the window, so none shows as running on the screen.
    var headsetTest: SetupTest? { nil }
    var isHeadset: Bool { true }
    /// The Mac's internet test runs only on the Mac.
    var isInternetTestRunning: Bool { false }
    var internetTestFailed: Bool { false }
    var isHeadsetInternetTestRunning: Bool { internetTest == .running }
    var headsetInternetTestFailed: Bool { internetTest == .failed }

    func runTest(_ test: SetupTest) {
        switch test {
        case .network: runNetworkTest()
        case .sharpness, .smoothness: localTest = test
        case .headsetInternet: runInternetTest()
        case .encode, .internet: break
        }
    }

    /// This Vision Pro's internet, against Apple's test servers, as GeForce NOW
    /// gets it. The result is tied to its link, Ethernet or Wi-Fi, and goes to
    /// the Mac with the rest.
    private func runInternetTest() {
        guard internetTest != .running else { return }
        internetTest = .running
        let connection = setup.headsetConnectionKey(catalogue: catalogue)
        Task {
            do {
                let result = try await InternetSpeedTest().run(headsetConnection: connection)
                results.headsetInternet = result
                internetTest = .idle
                save()
                sendFacts()
            } catch {
                internetTest = .failed
            }
        }
    }

    func stopHeadsetTest() {
        localTest = nil
    }
}

/// One of the Mac's reports of its own load, and when it came.
struct MacSoundSample: Identifiable, Equatable {
    let at: Double
    let stats: MacSoundStats
    var id: Double { at }
}

/// One round of the sync test video: where the sound played against the
/// picture during its beeps, and what its steady tone sounded like after.
struct SyncRound: Identifiable, Equatable {
    let id: Int
    let played: SyncReading?
    let tone: ToneReport
    /// True when the sound came in datagrams, each sent once.
    let inDatagrams: Bool
}
