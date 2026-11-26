// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import CoreMedia
import Foundation
import Observation
import RemotePlayKit
import VisionHDMICore

/// Remote Play for the whole app: who plays, the consoles, pairing, and the
/// one session. Let's play and the viewer share it, so signing in under Let's
/// play is known to the viewer when it opens.
@MainActor
@Observable
public final class RemotePlayCenter {
    public static let shared = RemotePlayCenter(core: TheRemotePlayCore(), surroundings: .real)

    public let finder: RemotePlayFinder
    public let feed = RemotePlayControllerFeed()

    /// The PS5 core, the controller and the rest of what is around the
    /// centre. The apps' centre has the real ones; a test gives its own.
    private let core: any RemotePlayCore
    private let controller: any RemotePlayControllerCalls
    private let saved: RemotePlaySavedState
    private let defaults: any RemotePlayDefaults
    private let log: RemotePlayLog
    private let sleep: @MainActor (Duration) async -> Void
    private let now: @MainActor () -> ContinuousClock.Instant
    private let watchNetwork: @MainActor (RemotePlayLog) -> @Sendable () -> Void

    /// `controller` is the centre's own `feed` unless another is given.
    init(core: any RemotePlayCore, controller: (any RemotePlayControllerCalls)? = nil, surroundings: RemotePlaySurroundings) {
        self.core = core
        self.controller = controller ?? feed
        saved = surroundings.saved
        defaults = surroundings.defaults
        log = surroundings.log
        sleep = surroundings.sleep
        now = surroundings.now
        watchNetwork = surroundings.watchNetwork
        finder = RemotePlayFinder(isOpen: { core.isOpen }, search: { core.search(probing: $0) })
        settings = RemotePlaySettings.load(from: surroundings.defaults)
        chosenConsoleID = surroundings.defaults.string(forKey: "remotePlay.console")
        probes = surroundings.defaults.bool(forKey: "remotePlay.probes")
    }

    private(set) var isOpen = false
    public private(set) var player: RemotePlayPlayer?
    public private(set) var playerName: String?
    /// Signed in to PlayStation Network now, not only known by account id.
    public private(set) var isSignedIn = false
    /// Consoles the core knows that aren't answering on this network now.
    private(set) var away: [RemotePlayConsole] = []
    /// The PS5s on the signed-in account, once asked for.
    public private(set) var accountConsoles: [RemotePlayAccountConsole]?

    public private(set) var signInStep: RemotePlaySignInStep?
    public private(set) var message: String?
    /// Where the words come from: the app's catalogue, so a downloaded one's
    /// words are used. Each app's model sets it; until then, the built-in copy.
    @ObservationIgnored public var catalogueSource: @MainActor () -> Catalogue = { .builtIn }
    public var catalogue: Catalogue { catalogueSource() }
    /// True while pairing, listing the account's consoles or starting a game.
    public var isBusy: Bool { busy.isBusy }
    private var busy = BusyCount()
    /// A stop asked for while a game is still starting. See `PlayStart`.
    private var starting = PlayStart()

    public private(set) var session: (any RemotePlayCoreSession)?
    public private(set) var state: RemotePlayState?
    public private(set) var step: RemotePlayConnectStep?
    public private(set) var statistics: RemotePlayStatistics?
    public private(set) var needsPasscode = false
    /// The text in the PS5's on-screen keyboard while it is open.
    public private(set) var keyboardText: String?
    public private(set) var pictureBlocked = false
    public private(set) var connectionWaiting = false
    public private(set) var playingConsole: RemotePlayConsole?
    public private(set) var microphoneOn = false
    /// Why the last session ended, until the next one starts.
    public private(set) var ending: String?

    public var settings: RemotePlaySettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            controller.feedbackOn = settings.controllerFeedback
            controller.sendsMotion = settings.controllerMotion
            if settings.steadierOnWiFi != oldValue.steadierOnWiFi {
                session?.setSoundReserve(milliseconds: settings.soundReserve)
                applyPictureLead?(settings.pictureLead)
            }
            session?.setVolume(Float(settings.volume))
            if settings.audio3D != oldValue.audio3D { session?.setAudio3D(settings.audio3D) }
        }
    }
    /// The console Let's play offers first, by its id. Kept between runs.
    public var chosenConsoleID: String? {
        didSet { defaults.set(chosenConsoleID, forKey: "remotePlay.console") }
    }
    /// Also try each address in turn, for a system that won't let the app broadcast.
    public var probes: Bool {
        didSet {
            defaults.set(probes, forKey: "remotePlay.probes")
            if isOpen { finder.start(probing: probes) }
        }
    }

    /// The console the viewer should play when it next opens: set by Let's
    /// play's Play button, taken by the viewer.
    private var pendingPlay: RemotePlayConsole?

    public func playWhenViewerOpens(_ console: RemotePlayConsole) { pendingPlay = console }

    public func takePendingPlay() -> RemotePlayConsole? {
        defer { pendingPlay = nil }
        return pendingPlay
    }

    /// Set by the player: takes a new picture lead when the setting changes while playing.
    public var applyPictureLead: ((Double) -> Void)?

    /// Set by the player: words for the fault log on what it decoded and showed.
    public var readPlayer: (() -> String)?

    private var signingIn: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var users = 0

    // MARK: Saved state

    /// Everything the core keeps: the sign-in, the consoles and the pairing keys.
    public static var savedText: String? { RemotePlayKeychain.shared.savedText }

    // MARK: Opening

    /// Opens the core and starts looking for consoles. Each screen that shows
    /// Remote Play calls this when it appears and `release()` when it goes;
    /// the search stops when nothing is showing it and nothing is playing.
    public func use() {
        users += 1
        guard !isOpen else {
            if !finder.isSearching { finder.start(probing: probes) }
            return
        }
        guard core.open(saved: saved) else {
            message = catalogue.text(.rpCouldNotOpen)
            log("open: failed")
            return
        }
        isOpen = true
        #if DEBUG
        // `--remote-play-sign-in`: start signing in at once, for a run nobody can tap.
        if ProcessInfo.processInfo.arguments.contains("--remote-play-sign-in") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.signIn()
            }
        }
        #endif
        log("open: ok, core \(core.coreVersion), saved text \(saved.load() == nil ? "none" : "present")")
        controller.feedbackOn = settings.controllerFeedback
        controller.sendsMotion = settings.controllerMotion
        refreshPlayer()
        finder.start(probing: probes)
    }

    public func release() {
        users = max(0, users - 1)
        if users == 0, session == nil { finder.stop() }
    }

    private func refreshPlayer() {
        player = core.player
        playerName = player.flatMap(core.name(of:))
        isSignedIn = player.map(core.isSignedIn) ?? false
        refreshAway()
    }

    private func refreshAway() {
        let near = Set(finder.view.consoles.map(\.id))
        away = core.knownConsoles.filter { $0.isPaired && !near.contains($0.id) }
    }

    /// The consoles to offer: those answering on this network, then paired ones that aren't.
    public var consoles: [RemotePlayConsole] { finder.view.consoles + away.filter { away in !finder.view.consoles.contains { $0.id == away.id } } }

    /// The console Let's play is about: the chosen one, else a paired one, else the first found.
    public var console: RemotePlayConsole? {
        let all = consoles
        return all.first { $0.id == chosenConsoleID } ?? all.first { $0.isPaired } ?? all.first
    }

    public func isNearby(_ console: RemotePlayConsole) -> Bool {
        finder.view.consoles.contains { $0.id == console.id && $0.presence != .notNearby }
    }

    // MARK: Who plays

    public func signIn() {
        guard signingIn == nil, isOpen else { return }
        signInStep = .preparing
        message = nil
        log("sign-in: started, core \(core.coreVersion)")
        #if os(macOS)
        let device = "Vision Captain on Mac"
        #else
        let device = "Vision Captain on Vision Pro"
        #endif
        signingIn = Task {
            let result = await core.signIn(deviceName: device) { [log] step in
                Task { @MainActor [weak self] in
                    log("sign-in step: \(step == .preparing ? "preparing" : step == .signingIn ? "signing in" : "awaiting approval")")
                    // A late step mustn't bring the code back after the end.
                    if self?.signingIn != nil { self?.signInStep = step }
                }
            }
            signingIn = nil
            signInStep = nil
            log("sign-in: \(result.map { _ in "signed in" })")
            if case .failure = result { log("http calls:\n" + core.recentHTTPCalls) }
            switch result {
            case .success: refreshPlayer()
            case .failure(.cancelled): break
            case .failure(.declined): message = catalogue.text(.rpSignInRefused)
            case .failure(.expired): message = catalogue.text(.rpSignInExpired)
            case .failure(.layoutChanged): message = catalogue.text(.rpSignInLayoutChanged)
            case .failure(.transport): message = catalogue.text(.rpSignInNoAnswer)
            case .failure(let error): message = catalogue.text(.rpSignInFailed, value: "\(error)")
            }
        }
    }

    public func cancelSignIn() { signingIn?.cancel() }

    /// Adds the person by account id alone: no sign-in to PlayStation Network.
    public func addPlayer(accountID: String) {
        guard core.addPlayer(accountID: accountID, name: "Player") != nil else {
            message = catalogue.text(.rpNotAccountID)
            return
        }
        message = nil
        refreshPlayer()
    }

    public func signOut() {
        guard let player, session == nil else { return }
        core.remove(player)
        accountConsoles = nil
        refreshPlayer()
    }

    // MARK: Pairing

    public func pair(_ console: RemotePlayConsole, code: String) async -> Bool {
        guard let player else { return false }
        busy.begin()
        message = nil
        let result = await core.pair(player, consoleID: console.id, code: code)
        busy.end()
        log("pair with code: \(result.rawValue)")
        message = Self.words(for: result, console: console.name, catalogue)
        if result == .paired {
            finder.setPaired(true, consoleID: console.id)
            chosenConsoleID = console.id
        }
        return result == .paired
    }

    /// Asks PlayStation Network for the PS5s on the signed-in account.
    public func loadAccountConsoles() async {
        guard let player, isSignedIn else { return }
        busy.begin()
        accountConsoles = await core.accountConsoles(of: player)
        busy.end()
        if accountConsoles == nil { message = catalogue.text(.rpNoConsoleList) }
    }

    /// Pairs through PlayStation Network: no code, and from anywhere.
    public func pair(_ console: RemotePlayAccountConsole) async -> Bool {
        guard let player else { return false }
        busy.begin()
        message = nil
        let result = await core.pairOverInternet(player, console: console)
        busy.end()
        message = Self.words(for: result, console: console.name, catalogue)
        refreshAway()
        if result == .paired { finder.start(probing: probes) }
        return result == .paired
    }

    public func forget(_ console: RemotePlayConsole) {
        guard session == nil else { return }
        core.forget(consoleID: console.id)
        finder.setPaired(false, consoleID: console.id)
        refreshAway()
    }

    private static func words(for result: RemotePlayPairResult, console: String, _ catalogue: Catalogue) -> String? {
        switch result {
        case .paired: nil
        case .invalidCode: catalogue.text(.rpPairInvalidCode)
        case .refused: catalogue.text(.rpPairRefused)
        case .remotePlayDisabled: catalogue.text(.rpTurnOnRemotePlay)
        case .unreachable, .timedOut: catalogue.text(.rpPairNoAnswer, value: console)
        case .busy: catalogue.text(.rpPairBusy)
        default: catalogue.text(.rpPairFailed, value: result.rawValue)
        }
    }

    // MARK: Playing

    /// Starts playing `console`, handing each frame to `video` on the
    /// session's thread. At home when the console answers on this network;
    /// otherwise through PlayStation Network, which needs the sign-in.
    public func play(_ console: RemotePlayConsole, video: @escaping RemotePlayVideoSink) {
        guard let player, session == nil, !isBusy else { return }
        lastPlay = (console, video)
        startsAgainSoon = false
        starting.begin()
        busy.begin()
        ending = nil
        message = nil
        playingConsole = console
        state = .connecting
        step = console.presence == .resting ? .wakingConsole : .findingConsole
        Task {
            // The search for consoles may have only just begun, as when
            // Let's play starts the game at once: a PS5 on this network is
            // given three seconds to answer before it's taken to be away.
            // Played at once it went through PlayStation Network, which
            // took half a minute to show a picture (found in play, 26 Nov 2026).
            for _ in 0..<15 where !isNearby(console) { await sleep(.milliseconds(200)) }
            // Stopped while waiting, as when the viewer closed.
            if starting.shouldGiveUp {
                gaveUpStarting(console)
                return
            }
            let route = PlayRoute.choose(answersHere: isNearby(console), signedIn: isSignedIn)
            let overInternet = route != .atHome
            log(overInternet ? "\(console.name) didn't answer on this network: going through PlayStation Network" : "\(console.name) answered on this network")
            if route == .needsSignIn {
                ending = catalogue.text(.rpEndNotAnswering, value: console.name)
                state = nil
                step = nil
                playingConsole = nil
                // Nothing started, so the picture sink given for it is let go.
                lastPlay = nil
                _ = starting.finish()
                busy.end()
                return
            }
            let request = settings.request(overInternet: overInternet)
            do {
                let started = try await core.start(player, consoleID: console.id, request: request, video: video)
                // Stopped while the console was waking or connecting: there
                // was no session to tell then, so this one ends before it is used.
                if starting.finish() {
                    log("stopped while starting: closing the session that started")
                    await started.close()
                    gaveUpStarting(console, finished: true)
                    return
                }
                session = started
                started.setVolume(Float(settings.volume))
                started.setSoundReserve(milliseconds: settings.soundReserve)
                controller.start(sending: started)
                watch(started)
            } catch {
                let error = error as? RemotePlayStartError ?? .failed
                log("start: \(error.rawValue)")
                ending =
                    switch error {
                    case .notPaired: catalogue.text(.rpStartNotPaired, value: console.name)
                    case .unreachable: catalogue.text(.rpStartNoAnswer, value: console.name)
                    case .remotePlayDisabled: catalogue.text(.rpTurnOnRemotePlay)
                    case .busy: catalogue.text(.rpStartBusy)
                    default: catalogue.text(.rpStartFailed, value: error.rawValue)
                    }
                state = nil
                step = nil
                playingConsole = nil
                lastPlay = nil
                _ = starting.finish()
            }
            busy.end()
        }
    }

    /// A start that was stopped before it had a session to play.
    private func gaveUpStarting(_ console: RemotePlayConsole, finished: Bool = false) {
        if !finished { _ = starting.finish() }
        log("\(console.name): stopped before it started")
        state = nil
        step = nil
        playingConsole = nil
        lastPlay = nil
        busy.end()
        if users == 0 { finder.stop() }
    }

    /// What a run was played with, for its log: the app's build, the system
    /// and the settings.
    static func runWords(settings: RemotePlaySettings) -> String {
        let info = Bundle.main.infoDictionary
        let build = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let chosen = (try? encoder.encode(settings)).flatMap { String(data: $0, encoding: .utf8) } ?? "unreadable"
        return "playing: build \(build), \(ProcessInfo.processInfo.operatingSystemVersionString), settings \(chosen)"
    }

    private func watch(_ session: any RemotePlayCoreSession) {
        log(Self.runWords(settings: settings))
        // How this device reaches the network, and each change to it: a run
        // on Wi-Fi and one on a cable read alike in the log otherwise (25 Nov 2026).
        let stopWatchingNetwork = watchNetwork(log)
        watching = Task {
            let measuring = Task {
                var beat = 0
                while !Task.isCancelled {
                    await sleep(.seconds(1))
                    // The game ended during the wait: one more beat would put
                    // back a warning that was just cleared.
                    if Task.isCancelled { break }
                    statistics = session.statistics
                    beat += 1
                    // Every two seconds, a line for finding faults.
                    if beat % 2 == 0 {
                        self.readPSButton()
                        let frames = session.takeFrameCounts()
                        let sound = session.takeSoundCounts()
                        // The first readings are of the stream starting, not of trouble.
                        if state == .playing, beat > 6 {
                            var now = StreamNow()
                            now.isWaiting = connectionWaiting
                            now.lostPercent = (statistics?.packetLoss ?? 0) * 100
                            now.roundTripMilliseconds = statistics?.roundTripMilliseconds ?? 0
                            now.longestFrameWaitMilliseconds = frames.longestGapMs
                            now.soundDryRuns = sound.dryRuns
                            let time = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
                            liveWarnings = viewerWarnings(now: warningHold.take(now.warnings, at: time))
                        }
                        let shown = self.readPlayer?() ?? ""
                        let hands = self.controller.takeActivity()
                        let stack = session.sessionStack()
                        let notes = Handler<String> { [log] in log($0) }
                        core.takeFaultNotes(notes)
                        let link = statistics.map { String(format: "%.1f Mbps, %.1f%% lost, %.0f ms", $0.megabitsPerSecond, $0.packetLoss * 100, $0.roundTripMilliseconds) } ?? "no statistics"
                        log(
                            "2 s: \(frames.arrived) frames arrived (longest wait \(Int(frames.longestGapMs)) ms), \(frames.refused) refused; \(shown); \(sound.words); controller \(hands.events) events, \(hands.edges) presses and releases (\(hands.presses) presses), \(hands.paced) stick changes folded, slowest report to session \(String(format: "%.2f", hands.slowestSendMs)) ms, \(hands.attaches) attaches, \(hands.feedback) messages from the console, \(hands.motorsMade) motors made, \(hands.motorFaults) motor faults\(hands.motorFault.isEmpty ? "" : " (\(hands.motorFault))"), \(hands.sends) sends (\(statistics?.controllerPending ?? -1) waiting), \(hands.rumbles) rumbles, \(hands.triggers) trigger effects; feedback loop's longest gap \(Int(hands.worstGapMs)) ms; \(link); session stack \(stack.atPicture / 1024) KB at a picture, \(stack.atFeedback / 1024) KB at feedback, of \(stack.size / 1024) KB")
                    }
                }
            }
            var tryAgain = false
            for await event in session.events {
                switch event {
                case .state(let new):
                    state = new
                    if new == .playing { lettingGo.playing() }
                    log("state: \(new.rawValue)")
                case .connecting(let new):
                    step = new
                    log("connecting: \(new)")
                case .loginPasscodeNeeded(let wrongBefore):
                    needsPasscode = true
                    message = catalogue.text(wrongBefore ? .rpPasscodeWrong : .rpPasscodeAsk)
                case .keyboard(let text): keyboardText = text
                case .pictureBlocked(let blocked): pictureBlocked = blocked
                case .connectionWaiting(let waiting): connectionWaiting = waiting
                case .ended(let ended):
                    if lettingGo.shouldTryAgain(consoleInUse: ended.consoleInUse, now: now()) {
                        tryAgain = true
                        startsAgainSoon = true
                        ending = catalogue.text(.rpEndFinishingLast)
                    } else {
                        ending =
                            if ended.wasLeft { nil } else if ended.consoleInUse { catalogue.text(.rpEndInUse) } else {
                                catalogue.text(.rpEndConnection)
                            }
                    }
                    log("remote play ended: \(ended.words)")
                }
            }
            measuring.cancel()
            liveWarnings = []
            warningHold.clear()
            stopWatchingNetwork()
            self.controller.stop()
            // Nothing from the controller may still be on its way into the session as it closes.
            await self.controller.drain()
            log("closing the session")
            await session.close()
            log("session closed")
            self.session = nil
            state = nil
            step = nil
            statistics = nil
            needsPasscode = false
            keyboardText = nil
            pictureBlocked = false
            connectionWaiting = false
            playingConsole = nil
            microphoneOn = false
            message = nil
            refreshAway()
            if users == 0 { finder.stop() }
            if tryAgain, let lastPlay {
                log("the PS5 hadn't let go of the last game: trying again (\(lettingGo.tries))")
                await sleep(.seconds(2))
                // Not if the viewer closed or something else started meanwhile.
                startsAgainSoon = false
                if users > 0, self.session == nil, playingConsole == nil {
                    play(lastPlay.console, video: lastPlay.video)
                } else {
                    // The try is dropped, and the sink with it.
                    self.lastPlay = nil
                }
            } else {
                // The player's picture sink is not kept past the game it was for.
                lastPlay = nil
            }
        }
    }

    /// Tries the controller's rumble by itself, with no console in it, and
    /// writes what happened to the log. Works whether or not a game is playing.
    public func testRumble() {
        Task {
            let words = await controller.testRumble()
            log(words)
            rumbleTest = words
        }
    }
    /// What is going wrong right now while playing, such as the network
    /// dropping or lag, for the viewer's mark and menu. Empty when all is well.
    public private(set) var liveWarnings: [ViewerWarning] = []
    private var warningHold = WarningHold()

    /// Who gets the controller's PS button, read while playing.
    public private(set) var psButton = RemotePlayControllerFeed.HomeButton.unknown
    private var psButtonWords = ""
    private func readPSButton() {
        let found = controller.homeButton()
        psButton = found.who
        if found.words != psButtonWords {
            psButtonWords = found.words
            log(found.words)
        }
    }

    /// Opens the system's settings for the controller's PS button.
    public func openPSButtonSettings() {
        psButtonSettingsFault = controller.openHomeButtonSettings()
        if let psButtonSettingsFault { log("PS button settings: \(psButtonSettingsFault)") }
    }
    /// Why Settings didn't open the last time it was asked for, for the screen.
    public private(set) var psButtonSettingsFault: String?

    /// What the last rumble test found, for the screen.
    public var rumbleTest: String?

    public func sendPasscode(_ passcode: String) {
        if session?.sendLoginPasscode(passcode) == true {
            needsPasscode = false
            message = nil
        }
    }

    public func setMicrophone(_ on: Bool) {
        guard let session else { return }
        microphoneOn = session.setMicrophone(on) && on
    }

    public func typeKeyboard(_ text: String) { session?.typeKeyboard(text) }
    public func finishKeyboard(accept: Bool) { session?.finishKeyboard(accept: accept) }
    public func goHome() { session?.goHome() }
    func requestKeyframe() { session?.requestKeyframe() }

    /// Stops playing. With `restingConsole`, or when the settings say so, the PS5 goes into rest mode.
    ///
    /// While a game is still starting there is no session to tell, so the
    /// stop is kept and the start gives up at its next step.
    public func stop(restingConsole: Bool? = nil) {
        if session == nil, starting.stop() { return }
        if session != nil { lettingGo.left(at: now()) }
        session?.leave(restingConsole: restingConsole ?? settings.restsOnStop)
    }

    /// Whether a game refused as "in use" straight after our own stop is tried again. See `LettingGo`.
    private var lettingGo = LettingGo()
    /// True from such a refusal until the next try starts: Play would only be refused again.
    private(set) var startsAgainSoon = false
    /// True while Play can't be pressed: one is starting, or about to by itself.
    public var playIsOnItsWay: Bool { isBusy || startsAgainSoon }
    private var lastPlay: (console: RemotePlayConsole, video: RemotePlayVideoSink)?

    // MARK: Handing over between the Mac and the Vision Pro

    /// Whether a hand-over could be taken now.
    public var canAdopt: Bool { session == nil && signingIn == nil && !isBusy && playingConsole == nil }

    /// Takes the sign-in, consoles and pairings another device handed over,
    /// joined with what is here. False while playing, starting, pairing or
    /// signing in (the core is closed and opened again for it, which none of
    /// those would survive), or when the core couldn't reopen.
    public func adopt(_ incoming: String) -> Bool {
        guard canAdopt else { return false }
        let merged = core.merging(saved: saved.load(), with: incoming)
        let wasOpen = isOpen
        finder.stop()
        if wasOpen { core.close() }
        isOpen = false
        saved.save(merged)
        guard wasOpen else { return true }
        guard core.open(saved: saved) else { return false }
        isOpen = true
        refreshPlayer()
        if users > 0 { finder.start(probing: probes) }
        return true
    }
}
