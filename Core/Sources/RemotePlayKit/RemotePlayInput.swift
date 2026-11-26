// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import os

/// Everything on a controller that isn't a button: what is read as a whole
/// whenever any of it changes.
public struct RemotePlayAnalog: Equatable, Sendable {
    public var l2: UInt8 = 0
    public var r2: UInt8 = 0
    public var leftX: Int16 = 0
    public var leftY: Int16 = 0
    public var rightX: Int16 = 0
    public var rightY: Int16 = 0
    public var touches: [RemotePlayControllerState.Touch] = []
    public var motion: RemotePlayControllerState.Motion?

    public init() {}
}

/// Who is holding a button down for the person, apart from the controller's
/// ordinary buttons. Each holds and lets go of its own press, so one can
/// never let go of another's.
public enum RemotePlayPressOwner: Hashable, Sendable, CaseIterable {
    /// The controller's PS button, which comes by way of the system.
    case controllerPS
    /// A button on the app's own screen.
    case screen
}

/// Sees that a press held for the person lasts at least `leastHold`, however
/// soon its release is reported, without one press's late release ever
/// cutting short a later press.
///
/// A release that comes early is put off until the press is old enough. Each
/// press has a number; the put-off release carries it and is only acted on
/// if that press is still the newest for its owner and nothing has reset the
/// holds since. Times are seconds on any one clock. Not thread-safe.
public struct RemotePlayPressHolds: Sendable {
    /// The least a held press lasts, 120 ms: the system may report the PS
    /// button's press and release together.
    public static let leastHold = 0.12

    public struct Ticket: Sendable, Equatable {
        public var owner: RemotePlayPressOwner
        fileprivate var number: Int
    }

    private var number = 0
    private var current: [RemotePlayPressOwner: Int] = [:]
    private var downAt: [RemotePlayPressOwner: Double] = [:]
    /// Owners whose release has been put off and not yet acted on.
    private var releasing: Set<RemotePlayPressOwner> = []

    public init() {}

    /// A press began. True when the owner's last press is still waiting to
    /// be let go: let it go first, so the two stay two presses.
    public mutating func down(_ owner: RemotePlayPressOwner, now: Double) -> Bool {
        let wasReleasing = releasing.remove(owner) != nil
        number += 1
        current[owner] = number
        downAt[owner] = now
        return wasReleasing
    }

    /// The press ended. When to let go of it, and the ticket to show then;
    /// nil when the owner has no press.
    public mutating func up(_ owner: RemotePlayPressOwner, now: Double) -> (at: Double, ticket: Ticket)? {
        guard let number = current[owner], let downAt = downAt[owner], !releasing.contains(owner) else { return nil }
        releasing.insert(owner)
        return (max(now, downAt + Self.leastHold), Ticket(owner: owner, number: number))
    }

    /// True if the put-off release should be acted on now; it is then spent.
    public mutating func redeem(_ ticket: Ticket) -> Bool {
        guard current[ticket.owner] == ticket.number, releasing.contains(ticket.owner) else { return false }
        releasing.remove(ticket.owner)
        current[ticket.owner] = nil
        downAt[ticket.owner] = nil
        return true
    }

    /// Forgets every press, so no release put off before this is acted on:
    /// play stopped, or everything was let go.
    public mutating func reset() {
        current = [:]
        downAt = [:]
        releasing = []
    }
}

/// Turns what the controller says into the states to send to the console, in
/// order, keeping every press and release.
///
/// The controller's state used to be looked at on a beat of 8 ms on the main
/// thread, and whatever it was then was sent. A button pressed and let go
/// between two beats was never seen, and neither was anything while the main
/// thread was held up (26 Nov 2026). Here each press and release is taken as
/// it is reported and gives a state to send at once. Only the sticks, the
/// depth of a trigger, a finger moving on the touchpad and motion are paced:
/// the newest goes at most every `analogGap`, and never holds a press back.
///
/// The console is sent whole states; chiaki-ng's core queues them in order and
/// makes each button's change into its own history event, so a state per
/// change is what keeps a press and its release apart.
///
/// Times are seconds on any one clock. Not thread-safe: one queue owns it.
public struct RemotePlayInputRecorder: Sendable {
    /// The least time between two states sent for analog changes alone, 4 ms.
    public static let analogGap = 0.004

    /// What it did since `takeCounts` was last called.
    public struct Counts: Sendable, Equatable {
        /// Presses and releases reported by the controller or the app.
        public var edges = 0
        /// Buttons that went down.
        public var presses = 0
        /// States handed back to send.
        public var sends = 0
        /// Analog changes folded into a later state, not sent on their own.
        public var paced = 0
        public init() {}
    }

    private var physical: RemotePlayControllerState.Buttons = []
    /// Buttons held for the person by something other than the controller's
    /// ordinary buttons, each owner's apart.
    private var held: [RemotePlayPressOwner: RemotePlayControllerState.Buttons] = [:]
    private var virtual: RemotePlayControllerState.Buttons { held.values.reduce([]) { $0.union($1) } }
    private var analog = RemotePlayAnalog()
    private var lastSent: RemotePlayControllerState?
    private var lastSentAt = -Double.infinity
    /// An analog change is waiting for `analogGap` to pass.
    private var pending = false
    private var counts = Counts()

    public init() {}

    /// The controller's state as it stands.
    public var state: RemotePlayControllerState {
        var state = RemotePlayControllerState()
        state.buttons = physical.union(virtual)
        state.l2 = analog.l2
        state.r2 = analog.r2
        state.leftX = analog.leftX
        state.leftY = analog.leftY
        state.rightX = analog.rightX
        state.rightY = analog.rightY
        state.touches = analog.touches
        state.motion = analog.motion
        return state
    }

    /// A button on the controller went down or up. The state to send now, or
    /// nil when it was already so.
    public mutating func button(_ button: RemotePlayControllerState.Buttons, pressed: Bool, now: Double) -> RemotePlayControllerState? {
        let before = physical.union(virtual)
        if pressed { physical.formUnion(button) } else { physical.subtract(button) }
        return edge(from: before, now: now)
    }

    /// An owner presses or lets go of a button for the person. It stays
    /// down while any owner, or the controller itself, holds it.
    public mutating func virtualButton(
        _ button: RemotePlayControllerState.Buttons, pressed: Bool, owner: RemotePlayPressOwner = .screen, now: Double
    ) -> RemotePlayControllerState? {
        let before = physical.union(virtual)
        if pressed { held[owner, default: []].formUnion(button) } else { held[owner]?.subtract(button) }
        return edge(from: before, now: now)
    }

    private mutating func edge(from before: RemotePlayControllerState.Buttons, now: Double) -> RemotePlayControllerState? {
        let after = physical.union(virtual)
        guard after != before else { return nil }
        counts.edges += after.symmetricDifference(before).rawValue.nonzeroBitCount
        counts.presses += after.subtracting(before).rawValue.nonzeroBitCount
        return send(now: now)
    }

    /// The sticks, triggers, touchpad or motion changed. The state to send
    /// now, or nil when it's unchanged or waits for `flush`.
    ///
    /// A trigger leaving or reaching rest, or reaching its end, and a finger
    /// coming down on or lifting off the touchpad are as good as a press:
    /// they go at once.
    public mutating func analog(_ new: RemotePlayAnalog, now: Double) -> RemotePlayControllerState? {
        guard new != analog else { return nil }
        let old = analog
        analog = new
        let isEdge = (old.l2 == 0) != (new.l2 == 0) || (old.r2 == 0) != (new.r2 == 0)
            || (old.l2 == 255) != (new.l2 == 255) || (old.r2 == 255) != (new.r2 == 255)
            || old.touches.map(\.id) != new.touches.map(\.id)
        if isEdge {
            counts.edges += 1
            return send(now: now)
        }
        if now - lastSentAt >= Self.analogGap { return send(now: now) }
        if pending { counts.paced += 1 }
        pending = true
        return nil
    }

    /// When `flush` next has something to send, if an analog change waits.
    public var flushDue: Double? { pending ? lastSentAt + Self.analogGap : nil }

    /// The newest analog state, once `analogGap` has passed since the last send.
    public mutating func flush(now: Double) -> RemotePlayControllerState? {
        guard pending, now - lastSentAt >= Self.analogGap else { return nil }
        return send(now: now)
    }

    /// Lets go of everything: the controller went away, or playing stopped.
    /// Without it a button held at that moment stays held on the console.
    public mutating func releaseAll(now: Double) -> RemotePlayControllerState? {
        let before = physical.union(virtual)
        physical = []
        held = [:]
        analog = RemotePlayAnalog()
        counts.edges += before.rawValue.nonzeroBitCount
        return send(now: now)
    }

    private mutating func send(now: Double) -> RemotePlayControllerState? {
        pending = false
        let state = state
        guard state != lastSent else { return nil }
        lastSent = state
        lastSentAt = now
        counts.sends += 1
        return state
    }

    public mutating func takeCounts() -> Counts {
        defer { counts = Counts() }
        return counts
    }
}

/// Owns the recorder on a queue of its own, off the main thread, and sends
/// what it gives. The controller's handlers are run on `queue` (it is the
/// controller's `handlerQueue`), so a press is on its way to the console
/// however busy the main thread is.
public final class RemotePlayInputPump: @unchecked Sendable {
    /// Where the controller's handlers run, and everything here with them.
    public let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.remote-play.input", qos: .userInteractive)

    /// What the pump did since `takeActivity` was last called.
    public struct Activity: Sendable, Equatable {
        public var counts = RemotePlayInputRecorder.Counts()
        /// Times the controller said something changed.
        public var events = 0
        /// The longest a state took from the controller's report to being
        /// handed to the session, in milliseconds.
        public var slowestSendMs = 0.0
        public init() {}
    }

    // Only touched on `queue`.
    private var recorder = RemotePlayInputRecorder()
    private var sink: (@Sendable (RemotePlayControllerState) -> Void)?
    private var flushScheduled = false
    private var holds = RemotePlayPressHolds()
    /// What it did, kept under a lock of its own so reading it never waits
    /// for the queue: a reader on the main thread that waited there hung the
    /// app when the queue was held up as play stopped (26 Nov 2026).
    private let tally = OSAllocatedUnfairLock(initialState: Activity())
    private let clock: @Sendable () -> Double

    public init(clock: @escaping @Sendable () -> Double = { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }) {
        self.clock = clock
    }

    /// Where states go from now on; nil stops sending. A new sink starts from
    /// a controller at rest.
    public func setSink(_ sink: (@Sendable (RemotePlayControllerState) -> Void)?) {
        queue.async { [self] in
            self.sink = sink
            recorder = RemotePlayInputRecorder()
            // A release put off in the last session has nothing to let go of in this one.
            holds.reset()
        }
    }

    /// On `queue`: a button on the controller went down or up.
    public func button(_ button: RemotePlayControllerState.Buttons, pressed: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        let started = clock()
        tally.withLock { $0.events += 1 }
        deliver(recorder.button(button, pressed: pressed, now: started), started: started)
    }

    /// On `queue`: the sticks, triggers, touchpad or motion as they now stand.
    public func analog(_ analog: RemotePlayAnalog) {
        dispatchPrecondition(condition: .onQueue(queue))
        let started = clock()
        tally.withLock { $0.events += 1 }
        deliver(recorder.analog(analog, now: started), started: started)
        scheduleFlush()
    }

    /// From any thread: an owner presses a button for the person. Follow it
    /// with `release`. The press lasts at least `RemotePlayPressHolds.leastHold`.
    public func press(_ button: RemotePlayControllerState.Buttons, owner: RemotePlayPressOwner) {
        queue.async { [self] in
            let started = clock()
            if holds.down(owner, now: started) {
                // Its last press was still waiting to be let go: two presses stay two.
                deliver(recorder.virtualButton(button, pressed: false, owner: owner, now: started), started: started)
            }
            deliver(recorder.virtualButton(button, pressed: true, owner: owner, now: started), started: started)
        }
    }

    /// From any thread: the owner lets go of the button it pressed. Let go
    /// at once if the press is old enough, and otherwise when it is, unless
    /// a newer press of the owner's or a new session has come by then.
    public func release(_ button: RemotePlayControllerState.Buttons, owner: RemotePlayPressOwner) {
        queue.async { [self] in
            let now = clock()
            guard let due = holds.up(owner, now: now) else { return }
            queue.asyncAfter(deadline: .now() + max(0, due.at - now), flags: .enforceQoS) { [self] in
                guard holds.redeem(due.ticket) else { return }
                let started = clock()
                deliver(recorder.virtualButton(button, pressed: false, owner: owner, now: started), started: started)
            }
        }
    }

    /// From any thread: lets go of everything, as when the controller goes away.
    public func releaseAll() {
        queue.async { [self] in
            let started = clock()
            holds.reset()
            deliver(recorder.releaseAll(now: started), started: started)
        }
    }

    private func deliver(_ state: RemotePlayControllerState?, started: Double) {
        let counts = recorder.takeCounts()
        if let state, let sink { sink(state) }
        let took = (clock() - started) * 1_000
        tally.withLock { tally in
            tally.counts.edges += counts.edges
            tally.counts.presses += counts.presses
            tally.counts.sends += counts.sends
            tally.counts.paced += counts.paced
            if state != nil { tally.slowestSendMs = max(tally.slowestSendMs, took) }
        }
    }

    /// Returns once everything asked of the pump so far has been done, so
    /// nothing is on its way to a session that is about to be closed.
    public func drain() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { done.resume() }
        }
    }

    /// An analog change held back goes when its time comes, with nothing else to prompt it.
    private func scheduleFlush() {
        guard !flushScheduled, let due = recorder.flushDue else { return }
        flushScheduled = true
        let wait = max(0, due - clock())
        queue.asyncAfter(deadline: .now() + wait, flags: .enforceQoS) { [self] in
            flushScheduled = false
            let started = clock()
            deliver(recorder.flush(now: started), started: started)
            scheduleFlush()
        }
    }

    public func takeActivity() -> Activity {
        tally.withLock { tally in
            defer { tally = Activity() }
            return tally
        }
    }
}

/// Decides what strength each rumble motor should have, from the two things
/// the console sends: plain rumble, which holds until it's changed, and the
/// DualSense's fine haptics, which come as bursts of sound and simply stop
/// coming. Apple's controllers take a strength, so a burst is played as its
/// loudness: an approximation, not the DualSense's own feel.
///
/// Each motor plays the stronger of the two. A burst counts for
/// `burstSeconds`, so the motor stops when the bursts do. Writes to the
/// controller are paced, because they share its Bluetooth link with the
/// presses coming back (25 Nov 2026), but a stop is never held back.
///
/// Times are seconds on any one clock. Not thread-safe.
public struct RemotePlayRumbleMixer: Sendable {
    /// How long a burst of haptics counts for after it came.
    public static let burstSeconds = 0.1
    /// The least time between two writes to a motor, unless it is to stop.
    public static let writeGap = 0.05
    /// A change smaller than this isn't worth a write.
    public static let leastChange: Float = 0.06

    private var rumble: SIMD2<Float> = .zero
    private var burst: SIMD2<Float> = .zero
    private var burstAt = -Double.infinity
    private var written: SIMD2<Float> = .zero
    private var writtenAt = SIMD2<Double>(repeating: -.infinity)

    public init() {}

    /// The console set the rumble motors, 0 to 1 each.
    public mutating func rumble(left: Float, right: Float) {
        rumble = SIMD2(Self.unit(left), Self.unit(right))
    }

    /// A burst of fine haptics came, as its loudness 0 to 1 on each side.
    public mutating func haptics(left: Float, right: Float, now: Double) {
        burst = SIMD2(Self.unit(left), Self.unit(right))
        burstAt = now
    }

    private static func unit(_ value: Float) -> Float { value.isFinite ? max(0, min(1, value)) : 0 }

    /// What each motor should be playing now.
    public func wanted(now: Double) -> SIMD2<Float> {
        now - burstAt < Self.burstSeconds ? pointwiseMax(rumble, burst) : rumble
    }

    /// The motors to write now, with their strengths: 0 for left, 1 for
    /// right. Empty when nothing has changed enough or it is too soon.
    public mutating func writes(now: Double) -> [(side: Int, strength: Float)] {
        let wanted = wanted(now: now)
        var writes: [(side: Int, strength: Float)] = []
        for side in 0..<2 {
            let old = written[side]
            let new = wanted[side]
            let stops = new == 0 && old != 0
            let starts = new != 0 && old == 0
            guard stops || starts || abs(new - old) > Self.leastChange else { continue }
            guard stops || now - writtenAt[side] >= Self.writeGap else { continue }
            written[side] = new
            writtenAt[side] = now
            writes.append((side, new))
        }
        return writes
    }

    /// Forgets everything, as when the motors were stopped from outside.
    public mutating func reset() { self = RemotePlayRumbleMixer() }
}
