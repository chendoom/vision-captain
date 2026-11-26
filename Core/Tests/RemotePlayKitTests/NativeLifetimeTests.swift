// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization
import Testing
@testable import RemotePlayKit

/// No call may reach the core's session while it is destroyed, or after.
/// Run under Thread Sanitizer as well: `swift test --sanitize=thread --filter NativeLifetimeTests`.
@Suite struct NativeLifetimeTests {
    /// Stands in for the core's session: plain memory that calls read and
    /// write, and that `destroy` poisons and frees. A call that came through
    /// after or during destruction would read the poison (and the sanitizer
    /// would report the freed memory).
    private final class StandIn: @unchecked Sendable {
        static let alive = 0x5E55_1011
        let memory: UnsafeMutablePointer<Int>
        let callsSeenAfterDestroy = Atomic<Int>(0)
        let destroyed = Atomic<Bool>(false)

        init() {
            memory = .allocate(capacity: 1)
            memory.initialize(to: Self.alive)
        }

        var address: UInt { UInt(bitPattern: memory) }

        /// What a call into the session does.
        func call(_ address: UInt) {
            if destroyed.load(ordering: .sequentiallyConsistent) {
                callsSeenAfterDestroy.add(1, ordering: .relaxed)
                return
            }
            let pointer = UnsafeMutablePointer<Int>(bitPattern: address)!
            if pointer.pointee != Self.alive { callsSeenAfterDestroy.add(1, ordering: .relaxed) }
        }

        func destroy(_ address: UInt) {
            destroyed.store(true, ordering: .sequentiallyConsistent)
            let pointer = UnsafeMutablePointer<Int>(bitPattern: address)!
            pointer.pointee = 0
            pointer.deallocate()
        }
    }

    @Test func callsFromManyThreadsNeverMeetADestroyedSession() async {
        for _ in 0..<50 {
            let standIn = StandIn()
            let lifetime = NativeLifetime()
            lifetime.hold(standIn.address)
            let made = Atomic<Int>(0)
            let refused = Atomic<Int>(0)

            await withTaskGroup(of: Void.self) { group in
                // As the controller's queue, the audio thread and the decoder do.
                for _ in 0..<8 {
                    group.addTask {
                        for _ in 0..<2_000 {
                            if lifetime.use({ standIn.call($0) }) == nil {
                                refused.add(1, ordering: .relaxed)
                            } else {
                                made.add(1, ordering: .relaxed)
                            }
                        }
                    }
                }
                group.addTask {
                    // Somewhere in the middle of them.
                    while made.load(ordering: .relaxed) < 200 { await Task.yield() }
                    lifetime.close { standIn.destroy($0) }
                }
            }
            let wasDestroyed = standIn.destroyed.load(ordering: .sequentiallyConsistent)
            let seenAfter = standIn.callsSeenAfterDestroy.load(ordering: .relaxed)
            let madeCount = made.load(ordering: .relaxed)
            let refusedCount = refused.load(ordering: .relaxed)
            #expect(wasDestroyed)
            #expect(seenAfter == 0)
            #expect(madeCount >= 200)
            #expect(madeCount + refusedCount == 16_000)
        }
    }

    @Test func closeWaitsForACallAlreadyInside() async {
        let lifetime = NativeLifetime()
        lifetime.hold(1)
        let inside = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let order = Mutex<[String]>([])

        let call = Thread {
            lifetime.use { _ in
                inside.signal()
                release.wait()
                order.withLock { $0.append("call returned") }
            }
        }
        call.start()
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                inside.wait()
                continuation.resume()
            }
        }
        let closing = Task.detached {
            lifetime.close { _ in order.withLock { $0.append("destroyed") } }
        }
        // Close is waiting: new calls are refused already, and nothing is destroyed yet.
        try? await Task.sleep(for: .milliseconds(100))
        let refusedWhileClosing = lifetime.use { _ in true } == nil
        #expect(refusedWhileClosing)
        let before = order.withLock { $0 }
        #expect(before == [])
        release.signal()
        let closed = await closing.value
        #expect(closed)
        let after = order.withLock { $0 }
        #expect(after == ["call returned", "destroyed"])
    }

    @Test func onlyTheFirstCloseDestroys() {
        let lifetime = NativeLifetime()
        var destroyed = 0
        let closedWithNothing = lifetime.close { _ in destroyed += 1 }
        #expect(!closedWithNothing)
        let usedWithNothing = lifetime.use { _ in true }
        #expect(usedWithNothing == nil)
        lifetime.hold(7)
        let held = lifetime.use { $0 }
        #expect(held == 7)
        let first = lifetime.close { _ in destroyed += 1 }
        let second = lifetime.close { _ in destroyed += 1 }
        #expect(first)
        #expect(!second)
        #expect(destroyed == 1)
        let usedAfter = lifetime.use { _ in true }
        #expect(usedAfter == nil)
    }
}

@Suite struct PlayStartTests {
    @Test func aStopWhileStartingIsKeptAndClosesTheSessionThatStarts() {
        var start = PlayStart()
        let keptWithNothingStarting = start.stop()
        #expect(!keptWithNothingStarting, "Nothing is starting, so the caller tells the session itself")
        start.begin()
        #expect(!start.shouldGiveUp)
        // The viewer closes while the console is being woken.
        let kept = start.stop()
        #expect(kept)
        #expect(start.shouldGiveUp)
        let mustClose = start.finish()
        #expect(mustClose, "The session that started must be closed at once")
        #expect(!start.isStarting)
        #expect(!start.shouldGiveUp)
    }

    @Test func aStartNobodyStoppedGoesOn() {
        var start = PlayStart()
        start.begin()
        let mustClose = start.finish()
        #expect(!mustClose)
        let kept = start.stop()
        #expect(!kept)
    }

    @Test func aStopFromTheLastGameDoesNotStopTheNext() {
        var start = PlayStart()
        start.begin()
        _ = start.stop()
        _ = start.finish()
        start.begin()
        #expect(!start.shouldGiveUp)
        let mustClose = start.finish()
        #expect(!mustClose)
    }

    @Test func oneThingEndingDoesNotSayTheOthersHave() {
        var busy = BusyCount()
        #expect(!busy.isBusy)
        busy.begin()
        busy.begin()
        busy.end()
        #expect(busy.isBusy, "Pairing ended while a game is still starting")
        busy.end()
        #expect(!busy.isBusy)
        busy.end()
        #expect(!busy.isBusy)
        busy.begin()
        #expect(busy.isBusy)
    }
}

@Suite struct LettingGoTests {
    private let start = ContinuousClock.now

    @Test func aRefusalSoonAfterOurOwnStopIsTriedAgain() {
        var lettingGo = LettingGo()
        lettingGo.left(at: start)
        var answer = lettingGo.shouldTryAgain(consoleInUse: true, now: start + .seconds(2))
        #expect(answer)
        #expect(lettingGo.tries == 1)
        // Any other ending is not ours to retry.
        answer = lettingGo.shouldTryAgain(consoleInUse: false, now: start + .seconds(3))
        #expect(!answer)
        #expect(lettingGo.tries == 1)
    }

    @Test func aRefusalWithNoStopOfOursIsSomeoneElsePlaying() {
        var lettingGo = LettingGo()
        let answer = lettingGo.shouldTryAgain(consoleInUse: true, now: start)
        #expect(!answer)
    }

    @Test func itStopsTryingAfterHalfAMinuteOrTenTries() {
        var late = LettingGo()
        late.left(at: start)
        let within = late.shouldTryAgain(consoleInUse: true, now: start + .seconds(29))
        let after = late.shouldTryAgain(consoleInUse: true, now: start + .seconds(30))
        #expect(within)
        #expect(!after)

        var many = LettingGo()
        many.left(at: start)
        var answers: [Bool] = []
        for _ in 0..<12 { answers.append(many.shouldTryAgain(consoleInUse: true, now: start + .seconds(1))) }
        #expect(answers == [Bool](repeating: true, count: 10) + [false, false])
        // Once a game plays, the count starts again.
        many.playing()
        let again = many.shouldTryAgain(consoleInUse: true, now: start + .seconds(2))
        #expect(again)
    }

    @Test func theRouteIsHomeWhenTheConsoleAnswersAndTheInternetOnlyWhenSignedIn() {
        #expect(PlayRoute.choose(answersHere: true, signedIn: false) == .atHome)
        #expect(PlayRoute.choose(answersHere: true, signedIn: true) == .atHome)
        #expect(PlayRoute.choose(answersHere: false, signedIn: true) == .overInternet)
        #expect(PlayRoute.choose(answersHere: false, signedIn: false) == .needsSignIn)
    }
}
