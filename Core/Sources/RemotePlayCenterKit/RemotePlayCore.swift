// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import Network
import os
import RemotePlayKit

// What the centre asks of everything outside itself, so it can be run in a
// test with no console, no controller and nothing of the person's touched.
// The apps' centre is given the real ones below, which only pass each call on.

/// One go at playing a console, as the centre holds it. `RemotePlaySession`
/// is the real one.
public protocol RemotePlayCoreSession: RemotePlayControllerSink {
    var events: AsyncStream<RemotePlayEvent> { get }
    var statistics: RemotePlayStatistics? { get }
    func takeFrameCounts() -> (arrived: Int, refused: Int, longestGapMs: Double)
    func takeSoundCounts() -> RemotePlaySoundCounts
    func sessionStack() -> (size: Int, atPicture: Int, atFeedback: Int, map: String)
    func requestKeyframe()
    func sendLoginPasscode(_ passcode: String) -> Bool
    func goHome()
    func setAudio3D(_ on: Bool)
    func setSoundReserve(milliseconds: Int)
    func setVolume(_ volume: Float)
    @discardableResult func setMicrophone(_ on: Bool) -> Bool
    func typeKeyboard(_ text: String)
    func finishKeyboard(accept: Bool)
    func leave(restingConsole: Bool)
    func close() async
}

extension RemotePlaySession: RemotePlayCoreSession {}

/// The calls the centre makes on the PS5 core. `RemotePlay` and
/// `RemotePlaySession.start` are behind the real one.
@MainActor
protocol RemotePlayCore {
    var coreVersion: String { get }
    var recentHTTPCalls: String { get }
    var isOpen: Bool { get }
    func open(saved: RemotePlaySavedState) -> Bool
    func close()
    /// What a search of the home network sees, until the stream is dropped.
    func search(probing: Bool) -> AsyncThrowingStream<RemotePlayNetworkView, Error>

    var player: RemotePlayPlayer? { get }
    func name(of player: RemotePlayPlayer) -> String?
    func isSignedIn(_ player: RemotePlayPlayer) -> Bool
    func signIn(deviceName: String, onStep: @escaping @Sendable (RemotePlaySignInStep) -> Void) async
        -> Result<RemotePlayPlayer, RemotePlaySignInError>
    func addPlayer(accountID: String, name: String) -> RemotePlayPlayer?
    func remove(_ player: RemotePlayPlayer)

    var knownConsoles: [RemotePlayConsole] { get }
    func pair(_ player: RemotePlayPlayer, consoleID: String, code: String) async -> RemotePlayPairResult
    func accountConsoles(of player: RemotePlayPlayer) async -> [RemotePlayAccountConsole]?
    func pairOverInternet(_ player: RemotePlayPlayer, console: RemotePlayAccountConsole) async -> RemotePlayPairResult
    func forget(consoleID: String)

    func merging(saved mine: String?, with incoming: String) -> String
    func start(_ player: RemotePlayPlayer, consoleID: String, request: RemotePlayRequest, video: @escaping RemotePlayVideoSink)
        async throws(RemotePlayStartError) -> any RemotePlayCoreSession
    /// Sets where the core's fault-finding notes go at once, from any thread.
    func takeFaultNotes(_ notes: Handler<String>)
}

/// The core itself: each call goes straight to RemotePlayKit.
struct TheRemotePlayCore: RemotePlayCore {
    var coreVersion: String { RemotePlay.coreVersion }
    var recentHTTPCalls: String { RemotePlay.recentHTTPCalls }
    var isOpen: Bool { RemotePlay.isOpen }
    func open(saved: RemotePlaySavedState) -> Bool { RemotePlay.open(saved: saved) }
    func close() { RemotePlay.close() }
    func search(probing: Bool) -> AsyncThrowingStream<RemotePlayNetworkView, Error> {
        let subnets = probing ? RemotePlay.localSubnets() : []
        return RemotePlay.search(subnets: subnets, probeOwnSubnets: probing)
    }

    var player: RemotePlayPlayer? { RemotePlay.player }
    func name(of player: RemotePlayPlayer) -> String? { RemotePlay.name(of: player) }
    func isSignedIn(_ player: RemotePlayPlayer) -> Bool { RemotePlay.isSignedIn(player) }
    func signIn(deviceName: String, onStep: @escaping @Sendable (RemotePlaySignInStep) -> Void) async
        -> Result<RemotePlayPlayer, RemotePlaySignInError>
    {
        await RemotePlay.signIn(deviceName: deviceName, onStep: onStep)
    }
    func addPlayer(accountID: String, name: String) -> RemotePlayPlayer? { RemotePlay.addPlayer(accountID: accountID, name: name) }
    func remove(_ player: RemotePlayPlayer) { RemotePlay.remove(player) }

    var knownConsoles: [RemotePlayConsole] { RemotePlay.knownConsoles }
    func pair(_ player: RemotePlayPlayer, consoleID: String, code: String) async -> RemotePlayPairResult {
        await RemotePlay.pair(player, consoleID: consoleID, code: code)
    }
    func accountConsoles(of player: RemotePlayPlayer) async -> [RemotePlayAccountConsole]? {
        await RemotePlay.accountConsoles(of: player)
    }
    func pairOverInternet(_ player: RemotePlayPlayer, console: RemotePlayAccountConsole) async -> RemotePlayPairResult {
        await RemotePlay.pairOverInternet(player, console: console)
    }
    func forget(consoleID: String) { RemotePlay.forget(consoleID: consoleID) }

    func merging(saved mine: String?, with incoming: String) -> String { RemotePlay.merging(saved: mine, with: incoming) }
    func start(_ player: RemotePlayPlayer, consoleID: String, request: RemotePlayRequest, video: @escaping RemotePlayVideoSink)
        async throws(RemotePlayStartError) -> any RemotePlayCoreSession
    {
        try await RemotePlaySession.start(player, consoleID: consoleID, request: request, video: video)
    }
    func takeFaultNotes(_ notes: Handler<String>) { RemotePlaySession.faultNotes.withLock { $0 = notes } }
}

/// What the centre asks of the controller. `RemotePlayControllerFeed` is the real one.
@MainActor
protocol RemotePlayControllerCalls: AnyObject {
    var feedbackOn: Bool { get set }
    var sendsMotion: Bool { get set }
    func start(sending session: any RemotePlayControllerSink)
    func stop()
    func drain() async
    func takeActivity() -> RemotePlayControllerFeed.Activity
    func homeButton() -> (who: RemotePlayControllerFeed.HomeButton, words: String)
    func openHomeButtonSettings() -> String?
    /// Tries the rumble by itself, with no console in it, and says what happened.
    func testRumble() async -> String
}

extension RemotePlayControllerFeed: RemotePlayControllerCalls {
    func testRumble() async -> String { await Self.testRumble() }
}

/// The rest of what is around the centre: what it keeps between runs, its
/// log, its waits and its clock.
struct RemotePlaySurroundings {
    /// The core's saved text: the sign-in, the consoles and the pairing keys.
    var saved: RemotePlaySavedState
    var defaults: any RemotePlayDefaults
    var log: RemotePlayLog
    /// Waits that long, or less if the task is cancelled.
    var sleep: @MainActor (Duration) async -> Void
    var now: @MainActor () -> ContinuousClock.Instant
    /// Starts noting how this device reaches the network, and each change to
    /// it, in the log. Gives back what stops it.
    var watchNetwork: @MainActor (RemotePlayLog) -> @Sendable () -> Void

    /// The apps' own: the Keychain, the standard defaults, the log file, real time.
    @MainActor static var real: RemotePlaySurroundings {
        RemotePlaySurroundings(
            saved: RemotePlayKeychain.shared.savedState,
            defaults: UserDefaults.standard,
            log: .file,
            sleep: { try? await Task.sleep(for: $0) },
            now: { .now },
            watchNetwork: { log in
                let network = NWPathMonitor()
                // The system reports the path far more often than it changes: only a change is written.
                let lastWays = OSAllocatedUnfairLock(initialState: "")
                network.pathUpdateHandler = { path in
                    let ways = path.availableInterfaces.map { "\($0.name) \($0.type)" }.joined(separator: ", ")
                    let words = "network: \(ways.isEmpty ? "none" : ways), first is used\(path.isExpensive ? ", expensive" : "")\(path.isConstrained ? ", constrained" : "")"
                    let isNew = lastWays.withLock { last -> Bool in
                        defer { last = words }
                        return last != words
                    }
                    if isNew { log(words) }
                }
                network.start(queue: .global(qos: .utility))
                return { network.cancel() }
            })
    }
}
