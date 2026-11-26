// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import CoreHaptics
@preconcurrency import GameController
import VCRemotePlay
import VisionHDMICore
import os

/// A DualSense's state, as the console wants it.
public struct RemotePlayControllerState: Equatable, Sendable {
    public struct Buttons: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let cross = Buttons(rawValue: 1 << 0)
        public static let circle = Buttons(rawValue: 1 << 1)
        public static let square = Buttons(rawValue: 1 << 2)
        public static let triangle = Buttons(rawValue: 1 << 3)
        public static let dpadLeft = Buttons(rawValue: 1 << 4)
        public static let dpadRight = Buttons(rawValue: 1 << 5)
        public static let dpadUp = Buttons(rawValue: 1 << 6)
        public static let dpadDown = Buttons(rawValue: 1 << 7)
        public static let l1 = Buttons(rawValue: 1 << 8)
        public static let r1 = Buttons(rawValue: 1 << 9)
        public static let l3 = Buttons(rawValue: 1 << 10)
        public static let r3 = Buttons(rawValue: 1 << 11)
        public static let options = Buttons(rawValue: 1 << 12)
        public static let create = Buttons(rawValue: 1 << 13)
        public static let touchpad = Buttons(rawValue: 1 << 14)
        public static let ps = Buttons(rawValue: 1 << 15)
    }

    /// One finger on the touchpad, which is 1920 wide and 1079 high.
    public struct Touch: Equatable, Sendable {
        /// 0 to 127, the same while the finger stays down.
        public var id: Int8
        public var x: UInt16
        public var y: UInt16
    }

    /// Rotation rate in radians a second, acceleration with gravity in g, and
    /// where the controller points.
    public struct Motion: Equatable, Sendable {
        public var gyro: SIMD3<Float>
        public var acceleration: SIMD3<Float>
        /// A quaternion: x, y, z, w.
        public var orientation: SIMD4<Float>
    }

    public var buttons: Buttons = []
    /// 0 to 255.
    public var l2: UInt8 = 0
    public var r2: UInt8 = 0
    /// -32768 to 32767; left and up are negative.
    public var leftX: Int16 = 0
    public var leftY: Int16 = 0
    public var rightX: Int16 = 0
    public var rightY: Int16 = 0
    public var touches: [Touch] = []
    public var motion: Motion?

    public init() {}

    var raw: vcrp_controller_state {
        var raw = vcrp_controller_state()
        raw.buttons = buttons.rawValue
        raw.l2 = l2
        raw.r2 = r2
        raw.left_x = leftX
        raw.left_y = leftY
        raw.right_x = rightX
        raw.right_y = rightY
        raw.touch_id = (-1, -1)
        if let first = touches.first {
            raw.touch_id.0 = first.id
            raw.touch_x.0 = first.x
            raw.touch_y.0 = first.y
        }
        if touches.count > 1 {
            raw.touch_id.1 = touches[1].id
            raw.touch_x.1 = touches[1].x
            raw.touch_y.1 = touches[1].y
        }
        if let motion {
            raw.has_motion = true
            raw.gyro = (motion.gyro.x, motion.gyro.y, motion.gyro.z)
            raw.accel = (motion.acceleration.x, motion.acceleration.y, motion.acceleration.z)
            raw.orientation = (motion.orientation.x, motion.orientation.y, motion.orientation.z, motion.orientation.w)
        }
        return raw
    }

    /// A stick axis from GameController's -1...1, where up is positive, to
    /// the console's range, where up is negative.
    static func axis(_ value: Float, flipped: Bool = false) -> Int16 {
        let scaled = (flipped ? -value : value) * 32_767
        return Int16(max(-32_768, min(32_767, scaled.rounded())))
    }

    static func trigger(_ value: Float) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
}

/// Reads the controller on the pump's queue: its buttons as each goes down or
/// up, and everything else as a whole when any of it changes. Only touched on
/// that queue, but for `sendsMotion`.
final class RemotePlayControllerReader: @unchecked Sendable {
    private let pump: RemotePlayInputPump
    private var nextTouch: [Int8] = [0, 1]
    private var touching = [false, false]
    private var touchIDs: [Int8] = [-1, -1]
    private let motionOn = OSAllocatedUnfairLock(initialState: false)
    var sendsMotion: Bool {
        get { motionOn.withLock { $0 } }
        set { motionOn.withLock { $0 = newValue } }
    }

    init(pump: RemotePlayInputPump) {
        self.pump = pump
    }

    /// The controller's buttons, with the console's name for each.
    static func buttons(of pad: GCExtendedGamepad) -> [(GCControllerButtonInput, RemotePlayControllerState.Buttons)] {
        var all: [(GCControllerButtonInput?, RemotePlayControllerState.Buttons)] = [
            (pad.buttonA, .cross), (pad.buttonB, .circle), (pad.buttonX, .square), (pad.buttonY, .triangle),
            (pad.dpad.left, .dpadLeft), (pad.dpad.right, .dpadRight), (pad.dpad.up, .dpadUp), (pad.dpad.down, .dpadDown),
            (pad.leftShoulder, .l1), (pad.rightShoulder, .r1),
            (pad.leftThumbstickButton, .l3), (pad.rightThumbstickButton, .r3),
            (pad.buttonMenu, .options), (pad.buttonOptions, .create), (pad.buttonHome, .ps),
        ]
        if let dualSense = pad as? GCDualSenseGamepad {
            all.append((dualSense.touchpadButton, .touchpad))
        } else if let dualShock = pad as? GCDualShockGamepad {
            all.append((dualShock.touchpadButton, .touchpad))
        }
        return all.compactMap { input, bit in input.map { ($0, bit) } }
    }

    /// Takes the controller's reports from now on. They come on the pump's
    /// queue, which must already be the controller's `handlerQueue`.
    func attach(to controller: GCController, pad: GCExtendedGamepad) {
        let pump = pump
        Self.keepSystemButtons(of: pad, forTheGame: true)
        for (input, bit) in Self.buttons(of: pad) where bit != .ps {
            // The handler is told which way the button went, so a press and
            // its release are two calls however close together they come.
            input.pressedChangedHandler = { _, _, pressed in pump.button(bit, pressed: pressed) }
        }
        // The PS button comes through the system, which may report a tap's
        // press and release together. So it is held for the person as its
        // own press, which the pump keeps down at least 120 ms, and each
        // report is written to the log (26 Nov 2026).
        pad.buttonHome?.pressedChangedHandler = { _, value, pressed in
            RemotePlaySession.faultNotes.withLock { $0 }?.call("PS button: \(pressed ? "down" : "up") (value \(value))")
            if pressed { pump.press(.ps, owner: .controllerPS) } else { pump.release(.ps, owner: .controllerPS) }
        }
        pad.valueChangedHandler = { [weak self] pad, _ in
            guard let self else { return }
            pump.analog(read(pad, motion: pad.controller?.motion))
        }
        controller.motion?.valueChangedHandler = { [weak self, weak controller] motion in
            guard let self, sendsMotion, let pad = controller?.extendedGamepad else { return }
            pump.analog(read(pad, motion: motion))
        }
        // What is already held or tilted as it's taken up.
        pump.queue.async { [self] in
            for (input, bit) in Self.buttons(of: pad) where input.isPressed && bit != .ps { pump.button(bit, pressed: true) }
            // The PS button by the same way its later reports come, so its release lets it go.
            if pad.buttonHome?.isPressed == true { pump.press(.ps, owner: .controllerPS) }
            pump.analog(read(pad, motion: controller.motion))
        }
    }

    /// Says whether the app wants the PS, Create and Options buttons for the
    /// game, or gives them back to the system. This is only a preference:
    /// for the PS button the system follows it when the person's Home-button
    /// setting is "defer" (see `homeButton()`), and otherwise opens its own
    /// Home view, which also takes the controller away from the game until
    /// the person looks back (found in play, 26 Nov 2026). Given back when play stops.
    static func keepSystemButtons(of pad: GCExtendedGamepad, forTheGame: Bool) {
        // The Home button is asked for by its name in the physical profile
        // too, which is how Apple's header for the setting spells it.
        let home = pad.controller?.physicalInputProfile.buttons[GCInputButtonHome]
        for button in [pad.buttonHome, pad.buttonOptions, pad.buttonMenu, home] {
            button?.preferredSystemGestureState = forTheGame ? .disabled : .enabled
        }
    }

    static func detach(from controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        keepSystemButtons(of: pad, forTheGame: false)
        if let home = pad.buttonHome {
            RemotePlaySession.faultNotes.withLock { $0 }?.call(
                "PS button: given back to the system (preference \(home.preferredSystemGestureState == .enabled ? "enabled" : "not enabled: \(home.preferredSystemGestureState.rawValue)"))")
        }
        for (input, _) in buttons(of: pad) { input.pressedChangedHandler = nil }
        pad.valueChangedHandler = nil
        controller.motion?.valueChangedHandler = nil
    }

    /// On the queue: everything but the buttons, as it stands.
    private func read(_ pad: GCExtendedGamepad, motion: GCMotion?) -> RemotePlayAnalog {
        var analog = RemotePlayAnalog()
        analog.l2 = RemotePlayControllerState.trigger(pad.leftTrigger.value)
        analog.r2 = RemotePlayControllerState.trigger(pad.rightTrigger.value)
        analog.leftX = RemotePlayControllerState.axis(pad.leftThumbstick.xAxis.value)
        analog.leftY = RemotePlayControllerState.axis(pad.leftThumbstick.yAxis.value, flipped: true)
        analog.rightX = RemotePlayControllerState.axis(pad.rightThumbstick.xAxis.value)
        analog.rightY = RemotePlayControllerState.axis(pad.rightThumbstick.yAxis.value, flipped: true)
        var fingers: [GCControllerDirectionPad?] = [nil, nil]
        if let dualSense = pad as? GCDualSenseGamepad {
            fingers = [dualSense.touchpadPrimary, dualSense.touchpadSecondary]
        } else if let dualShock = pad as? GCDualShockGamepad {
            fingers = [dualShock.touchpadPrimary, dualShock.touchpadSecondary]
        }
        for (index, finger) in fingers.enumerated() {
            // GameController reports exactly 0, 0 for no finger.
            guard let finger, finger.xAxis.value != 0 || finger.yAxis.value != 0 else {
                touching[index] = false
                continue
            }
            if !touching[index] {
                touching[index] = true
                touchIDs[index] = nextTouch[index]
                nextTouch[index] = (nextTouch[index] &+ 2) & 0x7F
            }
            analog.touches.append(
                .init(
                    id: touchIDs[index], x: UInt16(((finger.xAxis.value + 1) / 2 * 1_919).rounded()),
                    y: UInt16(((1 - (finger.yAxis.value + 1) / 2) * 1_079).rounded())))
        }
        if sendsMotion, let motion, motion.sensorsActive, motion.hasRotationRate {
            // A controller that doesn't work out its own orientation or split
            // gravity from movement reports zeros for them: send what a
            // controller lying still would, never a quaternion of zeros.
            let acceleration: SIMD3<Float>
            if motion.hasGravityAndUserAcceleration {
                let gravity = motion.gravity
                let user = motion.userAcceleration
                acceleration = SIMD3(Float(gravity.x + user.x), Float(gravity.y + user.y), Float(gravity.z + user.z))
            } else {
                acceleration = SIMD3(Float(motion.acceleration.x), Float(motion.acceleration.y), Float(motion.acceleration.z))
            }
            let attitude = motion.attitude
            let orientation: SIMD4<Float> = motion.hasAttitude
                ? SIMD4(Float(attitude.x), Float(attitude.y), Float(attitude.z), Float(attitude.w)) : SIMD4(0, 0, 0, 1)
            analog.motion = .init(
                gyro: SIMD3(Float(motion.rotationRate.x), Float(motion.rotationRate.y), Float(motion.rotationRate.z)),
                acceleration: acceleration, orientation: orientation)
        }
        return analog
    }
}

/// Where the controller's states go and where the console's wishes for the
/// controller come from: a session, as far as the feed needs one.
public protocol RemotePlayControllerSink: AnyObject, Sendable {
    /// Sends the controller's state.
    func send(_ state: RemotePlayControllerState)
    /// Sets who is told what the console wants the controller to do.
    func onFeedback(_ handler: (@Sendable (RemotePlayFeedback) -> Void)?)
}

extension RemotePlaySession: RemotePlayControllerSink {}

/// Sends the first connected controller's presses to a session as they
/// happen, and passes what the console asks of the controller back to it.
///
/// The controller is read on a queue of its own (`RemotePlayInputPump`), so
/// a press never waits for the main thread. What the console sends back
/// (rumble, trigger effects, the light bar) is applied on a paced loop on
/// the main thread.
///
/// Whether the controller's own PS button reaches the app depends on the
/// person's Home-button setting (see `homeButton()`); `pressPS()` presses it
/// for them either way.
@MainActor
public final class RemotePlayControllerFeed {
    private weak var session: (any RemotePlayControllerSink)?
    private var controller: GCController?
    private var observers: [NSObjectProtocol] = []
    private let pump = RemotePlayInputPump()
    private lazy var reader = RemotePlayControllerReader(pump: pump)
    /// The name of the controller in use, for the screen.
    public private(set) var controllerName: String?

    public init() {}

    public func start(sending session: any RemotePlayControllerSink) {
        stop()
        self.session = session
        pump.setSink { [weak session] state in session?.send(state) }
        let pending = pending
        session.onFeedback { feedback in
            // The console sends haptics hundreds of times a second. Keep only
            // the newest of each kind; the paced loop applies them.
            pending.withLock { waiting in
                switch feedback {
                case .rumble: waiting.rumble = feedback
                case .haptics: waiting.haptics = feedback
                case .triggers: waiting.triggers = feedback
                case .lightBar, .playerNumber, .motionReset:
                    // Kept short if nothing is taking them: only the latest few matter.
                    if waiting.others.count >= 32 { waiting.others.removeFirst() }
                    waiting.others.append(feedback)
                }
                waiting.arrived += 1
            }
        }
        pacing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                self?.tick()
            }
        }
        let center = NotificationCenter.default
        // Keep getting the controller while another window, such as the menu's, has the person's eyes.
        GCController.shouldMonitorBackgroundEvents = true
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.attach() }
                })
        }
        attach()
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let controller { RemotePlayControllerReader.detach(from: controller) }
        // Whatever is held is let go on the console before the sending stops.
        pump.releaseAll()
        pump.setSink(nil)
        pacing?.cancel()
        pacing = nil
        pending.withLock { $0 = Pending() }
        mixer.reset()
        session?.onFeedback(nil)
        stopFeedback()
        controller = nil
        session = nil
    }

    /// Returns once the last states asked for, such as everything let go by
    /// `stop`, have gone to the session. Wait for it before closing the session.
    public func drain() async { await pump.drain() }

    // MARK: Pacing

    /// Feedback waiting to be applied: the newest rumble, burst of haptics and trigger effect, and the rarer kinds in order.
    private struct Pending: Sendable {
        var rumble: RemotePlayFeedback?
        var haptics: RemotePlayFeedback?
        var triggers: RemotePlayFeedback?
        var others: [RemotePlayFeedback] = []
        /// Messages of any kind since the loop last looked.
        var arrived = 0
    }
    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    private var pacing: Task<Void, Never>?
    private var mixer = RemotePlayRumbleMixer()

    /// For finding faults: what happened since this was last read.
    public struct Activity: Sendable {
        /// States sent to the console.
        public var sends = 0
        /// Writes to a rumble motor, and trigger effects set.
        public var rumbles = 0
        public var triggers = 0
        /// The longest wait between two beats of the feedback loop, which
        /// should be near 8; a large one means the main thread was held up.
        /// Presses don't wait for it.
        public var worstGapMs = 0.0
        /// Times the controller said something changed.
        public var events = 0
        /// Presses and releases taken, and buttons that went down.
        public var edges = 0
        public var presses = 0
        /// Analog changes folded into a later state.
        public var paced = 0
        /// The longest a state took from the controller's report to the session, in milliseconds.
        public var slowestSendMs = 0.0
        /// Times a controller was taken up (it connected, or another became current).
        public var attaches = 0
        /// Messages from the console for the controller, of any kind.
        public var feedback = 0
        /// Rumble engines made, and makes or writes that failed.
        public var motorsMade = 0
        public var motorFaults = 0
        public var motorFault = ""
    }
    private var activity = Activity()
    private var lastTick: ContinuousClock.Instant?

    public func takeActivity() -> Activity {
        defer { activity = Activity() }
        let input = pump.takeActivity()
        activity.sends = input.counts.sends
        activity.events = input.events
        activity.edges = input.counts.edges
        activity.presses = input.counts.presses
        activity.paced = input.counts.paced
        activity.slowestSendMs = input.slowestSendMs
        return activity
    }

    private static var seconds: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    /// One beat of the paced loop: apply what the console asked of the controller.
    private func tick() {
        let now = ContinuousClock.now
        if let lastTick {
            let gap = Double((now - lastTick).components.attoseconds) / 1e15 + Double((now - lastTick).components.seconds) * 1_000
            activity.worstGapMs = max(activity.worstGapMs, gap)
        }
        lastTick = now
        let waiting = pending.withLock { waiting -> Pending in
            defer { waiting = Pending() }
            return waiting
        }
        activity.feedback += waiting.arrived
        for feedback in waiting.others { apply(feedback) }
        if let triggers = waiting.triggers { apply(triggers) }
        let seconds = Self.seconds
        if case .rumble(let left, let right) = waiting.rumble { mixer.rumble(left: left, right: right) }
        if case .haptics(let left, let right) = waiting.haptics { mixer.haptics(left: left, right: right, now: seconds) }
        guard feedbackOn, let controller else { return }
        // Rumble goes to the controller over the same Bluetooth link its
        // presses come back on, so the mixer paces the writes.
        for write in mixer.writes(now: seconds) {
            activity.rumbles += 1
            rumble(write.side, write.strength, on: controller)
        }
    }

    // MARK: What the console sends back

    /// One rumble motor: a haptic engine on a handle, with a player whose strength is set as the game asks.
    private struct Motor {
        var engine: CHHapticEngine
        var player: any CHHapticPatternPlayer
        var isOn = false
        /// Set when the system stops or resets the engine, from its own thread.
        var stopped: OSAllocatedUnfairLock<Bool>
    }
    private var motors: [Motor?] = [nil, nil]
    private var motorsFor: GCController?
    /// Whether the controller's motion (tilting and turning it) is sent to
    /// the console. Few games use it.
    public var sendsMotion = false {
        didSet {
            reader.sendsMotion = sendsMotion
            controller?.motion?.sensorsActive = sendsMotion
        }
    }

    /// Whether rumble and trigger effects are passed on to the controller.
    public var feedbackOn = true {
        didSet { if !feedbackOn { stopFeedback() } }
    }

    private func apply(_ feedback: RemotePlayFeedback) {
        guard let controller else { return }
        switch feedback {
        case .rumble, .haptics:
            break
        case .triggers(let left, let right):
            activity.triggers += 1
            guard feedbackOn, let pad = controller.extendedGamepad as? GCDualSenseGamepad else { return }
            Self.set(pad.leftTrigger, left.action)
            Self.set(pad.rightTrigger, right.action)
        case .lightBar(let red, let green, let blue):
            controller.light?.color = GCColor(red: red, green: green, blue: blue)
        case .playerNumber(let number):
            controller.playerIndex = GCControllerPlayerIndex(rawValue: max(0, min(3, number - 1))) ?? .index1
        case .motionReset:
            break
        }
    }

    private func rumble(_ side: Int, _ strength: Float, on controller: GCController) {
        if motorsFor !== controller {
            stopMotors()
            motorsFor = controller
        }
        // The system stopped the engine, as it does when the app goes to the back.
        if let motor = motors[side], motor.stopped.withLock({ $0 }) { motors[side] = nil }
        // Making an engine is slow and, tried over and over, the controller's
        // presses stopped arriving (25 Nov 2026: on the Vision Pro the
        // system's haptics service dropped every engine as it started). So
        // only two tries in any thirty seconds, the second on the
        // controller's general rumble.
        if motors[side] == nil, strength > 0, motorTries[side].allows(now: Self.seconds) {
            activity.motorsMade += 1
            switch Self.motor(on: controller, side: side, general: motorFailures[side] % 2 == 1) {
            case .success(let motor):
                motors[side] = motor
                motorFailures[side] = 0
            case .failure(let failure):
                activity.motorFaults += 1
                activity.motorFault = failure.words
                motorFailures[side] += 1
            }
        }
        guard var motor = motors[side] else { return }
        do {
            if strength > 0 {
                try motor.player.sendParameters(
                    [CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: strength, relativeTime: 0)], atTime: CHHapticTimeImmediate)
                if !motor.isOn {
                    try motor.player.start(atTime: CHHapticTimeImmediate)
                    motor.isOn = true
                }
            } else if motor.isOn {
                try motor.player.stop(atTime: CHHapticTimeImmediate)
                motor.isOn = false
            }
            motors[side] = motor
        } catch {
            motors[side] = nil
            motorFailures[side] += 1
            activity.motorFaults += 1
            activity.motorFault = "write: \(error)"
        }
    }

    struct MotorFailure: Error { var words: String }
    /// Tries at making each side's engine: see `rumble`.
    private var motorTries = [RestartLimit(most: 2, seconds: 30), RestartLimit(most: 2, seconds: 30)]
    /// Engines that failed in a row on each side of this controller.
    private var motorFailures = [0, 0]

    /// The pattern a motor plays: one unending buzz whose strength is then set as the game asks.
    private static func buzz(side: Int, seconds: TimeInterval = TimeInterval(GCHapticDurationInfinite)) throws -> CHHapticPattern {
        let event = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: side == 0 ? 0.2 : 0.8),
            ], relativeTime: 0, duration: seconds)
        return try CHHapticPattern(events: [event], parameters: [])
    }

    private static func motor(on controller: GCController, side: Int, general: Bool) -> Result<Motor, MotorFailure> {
        guard let haptics = controller.haptics else { return .failure(MotorFailure(words: "the controller has no haptics")) }
        let wanted: GCHapticsLocality = side == 0 ? .leftHandle : .rightHandle
        let locality = !general && haptics.supportedLocalities.contains(wanted) ? wanted : .default
        guard let engine = haptics.createEngine(withLocality: locality) else {
            return .failure(MotorFailure(words: "no engine for \(locality.rawValue) of \(haptics.supportedLocalities.map(\.rawValue).sorted())"))
        }
        let stopped = OSAllocatedUnfairLock(initialState: false)
        engine.stoppedHandler = { _ in stopped.withLock { $0 = true } }
        engine.resetHandler = { stopped.withLock { $0 = true } }
        do {
            try engine.start()
            // The plain player, not the advanced one: a controller's haptics
            // service drops the connection when an advanced player is made
            // on it (NSCocoaErrorDomain 4097 from gamecontrollerd.haptics,
            // seen here on 25 Nov 2026 and in Apple's forums, thread 773615,
            // where the plain player works on the same controller). The plain
            // player takes a strength as it plays all the same.
            let player = try engine.makePlayer(with: buzz(side: side))
            return .success(Motor(engine: engine, player: player, stopped: stopped))
        } catch {
            return .failure(MotorFailure(words: "\(locality.rawValue): \(error)"))
        }
    }

    /// Tries the current controller's rumble by itself, with no console in
    /// it: each place the controller says it can rumble, with the plain
    /// player and then the advanced one, a third of a second each. The words
    /// say what worked, for the log. If nothing is felt here, no game's
    /// rumble will be either.
    public static func testRumble() async -> String {
        guard let controller = GCController.current ?? GCController.controllers().first else { return "rumble test: no controller" }
        guard let haptics = controller.haptics else { return "rumble test: \(controller.vendorName ?? "controller") has no haptics" }
        let places = haptics.supportedLocalities.map(\.rawValue).sorted()
        var words = ["rumble test on \(controller.vendorName ?? "controller"), places \(places)"]
        for place in [GCHapticsLocality.default, .leftHandle, .rightHandle] where place == .default || haptics.supportedLocalities.contains(place) {
            for advanced in [false, true] {
                let kind = "\(place.rawValue) \(advanced ? "advanced" : "plain") player"
                guard let engine = haptics.createEngine(withLocality: place) else {
                    words.append("\(kind): no engine")
                    continue
                }
                let stopped = OSAllocatedUnfairLock(initialState: "")
                engine.stoppedHandler = { reason in stopped.withLock { $0 = "engine stopped (\(reason.rawValue))" } }
                do {
                    try await engine.start()
                    let pattern = try buzz(side: place == .rightHandle ? 1 : 0, seconds: 0.3)
                    let player: any CHHapticPatternPlayer = advanced ? try engine.makeAdvancedPlayer(with: pattern) : try engine.makePlayer(with: pattern)
                    try player.start(atTime: CHHapticTimeImmediate)
                    try? await Task.sleep(for: .milliseconds(450))
                    let after = stopped.withLock { $0 }
                    words.append("\(kind): played\(after.isEmpty ? "" : ", then \(after)")")
                } catch {
                    words.append("\(kind): \(error)")
                }
                try? await engine.stop()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        return words.joined(separator: "; ")
    }

    private func stopMotors() {
        for motor in motors {
            try? motor?.player.stop(atTime: CHHapticTimeImmediate)
            motor?.engine.stop()
        }
        motors = [nil, nil]
        motorsFor = nil
        motorTries = [RestartLimit(most: 2, seconds: 30), RestartLimit(most: 2, seconds: 30)]
        motorFailures = [0, 0]
        mixer.reset()
    }

    private func stopFeedback() {
        stopMotors()
        if let pad = controller?.extendedGamepad as? GCDualSenseGamepad {
            pad.leftTrigger.setModeOff()
            pad.rightTrigger.setModeOff()
        }
    }

    private static func set(_ trigger: GCDualSenseAdaptiveTrigger, _ action: RemotePlayTriggerEffect.Action) {
        func positional(_ values: [Float]) -> (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) {
            let v = values + Array(repeating: 0, count: max(0, 10 - values.count))
            return (v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9])
        }
        switch action {
        case .off: trigger.setModeOff()
        case .feedback(let start, let strength):
            trigger.setModeFeedbackWithStartPosition(start, resistiveStrength: strength)
        case .zonedFeedback(let strengths):
            trigger.setModeFeedback(resistiveStrengths: GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths(values: positional(strengths)))
        case .weapon(let start, let end, let strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case .vibration(let start, let amplitude, let frequency):
            trigger.setModeVibrationWithStartPosition(start, amplitude: amplitude, frequency: frequency)
        case .zonedVibration(let amplitudes, let frequency):
            trigger.setModeVibration(amplitudes: GCDualSenseAdaptiveTrigger.PositionalAmplitudes(values: positional(amplitudes)), frequency: frequency)
        }
    }

    /// Who gets the controller's PS button while this app is in front. It is
    /// the person's own setting (Settings, game controller, the Home
    /// button's in-app action), which an app can read and open but not change.
    public enum HomeButton: String, Sendable {
        /// The system's default: it handles the button whatever the app
        /// prefers, and opens its own Home view.
        case system
        /// Defer: the system follows the app's preference. It reaches the
        /// PS5 because the app asks for it with
        /// `preferredSystemGestureState = .disabled` while playing; without
        /// that the system would still take it.
        case deferred
        /// The system's response is switched off altogether, so the button
        /// reaches the app whatever it prefers. Only the Mac has this.
        case off
        /// The system wouldn't say, or is too old to have the setting.
        case unknown

        /// True when the button reaches the PS5 while playing.
        public var reachesTheGame: Bool { self == .deferred || self == .off }

        @available(macOS 27.0, visionOS 27.0, *)
        init(_ action: GCControllerHomeButtonSettingsManager.InAppAction) {
            switch action {
            case .systemDefault: self = .system
            case .defer: self = .deferred
            #if os(macOS)
            case .disabled: self = .off
            #endif
            default: self = .unknown
            }
        }
    }

    /// Reads the person's setting. It can only be read while a controller is connected.
    public func homeButton() -> (who: HomeButton, words: String) {
        guard #available(macOS 27.0, visionOS 27.0, *) else { return (.unknown, "PS button setting: this system has none") }
        do {
            let setting = try GCControllerHomeButtonSettingsManager().controllerHomeButtonInAppAction
            let bound = controller?.extendedGamepad?.buttonHome?.isBoundToSystemGesture
            let who = HomeButton(setting.action)
            return (who, "PS button setting: in-app action \(setting.action.rawValue) (\(who.rawValue)), \(setting.customized == .user ? "set by the person" : "the system's default"), bound to a system gesture: \(bound.map(String.init) ?? "no button")")
        } catch {
            return (.unknown, "PS button setting: \(error)")
        }
    }

    /// Opens Settings where the person can let the PS button go to the app.
    /// The words say what went wrong, or nil when Settings opened.
    public func openHomeButtonSettings() -> String? {
        guard #available(macOS 27.0, visionOS 27.0, *) else { return "This system has no setting for it." }
        do {
            try GCControllerHomeButtonSettingsManager().openControllerHomeButtonSettings(for: .customizeInAppAction)
            return nil
        } catch {
            return "\(error.localizedDescription)"
        }
    }

    /// Presses and lets go of a button for the person, such as the PS button
    /// when their Home-button setting leaves it with the system.
    public func press(_ button: RemotePlayControllerState.Buttons) {
        // The pump keeps it down long enough for the console to see.
        pump.press(button, owner: .screen)
        pump.release(button, owner: .screen)
    }

    /// Presses and lets go of the PS button.
    public func pressPS() { press(.ps) }

    private func attach() {
        let found = GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
        guard found !== controller else { return }
        if let controller {
            RemotePlayControllerReader.detach(from: controller)
            // The one that went away can't say its buttons came up.
            pump.releaseAll()
        }
        controller = found
        activity.attaches += 1
        controllerName = found?.vendorName
        guard let found, let pad = found.extendedGamepad else { return }
        // Its reports come on the pump's queue, not the main thread.
        found.handlerQueue = pump.queue
        found.motion?.sensorsActive = sendsMotion
        reader.attach(to: found, pad: pad)
    }
}
