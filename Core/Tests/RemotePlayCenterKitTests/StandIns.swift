// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import Synchronization
import Testing
import VisionHDMICore
@testable import RemotePlayCenterKit
@testable import RemotePlayKit

// What stands in for the PS5 core, a session, the controller and the rest of
// what is around the centre, so a test drives the centre itself with no
// console and touches nothing of the person's: no Keychain, no defaults, no
// log file, no controller, no network.

/// What happened, in order, across the core, the session and the controller.
final class Journal: Sendable {
    private let lines = Mutex<[String]>([])

    func note(_ line: String) { lines.withLock { $0.append(line) } }
    var all: [String] { lines.withLock { $0 } }
    func count(_ line: String) -> Int { all.filter { $0 == line }.count }
    func has(_ line: String) -> Bool { all.contains(line) }
    /// Where a line first comes, or nil.
    func index(_ line: String) -> Int? { all.firstIndex(of: line) }
}

/// Something a test holds until it chooses the answer. Answers given early
/// are kept for the calls that come.
@MainActor
final class Gate<Value: Sendable> {
    private var waiting: [CheckedContinuation<Value, Never>] = []
    private var ready: [Value] = []

    var isWaitedOn: Bool { !waiting.isEmpty }

    func wait() async -> Value {
        if !ready.isEmpty { return ready.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }

    func open(_ value: Value) {
        if waiting.isEmpty { ready.append(value) } else { waiting.removeFirst().resume(returning: value) }
    }
}

/// The centre's waits. One of a held length waits until the test lets it go
/// (or its task is cancelled, when it ends at once as a real wait does); any
/// other only gives way for a turn. The one-second beat is held from the
/// start, or the measuring would never rest.
final class Sleeper: Sendable {
    private struct State {
        var asked: [Duration] = []
        var held: Set<Duration> = [.seconds(1)]
        var waiting: [(length: Duration, id: Int, continuation: CheckedContinuation<Void, Never>)] = []
        var nextID = 0
    }
    private let state = Mutex(State())

    func hold(_ length: Duration) { state.withLock { _ = $0.held.insert(length) } }
    /// Stops holding waits of that length, and lets go those waiting now.
    func letPass(_ length: Duration) {
        state.withLock { _ = $0.held.remove(length) }
        release(length)
    }
    /// How many waits of that length were asked for.
    func count(_ length: Duration) -> Int { state.withLock { $0.asked.filter { $0 == length }.count } }
    /// How many waits of that length are waiting now.
    func waiting(_ length: Duration) -> Int { state.withLock { $0.waiting.filter { $0.length == length }.count } }

    func sleep(_ length: Duration) async {
        let id: Int? = state.withLock { state in
            state.asked.append(length)
            guard state.held.contains(length) else { return nil }
            state.nextID += 1
            return state.nextID
        }
        guard let id else {
            await Task.yield()
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let cancelledAlready = state.withLock { state -> Bool in
                    if Task.isCancelled { return true }
                    state.waiting.append((length, id, continuation))
                    return false
                }
                if cancelledAlready { continuation.resume() }
            }
        } onCancel: {
            let found = state.withLock { state in
                let found = state.waiting.first { $0.id == id }?.continuation
                state.waiting.removeAll { $0.id == id }
                return found
            }
            found?.resume()
        }
    }

    /// Lets go every wait of that length that is waiting now.
    func release(_ length: Duration) {
        let going = state.withLock { state in
            let going = state.waiting.filter { $0.length == length }.map(\.continuation)
            state.waiting.removeAll { $0.length == length }
            return going
        }
        going.forEach { $0.resume() }
    }
}

/// A session with no console behind it. It notes each call and says what the
/// test tells it to.
final class FakeSession: RemotePlayCoreSession, @unchecked Sendable {
    struct Answers: Sendable {
        var statistics: RemotePlayStatistics?
        var takesPasscode = true
        var opensMicrophone = true
        var longestFrameWaitMs = 0.0
        var dryRuns = 0
        /// `leave` is answered with the end a real session gives.
        var endsWhenLeft = true
    }

    let name: String
    let journal: Journal
    let events: AsyncStream<RemotePlayEvent>
    private let continuation: AsyncStream<RemotePlayEvent>.Continuation
    let answers = Mutex(Answers())
    private let own = Mutex<[String]>([])

    init(_ name: String = "session", journal: Journal) {
        self.name = name
        self.journal = journal
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    /// A session the console turns away at once as in use by someone else.
    static func refusedInUse(_ name: String, journal: Journal) -> FakeSession {
        let session = FakeSession(name, journal: journal)
        session.end(consoleQuit: 3)
        return session
    }

    /// Every call made on this session, in order.
    var calls: [String] { own.withLock { $0 } }

    private func note(_ call: String) {
        own.withLock { $0.append(call) }
        journal.note("\(name).\(call)")
    }

    func emit(_ event: RemotePlayEvent) { continuation.yield(event) }

    /// The session ends, as the core tells it: the last event, then no more.
    func end(wasLeft: Bool = false, cause: Int? = nil, consoleQuit: Int? = nil) {
        continuation.yield(.ended(RemotePlayEnding(wasLeft: wasLeft, cause: cause, consoleQuit: consoleQuit, words: "the test's ending")))
        continuation.finish()
    }

    var statistics: RemotePlayStatistics? { answers.withLock { $0.statistics } }
    func takeFrameCounts() -> (arrived: Int, refused: Int, longestGapMs: Double) { (120, 0, answers.withLock { $0.longestFrameWaitMs }) }
    func takeSoundCounts() -> RemotePlaySoundCounts {
        var counts = RemotePlaySoundCounts()
        counts.dryRuns = answers.withLock { $0.dryRuns }
        return counts
    }
    func sessionStack() -> (size: Int, atPicture: Int, atFeedback: Int, map: String) { (0, 0, 0, "") }
    func send(_ state: RemotePlayControllerState) { note("send") }
    func onFeedback(_ handler: (@Sendable (RemotePlayFeedback) -> Void)?) { note("onFeedback") }
    func requestKeyframe() { note("requestKeyframe") }
    func sendLoginPasscode(_ passcode: String) -> Bool {
        note("sendLoginPasscode(\(passcode))")
        return answers.withLock { $0.takesPasscode }
    }
    func goHome() { note("goHome") }
    func setAudio3D(_ on: Bool) { note("setAudio3D(\(on))") }
    func setSoundReserve(milliseconds: Int) { note("setSoundReserve(\(milliseconds))") }
    func setVolume(_ volume: Float) { note("setVolume(\(volume))") }
    func setMicrophone(_ on: Bool) -> Bool {
        note("setMicrophone(\(on))")
        return answers.withLock { $0.opensMicrophone }
    }
    func typeKeyboard(_ text: String) { note("typeKeyboard(\(text))") }
    func finishKeyboard(accept: Bool) { note("finishKeyboard(\(accept))") }
    func leave(restingConsole: Bool) {
        note("leave(resting: \(restingConsole))")
        if answers.withLock({ $0.endsWhenLeft }) { end(wasLeft: true) }
    }
    func close() async { note("close") }
}

/// The PS5 core with no core in it.
@MainActor
final class FakeCore: RemotePlayCore {
    let journal: Journal
    init(journal: Journal) { self.journal = journal }

    // Opening.
    var opens = true
    private(set) var isOpen = false
    /// The saved text the core was given at each opening.
    private(set) var textAtOpen: [String?] = []
    let coreVersion = "test core"
    let recentHTTPCalls = "the test's web calls"

    func open(saved: RemotePlaySavedState) -> Bool {
        journal.note("core.open")
        guard opens else { return false }
        textAtOpen.append(saved.load())
        isOpen = true
        return true
    }

    func close() {
        journal.note("core.close")
        isOpen = false
    }

    // Searching.
    private(set) var searches: [Bool] = []
    private var watchers: [AsyncThrowingStream<RemotePlayNetworkView, Error>.Continuation] = []
    private var answering: [RemotePlayConsole] = []

    func search(probing: Bool) -> AsyncThrowingStream<RemotePlayNetworkView, Error> {
        journal.note("core.search")
        searches.append(probing)
        let (stream, continuation) = AsyncThrowingStream<RemotePlayNetworkView, Error>.makeStream()
        watchers.append(continuation)
        continuation.yield(RemotePlayNetworkView(consoles: answering))
        return stream
    }

    /// The consoles answering on this network, told to every search.
    func show(_ consoles: [RemotePlayConsole]) {
        answering = consoles
        watchers.forEach { $0.yield(RemotePlayNetworkView(consoles: consoles)) }
    }

    // Who plays.
    var player: RemotePlayPlayer?
    var playerNames: [RemotePlayPlayer: String] = [:]
    var signedIn: Set<RemotePlayPlayer> = []
    /// The player `addPlayer` gives, or nil for an id that can't be used.
    var playerToAdd: RemotePlayPlayer?
    let signInGate = Gate<Result<RemotePlayPlayer, RemotePlaySignInError>>()
    private(set) var signInDevices: [String] = []
    /// Tells the centre a step of the sign-in under way, as the core does from its own thread.
    private(set) var tellSignInStep: (@Sendable (RemotePlaySignInStep) -> Void)?

    func name(of player: RemotePlayPlayer) -> String? { playerNames[player] }
    func isSignedIn(_ player: RemotePlayPlayer) -> Bool { signedIn.contains(player) }

    func signIn(deviceName: String, onStep: @escaping @Sendable (RemotePlaySignInStep) -> Void) async
        -> Result<RemotePlayPlayer, RemotePlaySignInError>
    {
        journal.note("core.signIn")
        signInDevices.append(deviceName)
        tellSignInStep = onStep
        let gate = signInGate
        // Cancelled, the core stops and says so.
        let result = await withTaskCancellationHandler {
            await gate.wait()
        } onCancel: {
            Task { @MainActor in if gate.isWaitedOn { gate.open(.failure(.cancelled)) } }
        }
        if case .success(let player) = result {
            self.player = player
            signedIn.insert(player)
        }
        return result
    }

    func addPlayer(accountID: String, name: String) -> RemotePlayPlayer? {
        journal.note("core.addPlayer(\(accountID), \(name))")
        if let playerToAdd { player = playerToAdd }
        return playerToAdd
    }

    func remove(_ player: RemotePlayPlayer) {
        journal.note("core.remove")
        if self.player == player { self.player = nil }
        signedIn.remove(player)
    }

    // Consoles and pairing.
    var knownConsoles: [RemotePlayConsole] = []
    let pairGate = Gate<RemotePlayPairResult>()
    let accountConsolesGate = Gate<[RemotePlayAccountConsole]?>()
    let internetPairGate = Gate<RemotePlayPairResult>()

    func pair(_ player: RemotePlayPlayer, consoleID: String, code: String) async -> RemotePlayPairResult {
        journal.note("core.pair(\(consoleID), \(code))")
        return await pairGate.wait()
    }

    func accountConsoles(of player: RemotePlayPlayer) async -> [RemotePlayAccountConsole]? {
        journal.note("core.accountConsoles")
        return await accountConsolesGate.wait()
    }

    func pairOverInternet(_ player: RemotePlayPlayer, console: RemotePlayAccountConsole) async -> RemotePlayPairResult {
        journal.note("core.pairOverInternet(\(console.id))")
        return await internetPairGate.wait()
    }

    func forget(consoleID: String) {
        journal.note("core.forget(\(consoleID))")
        knownConsoles.removeAll { $0.id == consoleID }
    }

    // The saved text. The joining is plain Swift with no core in it, so the real one is used.
    func merging(saved mine: String?, with incoming: String) -> String {
        journal.note("core.merging")
        return RemotePlay.merging(saved: mine, with: incoming)
    }

    // Playing.
    let startGate = Gate<Result<FakeSession, RemotePlayStartError>>()
    private(set) var starts: [(consoleID: String, request: RemotePlayRequest)] = []

    func start(_ player: RemotePlayPlayer, consoleID: String, request: RemotePlayRequest, video: @escaping RemotePlayVideoSink)
        async throws(RemotePlayStartError) -> any RemotePlayCoreSession
    {
        journal.note("core.start")
        starts.append((consoleID, request))
        // The picture sink is not kept here: a real session lets go of it when it closes.
        switch await startGate.wait() {
        case .success(let session): return session
        case .failure(let error): throw error
        }
    }

    func takeFaultNotes(_ notes: Handler<String>) {}
}

/// The controller with no controller in it.
@MainActor
final class FakeController: RemotePlayControllerCalls {
    let journal: Journal
    init(journal: Journal) { self.journal = journal }

    var feedbackOn = true
    var sendsMotion = false
    var settingsFault: String?

    func start(sending session: any RemotePlayControllerSink) { journal.note("controller.start") }
    func stop() { journal.note("controller.stop") }
    func drain() async {
        // The real one waits on the controller's own queue.
        await Task.yield()
        journal.note("controller.drain")
    }
    func takeActivity() -> RemotePlayControllerFeed.Activity { RemotePlayControllerFeed.Activity() }
    func homeButton() -> (who: RemotePlayControllerFeed.HomeButton, words: String) { (.deferred, "PS button setting: the test's") }
    func openHomeButtonSettings() -> String? {
        journal.note("controller.openHomeButtonSettings")
        return settingsFault
    }
    func testRumble() async -> String { "the test's rumble" }
}

/// What the centre keeps between runs, in memory.
final class FakeDefaults: RemotePlayDefaults {
    var values: [String: Any] = [:]

    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// A centre with stand-ins all round it.
@MainActor
final class Rig {
    nonisolated static let ps5 = RemotePlayConsole(id: "0011223344aa", name: "Living room PS5", address: "192.0.2.10", isPaired: true, presence: .on)
    nonisolated static let other = RemotePlayConsole(id: "0011223344bb", name: "Bedroom PS5", address: "192.0.2.11", isPaired: false, presence: .on)
    nonisolated static let someone = RemotePlayPlayer(account: 42)

    let journal = Journal()
    let core: FakeCore
    let controller: FakeController
    let sleeper = Sleeper()
    let defaults = FakeDefaults()
    /// The core's saved text, as the Keychain would hold it.
    let savedText = SavedText()
    let logged = Journal()
    private let clock = MovedClock()
    /// How far the centre's clock has been moved on. It moves only when a test moves it.
    var clockMovedOn: Duration {
        get { clock.movedOn }
        set { clock.movedOn = newValue }
    }
    private(set) var center: RemotePlayCenter!

    /// - Parameters:
    ///   - player: Who plays already, if anyone.
    ///   - signedIn: Whether they are signed in to PlayStation Network, not only known by id.
    init(player: RemotePlayPlayer? = Rig.someone, signedIn: Bool = false, defaults fill: [String: Any] = [:]) {
        core = FakeCore(journal: journal)
        controller = FakeController(journal: journal)
        core.player = player
        if let player {
            core.playerNames[player] = "someone"
            if signedIn { core.signedIn.insert(player) }
        }
        defaults.values = fill
        center = makeCenter()
    }

    /// A centre over the same stand-ins: what a new run of the app would have.
    func makeCenter() -> RemotePlayCenter {
        let clock = clock
        let journal = journal
        let savedText = savedText
        let logged = logged
        let sleeper = sleeper
        return RemotePlayCenter(
            core: core, controller: controller,
            surroundings: RemotePlaySurroundings(
                saved: RemotePlaySavedState(
                    load: { savedText.withLock { $0 } },
                    save: { text in
                        journal.note("saved.save")
                        savedText.withLock { $0 = text }
                    }),
                defaults: defaults,
                log: RemotePlayLog { logged.note($0) },
                sleep: { await sleeper.sleep($0) },
                now: { clock.start + clock.movedOn },
                watchNetwork: { _ in
                    journal.note("network.watch")
                    return { journal.note("network.stop") }
                }))
    }

    /// A screen shows Remote Play, and the consoles given answer on this network.
    /// The core knows `known` as well, such as a paired console that is away.
    func open(answering consoles: [RemotePlayConsole] = [Rig.ps5], known: [RemotePlayConsole] = []) async throws {
        core.knownConsoles = consoles + known
        core.show(consoles)
        let searches = core.searches.count
        center.use()
        try await until("the search sees the consoles") { core.searches.count > searches && center.finder.view.consoles == consoles }
    }

    /// Plays `console` until the centre holds the session.
    @discardableResult
    func play(_ console: RemotePlayConsole = Rig.ps5, session: FakeSession? = nil, video: @escaping RemotePlayVideoSink = { _ in true }) async throws -> FakeSession {
        let session = session ?? FakeSession(journal: journal)
        core.startGate.open(.success(session))
        center.play(console, video: video)
        try await until("the game has its session") { center.session === session }
        return session
    }

    /// Starts playing with a picture sink that holds a token, and gives back
    /// what tells whether the centre still keeps that sink.
    func playWatchingTheSink(_ console: RemotePlayConsole = Rig.ps5) -> SinkWatch {
        let token = SinkToken()
        let watch = SinkWatch(token)
        center.play(console) { _ in withExtendedLifetime(token) { true } }
        return watch
    }

    /// True when the centre is doing nothing and holds nothing of a game.
    var isIdle: Bool {
        center.session == nil && center.state == nil && center.step == nil && center.playingConsole == nil && !center.isBusy
            && !center.startsAgainSoon && center.statistics == nil && !center.needsPasscode && center.keyboardText == nil
            && !center.pictureBlocked && !center.connectionWaiting && !center.microphoneOn
    }

    /// One beat of the centre's measuring: its second passes.
    func beat() async throws {
        let sleeper = sleeper
        try await until("the measuring waits for its second") { sleeper.waiting(.seconds(1)) > 0 }
        let before = sleeper.count(.seconds(1))
        sleeper.release(.seconds(1))
        try await until("the measuring has taken its beat") { sleeper.count(.seconds(1)) > before }
    }
}

/// The centre's clock: where it started, and how far a test has moved it on.
@MainActor
final class MovedClock {
    let start = ContinuousClock.now
    var movedOn = Duration.zero
}

/// The core's saved text, in memory.
final class SavedText: Sendable {
    private let text = Mutex<String?>(nil)
    func withLock<Result>(_ body: (inout String?) -> Result) -> Result {
        text.withLock { text in body(&text) }
    }
}

/// Held by a picture sink, so a test can tell when the sink has gone.
final class SinkToken: Sendable {}

@MainActor
final class SinkWatch {
    private weak var token: SinkToken?
    init(_ token: SinkToken) { self.token = token }
    var isLetGo: Bool { token == nil }
}

struct NeverHappened: Error {}

/// Waits, giving way to the centre's own tasks, until `done` says so.
@MainActor
func until(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ done: () -> Bool) async throws {
    for turn in 0..<12_000 {
        if done() { return }
        if turn < 2_000 { await Task.yield() } else { try await Task.sleep(for: .milliseconds(1)) }
    }
    Issue.record("Never happened: \(what)", sourceLocation: sourceLocation)
    throw NeverHappened()
}

/// Gives everything already under way the time to finish, before a test
/// says that something did not happen.
@MainActor
func settle() async {
    for _ in 0..<3 {
        for _ in 0..<200 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(5))
    }
}
