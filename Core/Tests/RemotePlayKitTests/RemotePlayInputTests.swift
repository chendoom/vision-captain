// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import GameController
import Testing
import os
@testable import RemotePlayKit

/// Every press and release reaches the console's queue, in order, however
/// short the press and whatever else the controller is doing (26 Nov 2026).
@Suite struct RemotePlayInputRecorderTests {
    typealias Buttons = RemotePlayControllerState.Buttons

    /// A steady stream of numbers, the same every run.
    private struct Dice {
        var seed: UInt64 = 0x2545_F491_4F6C_DD1D
        mutating func roll() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
    }

    /// The feed as it was before: the buttons were looked at on a beat, and a
    /// tap was sent only if a beat fell while it was down. `stall` is a
    /// stretch with no beats, as when the main thread was held up.
    private func seenOnABeat(downAt: Double, upAt: Double, beat: Double, firstBeat: Double, stall: ClosedRange<Double>? = nil) -> Bool {
        var time = firstBeat + ((downAt - firstBeat) / beat).rounded(.up) * beat
        while time < upAt {
            if stall?.contains(time) != true { return true }
            time += beat
        }
        return false
    }

    @Test(arguments: [0.001, 0.005, 0.010, 0.020])
    func aTapOfAnyLengthIsAPressAndARelease(seconds: Double) {
        var recorder = RemotePlayInputRecorder()
        let down = recorder.button(.cross, pressed: true, now: 1)
        let up = recorder.button(.cross, pressed: false, now: 1 + seconds)
        #expect(down?.buttons == .cross)
        #expect(up?.buttons == [])
        #expect(recorder.takeCounts().sends == 2)
    }

    /// The measurement behind the change: taps lost by looking on a beat,
    /// against taps lost by taking each press as it is reported.
    @Test func tenThousandTapsLoseNoneWhereLookingOnABeatLostShortOnes() {
        var dice = Dice()
        for (pulse, expectLossBefore) in [(0.001, true), (0.005, true), (0.010, false), (0.020, false)] {
            var recorder = RemotePlayInputRecorder()
            var lostBefore = 0
            var lostAfter = 0
            var time = 10.0
            for _ in 0..<10_000 {
                time += 0.03 + dice.roll() * 0.05
                if !seenOnABeat(downAt: time, upAt: time + pulse, beat: 0.008, firstBeat: dice.roll() * 0.008) { lostBefore += 1 }
                let down = recorder.button(.circle, pressed: true, now: time)
                let up = recorder.button(.circle, pressed: false, now: time + pulse)
                if down?.buttons != .circle || up?.buttons != [] { lostAfter += 1 }
            }
            print("measured: \(Int(pulse * 1_000)) ms taps, 10000 of them: \(lostBefore) lost looking every 8 ms, \(lostAfter) lost taking each press")
            #expect(lostAfter == 0)
            #expect((lostBefore > 0) == expectLossBefore)
            #expect(recorder.takeCounts().edges == 20_000)
        }
    }

    /// With the main thread held up for 50 ms, as a rumble engine being made
    /// did, an ordinary tap went unseen before.
    @Test func tapsDuringAMainThreadStallWereLostBeforeAndAreNot() {
        var dice = Dice()
        var lostBefore = 0
        var recorder = RemotePlayInputRecorder()
        var lostAfter = 0
        for tap in 0..<10_000 {
            let downAt = Double(tap) + dice.roll() * 0.02
            let upAt = downAt + 0.03
            if !seenOnABeat(downAt: downAt, upAt: upAt, beat: 0.008, firstBeat: 0, stall: Double(tap)...(Double(tap) + 0.05)) { lostBefore += 1 }
            let down = recorder.button(.r1, pressed: true, now: downAt)
            let up = recorder.button(.r1, pressed: false, now: upAt)
            if down == nil || up == nil { lostAfter += 1 }
        }
        print("measured: 30 ms taps inside a 50 ms main-thread stall, 10000 of them: \(lostBefore) lost looking every 8 ms, \(lostAfter) lost taking each press")
        #expect(lostBefore > 5_000)
        #expect(lostAfter == 0)
    }

    @Test func twoButtonsAtOnceAreTwoStatesInOrder() {
        var recorder = RemotePlayInputRecorder()
        #expect(recorder.button(.l1, pressed: true, now: 1)?.buttons == .l1)
        #expect(recorder.button(.r1, pressed: true, now: 1)?.buttons == [.l1, .r1])
        #expect(recorder.button(.l1, pressed: false, now: 1)?.buttons == .r1)
        #expect(recorder.button(.r1, pressed: false, now: 1)?.buttons == [])
    }

    @Test func aButtonAlreadySoSendsNothing() {
        var recorder = RemotePlayInputRecorder()
        _ = recorder.button(.square, pressed: true, now: 1)
        #expect(recorder.button(.square, pressed: true, now: 1.1) == nil)
        #expect(recorder.takeCounts().sends == 1)
    }

    @Test func aReleaseIsNeverHeldBackByATriggerBeingSqueezed() {
        var recorder = RemotePlayInputRecorder()
        _ = recorder.button(.r1, pressed: true, now: 1)
        var analog = RemotePlayAnalog()
        var time = 1.0
        var released: RemotePlayControllerState?
        // The trigger moves every half millisecond, far faster than it is sent.
        for depth in stride(from: 5, through: 250, by: 5) {
            time += 0.0005
            analog.r2 = UInt8(depth)
            _ = recorder.analog(analog, now: time)
            if depth == 125 { released = recorder.button(.r1, pressed: false, now: time) }
        }
        #expect(released?.buttons == [])
        // The release carries the trigger as it stood, not an older depth.
        #expect(released?.r2 == 125)
    }

    @Test func sticksArePacedAndTheLastPositionStillArrives() {
        var recorder = RemotePlayInputRecorder()
        var analog = RemotePlayAnalog()
        var sent: [RemotePlayControllerState] = []
        var time = 1.0
        for step in 1...100 {
            time += 0.001
            analog.leftX = Int16(step * 100)
            if let state = recorder.analog(analog, now: time) { sent.append(state) }
            if let due = recorder.flushDue, due <= time, let state = recorder.flush(now: time) { sent.append(state) }
        }
        if let due = recorder.flushDue, let state = recorder.flush(now: due) { sent.append(state) }
        // A hundred changes in 100 ms go as about one every 4 ms.
        #expect(sent.count >= 20 && sent.count <= 30)
        #expect(sent.last?.leftX == 10_000)
        #expect(recorder.flushDue == nil)
        // Never out of order.
        #expect(sent.map(\.leftX) == sent.map(\.leftX).sorted())
    }

    @Test func aTriggerLeavingRestReachingItsEndAndComingBackGoesAtOnce() {
        var recorder = RemotePlayInputRecorder()
        var analog = RemotePlayAnalog()
        analog.l2 = 10
        #expect(recorder.analog(analog, now: 1)?.l2 == 10)
        analog.l2 = 200
        #expect(recorder.analog(analog, now: 1.0001) == nil)
        analog.l2 = 255
        #expect(recorder.analog(analog, now: 1.0002)?.l2 == 255)
        analog.l2 = 0
        #expect(recorder.analog(analog, now: 1.0003)?.l2 == 0)
    }

    @Test func aFingerComingDownAndLiftingGoesAtOnce() {
        var recorder = RemotePlayInputRecorder()
        var analog = RemotePlayAnalog()
        analog.leftX = 5
        _ = recorder.analog(analog, now: 1)
        analog.touches = [.init(id: 0, x: 100, y: 100)]
        #expect(recorder.analog(analog, now: 1.0001)?.touches.count == 1)
        analog.touches = [.init(id: 0, x: 101, y: 100)]
        #expect(recorder.analog(analog, now: 1.0002) == nil)
        analog.touches = []
        #expect(recorder.analog(analog, now: 1.0003)?.touches.isEmpty == true)
    }

    @Test func everythingIsLetGoWhenTheControllerGoesAway() {
        var recorder = RemotePlayInputRecorder()
        _ = recorder.button([.cross], pressed: true, now: 1)
        _ = recorder.virtualButton(.ps, pressed: true, now: 1)
        var analog = RemotePlayAnalog()
        analog.r2 = 255
        analog.rightY = -32_768
        _ = recorder.analog(analog, now: 1.01)
        #expect(recorder.releaseAll(now: 1.02) == RemotePlayControllerState())
        // Already at rest: nothing more to say.
        #expect(recorder.releaseAll(now: 1.03) == nil)
    }

    @Test func aButtonTheAppHoldsStaysDownThroughTheControllersOwn() {
        var recorder = RemotePlayInputRecorder()
        #expect(recorder.virtualButton(.create, pressed: true, now: 1)?.buttons == .create)
        #expect(recorder.button(.cross, pressed: true, now: 1.01)?.buttons == [.create, .cross])
        #expect(recorder.button(.cross, pressed: false, now: 1.02)?.buttons == .create)
        #expect(recorder.virtualButton(.create, pressed: false, now: 1.12)?.buttons == [])
    }

    @Test func theScreensPSAndTheControllersDontLetGoOfEachOthers() {
        var recorder = RemotePlayInputRecorder()
        #expect(recorder.virtualButton(.ps, pressed: true, owner: .controllerPS, now: 1)?.buttons == .ps)
        // Already down: the screen's press changes nothing the console sees.
        #expect(recorder.virtualButton(.ps, pressed: true, owner: .screen, now: 1.01) == nil)
        // The screen lets go; the controller's is still held.
        #expect(recorder.virtualButton(.ps, pressed: false, owner: .screen, now: 1.02) == nil)
        #expect(recorder.state.buttons == .ps)
        #expect(recorder.virtualButton(.ps, pressed: false, owner: .controllerPS, now: 1.03)?.buttons == [])
    }
}

/// The pump: the recorder on its own queue, with a real clock.
@Suite struct RemotePlayInputPumpTests {
    private final class Taken: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: [RemotePlayControllerState]())
        func add(_ state: RemotePlayControllerState) { lock.withLock { $0.append(state) } }
        var all: [RemotePlayControllerState] { lock.withLock { $0 } }
    }

    @Test func tenThousandTransitionsArriveInOrderWhileTheMainThreadIsBusy() {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        // The main thread is held up throughout; nothing here waits for it.
        DispatchQueue.main.async { usleep(200_000) }
        let started = DispatchTime.now().uptimeNanoseconds
        pump.queue.sync {
            for _ in 0..<5_000 {
                pump.button(.cross, pressed: true)
                pump.button(.cross, pressed: false)
            }
        }
        let tookMs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        let activity = pump.takeActivity()
        let all = taken.all
        #expect(all.count == 10_000)
        #expect(all.enumerated().allSatisfy { index, state in state.buttons == (index % 2 == 0 ? .cross : []) })
        #expect(activity.counts.edges == 10_000)
        #expect(activity.events == 10_000)
        print(String(format: "measured: 10000 transitions through the pump in %.1f ms, none lost; the slowest from report to session %.3f ms", tookMs, activity.slowestSendMs))
        #expect(activity.slowestSendMs < 10)
    }

    @Test func anAnalogChangeHeldBackGoesByItself() async throws {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        pump.queue.sync {
            var analog = RemotePlayAnalog()
            analog.leftX = 1
            pump.analog(analog)
            analog.leftX = 2
            pump.analog(analog)
        }
        try await Task.sleep(for: .milliseconds(60))
        #expect(taken.all.map(\.leftX) == [1, 2])
    }

    /// Waits for what the pump has been asked so far, and what that asked in turn.
    private func settle(_ pump: RemotePlayInputPump) {
        for _ in 0..<3 { pump.queue.sync {} }
    }

    @Test func aPressReportedWithItsReleaseStillLastsLongEnoughToBeSeen() async throws {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        pump.press(.ps, owner: .controllerPS)
        pump.release(.ps, owner: .controllerPS)
        settle(pump)
        #expect(taken.all.map(\.buttons) == [.ps])
        try await Task.sleep(for: .milliseconds(200))
        #expect(taken.all.map(\.buttons) == [.ps, []])
    }

    @Test func aTapsLateReleaseDoesNotCutShortAPressAndHoldThatFollows() async throws {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        // A tap, then at once a press that is held.
        pump.press(.ps, owner: .controllerPS)
        pump.release(.ps, owner: .controllerPS)
        pump.press(.ps, owner: .controllerPS)
        // Well past when the tap's release was due.
        try await Task.sleep(for: .milliseconds(300))
        // Two presses, the second still held.
        #expect(taken.all.map(\.buttons) == [.ps, [], .ps])
        pump.release(.ps, owner: .controllerPS)
        try await Task.sleep(for: .milliseconds(50))
        #expect(taken.all.map(\.buttons) == [.ps, [], .ps, []])
    }

    @Test func theScreensButtonAndTheControllersEachLetGoOfTheirOwn() async throws {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        pump.press(.ps, owner: .controllerPS)
        // The screen's button is tapped while the controller's is held.
        pump.press(.ps, owner: .screen)
        pump.release(.ps, owner: .screen)
        try await Task.sleep(for: .milliseconds(250))
        #expect(taken.all.map(\.buttons) == [.ps])
        pump.release(.ps, owner: .controllerPS)
        try await Task.sleep(for: .milliseconds(50))
        #expect(taken.all.map(\.buttons) == [.ps, []])
    }

    @Test func aReleasePutOffBeforeStoppingDoesNothingToTheNextSession() async throws {
        let pump = RemotePlayInputPump()
        let first = Taken()
        pump.setSink { first.add($0) }
        pump.press(.ps, owner: .controllerPS)
        pump.release(.ps, owner: .controllerPS)
        // Play stops and starts again before the release was due.
        pump.releaseAll()
        pump.setSink(nil)
        let second = Taken()
        pump.setSink { second.add($0) }
        pump.press(.ps, owner: .controllerPS)
        try await Task.sleep(for: .milliseconds(300))
        #expect(first.all.map(\.buttons) == [.ps, []])
        // Still held in the new session: the old release was not for it.
        #expect(second.all.map(\.buttons) == [.ps])
    }

    @Test func aPSButtonHeldAsTheControllerIsTakenUpIsLetGoByItsRelease() async throws {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        // As the reader does for a PS button already down when it attaches.
        pump.press(.ps, owner: .controllerPS)
        try await Task.sleep(for: .milliseconds(150))
        pump.release(.ps, owner: .controllerPS)
        try await Task.sleep(for: .milliseconds(50))
        #expect(taken.all.map(\.buttons) == [.ps, []])
    }

    @Test func lettingGoOfEverythingReachesTheSinkBeforeItIsTakenAway() {
        let pump = RemotePlayInputPump()
        let taken = Taken()
        pump.setSink { taken.add($0) }
        pump.queue.sync { pump.button(.triangle, pressed: true) }
        pump.releaseAll()
        pump.setSink(nil)
        pump.queue.sync {}
        #expect(taken.all.map(\.buttons) == [.triangle, []])
    }
}

/// What each rumble motor is told, from the console's rumble and its haptics.
@Suite struct RemotePlayRumbleMixerTests {
    private func strengths(_ writes: [(side: Int, strength: Float)]) -> [Int: Float] {
        Dictionary(uniqueKeysWithValues: writes.map { ($0.side, $0.strength) })
    }

    @Test func leftOnlyRightOnlyAndBoth() {
        var mixer = RemotePlayRumbleMixer()
        mixer.rumble(left: 0.5, right: 0)
        #expect(strengths(mixer.writes(now: 1)) == [0: 0.5])
        mixer.rumble(left: 0.5, right: 1)
        #expect(strengths(mixer.writes(now: 1.01)) == [1: 1])
        mixer.rumble(left: 1, right: 0.2)
        #expect(strengths(mixer.writes(now: 1.1)) == [0: 1, 1: 0.2])
    }

    @Test func aStopIsNeverHeldBack() {
        var mixer = RemotePlayRumbleMixer()
        mixer.rumble(left: 1, right: 1)
        _ = mixer.writes(now: 1)
        mixer.rumble(left: 0, right: 0)
        // A millisecond later, far inside the gap between writes.
        #expect(strengths(mixer.writes(now: 1.001)) == [0: 0, 1: 0])
        #expect(mixer.writes(now: 1.002).isEmpty)
    }

    @Test func writesArePacedAndSmallChangesLeftOut() {
        var mixer = RemotePlayRumbleMixer()
        mixer.rumble(left: 0.5, right: 0)
        _ = mixer.writes(now: 1)
        mixer.rumble(left: 0.9, right: 0)
        #expect(mixer.writes(now: 1.01).isEmpty)
        #expect(strengths(mixer.writes(now: 1.05)) == [0: 0.9])
        mixer.rumble(left: 0.93, right: 0)
        #expect(mixer.writes(now: 1.2).isEmpty)
    }

    @Test func hapticsStopWhenTheirBurstsStopComing() {
        var mixer = RemotePlayRumbleMixer()
        mixer.haptics(left: 0.4, right: 0.6, now: 1)
        #expect(strengths(mixer.writes(now: 1)) == [0: 0.4, 1: 0.6])
        mixer.haptics(left: 0.4, right: 0.6, now: 1.05)
        #expect(mixer.writes(now: 1.06).isEmpty)
        // No burst for a tenth of a second: the motors stop by themselves.
        #expect(strengths(mixer.writes(now: 1.16)) == [0: 0, 1: 0])
    }

    @Test func eachMotorPlaysTheStrongerOfRumbleAndHaptics() {
        var mixer = RemotePlayRumbleMixer()
        mixer.rumble(left: 0.8, right: 0.1)
        mixer.haptics(left: 0.3, right: 0.7, now: 1)
        #expect(mixer.wanted(now: 1.01) == SIMD2(0.8, 0.7))
        // The burst has passed; the rumble holds.
        #expect(mixer.wanted(now: 1.2) == SIMD2(0.8, 0.1))
    }

    @Test func strengthsOutOfRangeAreMadeSafe() {
        var mixer = RemotePlayRumbleMixer()
        mixer.rumble(left: 7, right: -.infinity)
        mixer.haptics(left: .nan, right: -1, now: 1)
        #expect(mixer.wanted(now: 1) == SIMD2(1, 0))
    }
}

/// Who gets the controller's PS button, from the person's Home-button setting.
@Suite @MainActor struct RemotePlayHomeButtonTests {
    typealias HomeButton = RemotePlayControllerFeed.HomeButton

    @Test func eachSettingIsToldApart() {
        guard #available(macOS 27.0, visionOS 27.0, *) else { return }
        #expect(HomeButton(.systemDefault) == .system)
        #expect(HomeButton(.defer) == .deferred)
        #expect(HomeButton(.unavailable) == .unknown)
        // Disabled exists only on the Mac.
        #if os(macOS)
        #expect(HomeButton(.disabled) == .off)
        #endif
        // A value this SDK doesn't know stays unknown.
        #expect(GCControllerHomeButtonSettingsManager.InAppAction(rawValue: 77).map(HomeButton.init) == .unknown)
    }

    @Test func onlyDeferAndOffLetTheButtonReachTheGame() {
        #expect(!HomeButton.system.reachesTheGame)
        #expect(HomeButton.deferred.reachesTheGame)
        #expect(HomeButton.off.reachesTheGame)
        #expect(!HomeButton.unknown.reachesTheGame)
    }
}

/// A press held for the person lasts long enough, and only its own release lets it go.
@Suite struct RemotePlayPressHoldsTests {
    @Test func anEarlyReleaseWaitsUntilThePressIsOldEnough() {
        var holds = RemotePlayPressHolds()
        let hadOneWaiting = holds.down(.controllerPS, now: 1)
        #expect(!hadOneWaiting)
        let due = holds.up(.controllerPS, now: 1.001)
        #expect(due?.at == 1 + RemotePlayPressHolds.leastHold)
        #expect(due.map { holds.redeem($0.ticket) } == true)
        // Spent: it can't be acted on twice.
        #expect(due.map { holds.redeem($0.ticket) } == false)
    }

    @Test func aLateReleaseGoesAtOnce() {
        var holds = RemotePlayPressHolds()
        _ = holds.down(.screen, now: 1)
        #expect(holds.up(.screen, now: 3)?.at == 3)
    }

    @Test func aNewerPressMakesTheOlderReleaseWorthless() {
        var holds = RemotePlayPressHolds()
        _ = holds.down(.controllerPS, now: 1)
        let tap = holds.up(.controllerPS, now: 1.01)
        // The next press comes while the tap's release is still put off.
        let tapWasWaiting = holds.down(.controllerPS, now: 1.02)
        #expect(tapWasWaiting)
        #expect(tap.map { holds.redeem($0.ticket) } == false)
        let hold = holds.up(.controllerPS, now: 2)
        #expect(hold.map { holds.redeem($0.ticket) } == true)
    }

    @Test func ownersAreApartAndAResetSpendsEverything() {
        var holds = RemotePlayPressHolds()
        _ = holds.down(.controllerPS, now: 1)
        _ = holds.down(.screen, now: 1)
        let screen = holds.up(.screen, now: 1.2)
        #expect(screen.map { holds.redeem($0.ticket) } == true)
        let controller = holds.up(.controllerPS, now: 1.3)
        holds.reset()
        #expect(controller.map { holds.redeem($0.ticket) } == false)
        // A release with no press is nothing.
        #expect(holds.up(.screen, now: 2) == nil)
    }
}
