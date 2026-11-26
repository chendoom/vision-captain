// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import CoreMedia
import Foundation
import VCRemotePlay
import os

/// What to ask the console for.
public struct RemotePlayRequest: Equatable, Sendable {
    public enum Codec: String, Sendable, CaseIterable { case h264, hevc, hevcHDR }

    /// 360, 540, 720 or 1080. A PS5 sends no more than 1080.
    public var height = 1080
    /// 30 or 60.
    public var framesPerSecond = 60
    /// Nil lets the core choose for the height (15 Mbps at 1080).
    public var bitrateKbps: Int?
    public var codec = Codec.hevc
    /// Wake the console first when it's resting.
    public var wakes = true
    /// Sound channels to ask for: 2 (stereo), 6 (5.1) or 8 (7.1).
    public var soundChannels = 2
    /// Have the console treat the controller as a DualSense, so it sends
    /// trigger effects and haptics rather than plain rumble.
    public var dualSense = true
    /// The PS5's 3D audio, meant for headphones.
    public var audio3D = false
    /// Reach the console through PlayStation Network, away from home. Needs
    /// a signed-in player.
    public var overInternet = false
    /// Let the console's on-screen keyboard be typed from here.
    public var keyboard = true

    public init() {}
}

public enum RemotePlayState: String, Sendable { case connecting, playing, leaving, ended }

/// The steps of connecting, in the order the core takes them.
public enum RemotePlayConnectStep: Int, Sendable {
    case findingConsole, openingAccountSession, wakingConsole, pairing, reachingConsole, openingStreamRoute
    case requestingSession, openingControl, measuringConnection, startingStream
}

/// How a session ended.
public struct RemotePlayEnding: Equatable, Sendable {
    /// The person left, or asked the console to rest.
    public var wasLeft: Bool
    /// The core's cause (`EndReason::Cause`) and the console's reason
    /// (`ConsoleQuit::Reason`), as their numbers, for a log.
    public var cause: Int?
    public var consoleQuit: Int?
    /// The core's own words for a log, in English.
    public var words: String

    /// The console is being played by someone else, at it or over Remote Play.
    public var consoleInUse: Bool { consoleQuit == 3 || cause == 23 }
}

public enum RemotePlayEvent: Equatable, Sendable {
    case state(RemotePlayState)
    case connecting(RemotePlayConnectStep)
    /// The console wants its four-digit login passcode.
    case loginPasscodeNeeded(wrongBefore: Bool)
    /// The console's on-screen keyboard is open holding this text, or nil when it closed.
    case keyboard(text: String?)
    /// The console is withholding its picture, as it does for some films and screens.
    case pictureBlocked(Bool)
    /// Nothing has come from the console for a while, or it has come back.
    case connectionWaiting(Bool)
    case ended(RemotePlayEnding)
}

/// What the console wants the controller to do.
public enum RemotePlayFeedback: Equatable, Sendable {
    /// The two rumble motors, 0 to 1.
    case rumble(left: Float, right: Float)
    case triggers(left: RemotePlayTriggerEffect, right: RemotePlayTriggerEffect)
    /// The light bar's colour, each 0 to 1.
    case lightBar(red: Float, green: Float, blue: Float)
    case playerNumber(Int)
    /// A burst of the DualSense's fine haptics, as its strength 0 to 1 on each side.
    case haptics(left: Float, right: Float)
    case motionReset
}

/// A closure to keep in a lock. See `RemotePlaySession.feedback` for why it
/// is not kept bare.
public struct Handler<Value>: Sendable {
    public let call: @Sendable (Value) -> Void
    public init(_ call: @escaping @Sendable (Value) -> Void) { self.call = call }
}

public enum RemotePlayStartError: String, Error, Sendable {
    case coreClosed, unknownPlayer, unknownConsole, busy, notPaired, unreachable, remotePlayDisabled, invalidRequest
    case failed

    init?(_ result: vcrp_start_result) {
        switch result {
        case VCRP_START_STARTED: return nil
        case VCRP_START_CORE_CLOSED: self = .coreClosed
        case VCRP_START_UNKNOWN_PLAYER: self = .unknownPlayer
        case VCRP_START_UNKNOWN_CONSOLE: self = .unknownConsole
        case VCRP_START_BUSY: self = .busy
        case VCRP_START_NOT_PAIRED: self = .notPaired
        case VCRP_START_UNREACHABLE: self = .unreachable
        case VCRP_START_REMOTE_PLAY_DISABLED: self = .remotePlayDisabled
        case VCRP_START_INVALID_REQUEST: self = .invalidRequest
        default: self = .failed
        }
    }
}

/// What a running session measures.
public struct RemotePlayStatistics: Equatable, Sendable {
    public var megabitsPerSecond: Double
    /// 0 to 1.
    public var packetLoss: Double
    public var roundTripMilliseconds: Double
    public var framesReceived: UInt64
    public var framesLost: UInt64
    /// How unevenly packets arrive.
    public var jitterMilliseconds: Double
    /// Frames rebuilt from the stream's own repair data.
    public var framesRepaired: UInt64
    /// The picture the console says it is sending, when it says.
    public var consoleSize: (width: Int, height: Int)? {
        consoleWidth > 0 && consoleHeight > 0 ? (consoleWidth, consoleHeight) : nil
    }
    var consoleWidth: Int
    var consoleHeight: Int
    /// Controller states queued and not yet sent to the console.
    public var controllerPending: Int
}

/// Takes each video frame, ready for an `AVSampleBufferVideoRenderer`, on the
/// session's own thread. Return false when the frame couldn't be shown, so
/// the console is asked for a fresh start.
public typealias RemotePlayVideoSink = @Sendable (CMSampleBuffer) -> Bool

/// One go at playing a console: picture and sound out, the controller in.
///
/// Start it with `RemotePlaySession.start`, read `events` until `.ended`, and
/// call `close()` when done with it.
public final class RemotePlaySession: @unchecked Sendable {
    public let events: AsyncStream<RemotePlayEvent>

    private let continuation: AsyncStream<RemotePlayEvent>.Continuation
    private let video: RemotePlayVideoSink
    private let sound = RemotePlaySound()
    private let microphone = RemotePlayMicrophone()
    /// Told what the console wants the controller to do, on the session's thread.
    // A closure kept directly as a lock's state gains a wrapper on every read
    // (the lock is generic, so the closure is converted going in and out), and
    // after a few thousand reads calling it overflows the stack. Inside a
    // struct it is kept as it is.
    private let feedback = OSAllocatedUnfairLock<Handler<RemotePlayFeedback>?>(initialState: nil)
    private struct Picture: @unchecked Sendable {
        var format: CMVideoFormatDescription?
        var isHEVC = false
    }
    private let picture = OSAllocatedUnfairLock(initialState: Picture())
    private struct Counts: Sendable {
        var arrived = 0
        var refused = 0
        var last: ContinuousClock.Instant?
        var longestGapMs = 0.0
    }
    private let counts = OSAllocatedUnfairLock(initialState: Counts())
    /// Frames that arrived from the console and frames the player refused,
    /// since this was last read. For finding faults.
    public func takeFrameCounts() -> (arrived: Int, refused: Int, longestGapMs: Double) {
        counts.withLock { counts in
            defer { counts = Counts(last: counts.last) }
            return (counts.arrived, counts.refused, counts.longestGapMs)
        }
    }

    /// The core's session. Every call into it goes through `withCore`, so
    /// none can run while `close` destroys it, or after.
    private let native = NativeLifetime()

    /// Runs `body` with the core's session, or returns nil when there is none
    /// (not started, closing or closed).
    private func withCore<Result>(_ body: (OpaquePointer) -> Result) -> Result? {
        native.use { address in OpaquePointer(bitPattern: address).map(body) } ?? nil
    }

    private init(video: @escaping RemotePlayVideoSink) {
        self.video = video
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    /// Starts playing a paired console. The call may wake the console first,
    /// which takes up to about 25 seconds.
    public static func start(
        _ player: RemotePlayPlayer, consoleID: String, request: RemotePlayRequest = RemotePlayRequest(),
        video: @escaping RemotePlayVideoSink
    ) async throws(RemotePlayStartError) -> RemotePlaySession {
        let session = RemotePlaySession(video: video)
        let failure = await RemotePlay.detached { session.begin(player, consoleID: consoleID, request: request) }
        if let failure { throw failure }
        return session
    }

    private func begin(_ player: RemotePlayPlayer, consoleID: String, request: RemotePlayRequest) -> RemotePlayStartError? {
        var asked = vcrp_play_request()
        asked.height = UInt32(request.height)
        asked.fps = UInt32(request.framesPerSecond)
        asked.bitrate_kbps = UInt32(request.bitrateKbps ?? 0)
        asked.codec =
            switch request.codec {
            case .h264: VCRP_CODEC_H264
            case .hevc: VCRP_CODEC_HEVC
            case .hevcHDR: VCRP_CODEC_HEVC_HDR
            }
        asked.wake = request.wakes
        asked.sound_channels = UInt32(request.soundChannels)
        asked.dualsense = request.dualSense
        asked.audio_3d = request.audio3D
        asked.over_internet = request.overInternet
        asked.keyboard = request.keyboard

        var callbacks = vcrp_session_callbacks()
        // The session keeps itself alive through this until `close`.
        callbacks.context = Unmanaged.passRetained(self).toOpaque()
        callbacks.on_state = { state, context in
            let states: [vcrp_session_state: RemotePlayState] = [
                VCRP_SESSION_CONNECTING: .connecting, VCRP_SESSION_PLAYING: .playing,
                VCRP_SESSION_LEAVING: .leaving, VCRP_SESSION_ENDED: .ended,
            ]
            if let state = states[state] { RemotePlaySession.from(context).continuation.yield(.state(state)) }
        }
        callbacks.on_connect_step = { step, context in
            if let step = RemotePlayConnectStep(rawValue: Int(step)) {
                RemotePlaySession.from(context).continuation.yield(.connecting(step))
            }
        }
        callbacks.on_video = { frame, context in
            guard let frame else { return false }
            return RemotePlaySession.from(context).take(frame.pointee)
        }
        callbacks.on_audio = { samples, frames, channels, rate, context in
            guard let samples else { return }
            RemotePlaySession.from(context).sound.write(
                UnsafeBufferPointer(start: samples, count: frames * Int(channels)), channels: Int(channels), rate: Double(rate))
        }
        callbacks.on_login_pin_needed = { wrongBefore, context in
            RemotePlaySession.from(context).continuation.yield(.loginPasscodeNeeded(wrongBefore: wrongBefore))
        }
        callbacks.on_feedback = { feedback, context in
            guard let feedback = feedback?.pointee, let told = RemotePlayFeedback(feedback) else { return }
            let session = RemotePlaySession.from(context)
            #if DEBUG
            session.noteStack(feedback: true)
            #endif
            session.feedback.withLock { $0 }?.call(told)
        }
        callbacks.on_keyboard = { open, text, context in
            RemotePlaySession.from(context).continuation.yield(.keyboard(text: open ? text.map { String(cString: $0) } ?? "" : nil))
        }
        callbacks.on_picture_blocked = { blocked, context in
            RemotePlaySession.from(context).continuation.yield(.pictureBlocked(blocked))
        }
        callbacks.on_connection_waiting = { waiting, context in
            RemotePlaySession.from(context).continuation.yield(.connectionWaiting(waiting))
        }
        callbacks.on_ended = { ending, context in
            guard let ending = ending?.pointee else { return }
            let session = RemotePlaySession.from(context)
            session.sound.stop()
            session.microphone.stop()
            session.continuation.yield(
                .ended(
                    RemotePlayEnding(
                        wasLeft: ending.left, cause: ending.cause < 0 ? nil : Int(ending.cause),
                        consoleQuit: ending.console_quit < 0 ? nil : Int(ending.console_quit),
                        words: ending.words.map { String(cString: $0) } ?? "")))
            session.continuation.finish()
        }

        var started: OpaquePointer?
        let result = vcrp_session_start(player.account, consoleID, &asked, &callbacks, &started)
        if let failure = RemotePlayStartError(result) {
            Unmanaged<RemotePlaySession>.fromOpaque(callbacks.context).release()
            continuation.finish()
            return failure
        }
        native.hold(UInt(bitPattern: started))
        return nil
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> RemotePlaySession {
        Unmanaged<RemotePlaySession>.fromOpaque(context!).takeUnretainedValue()
    }

    private struct StackUse: Sendable {
        var size = 0
        var atPicture = 0
        var atFeedback = 0
        var map = ""
        var mapped: ContinuousClock.Instant?
        var toldDeep = false
    }
    private let stackUse = OSAllocatedUnfairLock(initialState: StackUse())
    /// Where fault-finding notes go at once, from any thread.
    public static let faultNotes = OSAllocatedUnfairLock<Handler<String>?>(initialState: nil)
    /// How much of its stack the session's thread had used when a picture and
    /// when controller feedback last arrived, the stack's size, in bytes, and
    /// the memory the stack really has. For finding faults: the thread once
    /// ran out of stack.
    public func sessionStack() -> (size: Int, atPicture: Int, atFeedback: Int, map: String) {
        stackUse.withLock { ($0.size, $0.atPicture, $0.atFeedback, $0.map) }
    }

    /// The memory regions at and below an address, as the kernel has them.
    private static func regions(from address: UInt, count: Int) -> String {
        var words: [String] = []
        var at = vm_address_t(address)
        for _ in 0..<count {
            var start = at
            var size: vm_size_t = 0
            var info = vm_region_basic_info_data_64_t()
            var infoCount = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<Int32>.size)
            var object: mach_port_t = 0
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(infoCount)) {
                    vm_region_64(mach_task_self_, &start, &size, VM_REGION_BASIC_INFO_64, $0, &infoCount, &object)
                }
            }
            guard result == KERN_SUCCESS else { words.append("none at \(String(at, radix: 16))"); break }
            words.append("\(String(start, radix: 16))+\(size / 1024)K prot \(info.protection)")
            guard start > 0x4000, start <= at else { break }
            at = start - 1
        }
        return words.joined(separator: " | ")
    }

    private func noteStack(feedback: Bool) {
        let thread = pthread_self()
        var marker = 0
        let top = UInt(bitPattern: pthread_get_stackaddr_np(thread))
        let here = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
        let used = Int(top) - Int(here)
        let size = pthread_get_stacksize_np(thread)
        let now = ContinuousClock.now
        let (mapNow, deepNow) = stackUse.withLock { use -> (Bool, Bool) in
            use.size = size
            if feedback { use.atFeedback = max(use.atFeedback, used) } else { use.atPicture = used }
            let mapNow = use.mapped.map { now - $0 > .seconds(1) } ?? true
            if mapNow { use.mapped = now }
            let deepNow = used > 24_000 && !use.toldDeep
            if deepNow { use.toldDeep = true }
            return (mapNow, deepNow)
        }
        if mapNow {
            let map = "thread \(pthread_mach_thread_np(thread)) top \(String(top, radix: 16)) here \(String(here, radix: 16)): "
                + Self.regions(from: here, count: 4)
            stackUse.withLock { $0.map = map }
        }
        if deepNow {
            let note = "deep \(feedback ? "feedback" : "picture"): \(used) bytes used, top \(String(top, radix: 16)) here \(String(here, radix: 16)); "
                + Self.regions(from: here, count: 4) + "; " + Thread.callStackSymbols.prefix(60).joined(separator: " <- ")
            Self.faultNotes.withLock { $0 }?.call(note)
        }
    }

    /// One frame from the core, on its thread: unpack it and hand it on.
    private func take(_ frame: vcrp_video_frame) -> Bool {
        // Fault-finding only: a lock and, once a second, a walk of the
        // thread's memory, for every frame.
        #if DEBUG
        noteStack(feedback: false)
        #endif
        let taken = show(frame)
        let now = ContinuousClock.now
        counts.withLock {
            $0.arrived += 1
            if !taken { $0.refused += 1 }
            if let last = $0.last {
                let gap = now - last
                $0.longestGapMs = max($0.longestGapMs, Double(gap.components.seconds) * 1_000 + Double(gap.components.attoseconds) / 1e15)
            }
            $0.last = now
        }
        return taken
    }

    private func show(_ frame: vcrp_video_frame) -> Bool {
        guard let bytes = frame.bytes else { return false }
        let whole = UnsafeRawBufferPointer(start: bytes, count: frame.size)
        // The format comes from the console's codec header, or from the
        // parameter sets a keyframe carries itself.
        var described: UnsafeRawBufferPointer?
        if let header = frame.header, frame.header_size > 0 {
            described = UnsafeRawBufferPointer(start: header, count: frame.header_size)
        }
        if AnnexB.startsWithParameterSet(whole, hevc: frame.hevc) { described = whole }
        if let described {
            let made = AnnexB.format(header: described, hevc: frame.hevc)
            let isHEVC = frame.hevc
            picture.withLockUnchecked { picture in
                if let made, picture.format.map({ !CMFormatDescriptionEqual($0, otherFormatDescription: made) }) ?? true {
                    picture.format = made
                }
                picture.isHEVC = isHEVC
            }
        }
        guard let format = picture.withLockUnchecked({ $0.format }),
            let sample = AnnexB.sample(frame: whole, hevc: frame.hevc, format: format)
        else { return false }
        guard video(sample) else { return false }
        // The layer shows a frame as soon as it has decoded it.
        withCore { _ = vcrp_session_video_presented($0) }
        return true
    }

    /// Sends the controller's state. Call it whenever the state changes.
    public func send(_ state: RemotePlayControllerState) {
        var raw = state.raw
        withCore { vcrp_session_send_controller($0, &raw) }
    }

    /// Asks the console for a fresh full frame, such as after the display
    /// layer was flushed.
    public func requestKeyframe() {
        withCore { vcrp_session_request_keyframe($0) }
    }

    /// Answers `.loginPasscodeNeeded`. False when it isn't four digits.
    public func sendLoginPasscode(_ passcode: String) -> Bool {
        withCore { vcrp_session_send_login_pin($0, passcode) } ?? false
    }

    public var statistics: RemotePlayStatistics? {
        var measured = vcrp_statistics()
        guard withCore({ vcrp_session_statistics($0, &measured) }) == true else { return nil }
        return RemotePlayStatistics(
            megabitsPerSecond: measured.measured_bitrate_mbps, packetLoss: measured.packet_loss,
            roundTripMilliseconds: measured.round_trip_ms, framesReceived: measured.frames_received,
            framesLost: measured.frames_lost, jitterMilliseconds: measured.jitter_ms,
            framesRepaired: measured.frames_repaired, consoleWidth: Int(measured.console_width),
            consoleHeight: Int(measured.console_height), controllerPending: Int(measured.controller_pending))
    }

    /// Sets who is told what the console wants the controller to do: rumble,
    /// trigger effects, the light bar. Called on the session's thread.
    public func onFeedback(_ handler: (@Sendable (RemotePlayFeedback) -> Void)?) {
        let kept = handler.map(Handler.init)
        feedback.withLock { $0 = kept }
    }

    /// Goes to the console's home screen, as the PS button does.
    public func goHome() {
        withCore { vcrp_session_go_home($0) }
    }

    /// Turns the PS5's 3D audio on or off while playing.
    public func setAudio3D(_ on: Bool) {
        withCore { vcrp_session_set_audio_3d($0, on) }
    }

    /// How much sound is held before it plays, in milliseconds: 60 as a
    /// rule, more when the player holds the picture longer.
    public func setSoundReserve(milliseconds: Int) { sound.setReserve(milliseconds: milliseconds) }

    /// What the game's sound did since this was last read, for finding
    /// faults. Reading it also starts the output again if it has stopped.
    public func takeSoundCounts() -> RemotePlaySoundCounts { sound.takeCounts() }

    /// The game's loudness here, 0 to 1. It doesn't change the console's own volume.
    public func setVolume(_ volume: Float) { sound.setVolume(volume) }

    /// Opens this device's microphone to the console for party chat, or
    /// closes it. The system asks the person's leave the first time. False
    /// when the microphone or the console refused.
    @discardableResult
    public func setMicrophone(_ on: Bool) -> Bool {
        guard on else {
            microphone.stop()
            return withCore { vcrp_session_microphone_mute($0, true) } != nil
        }
        let opened = withCore { session -> Bool in
            guard vcrp_session_microphone_open(session) else { return false }
            vcrp_session_microphone_mute(session, false)
            return true
        }
        guard opened == true else { return false }
        // A piece that comes from the audio thread after the session has
        // closed is dropped: the claim is refused.
        return microphone.start { [native] samples, count in
            native.use { vcrp_session_microphone_push(OpaquePointer(bitPattern: $0), samples, count) }
        }
    }

    /// Replaces the text in the console's on-screen keyboard while it is open.
    public func typeKeyboard(_ text: String) {
        withCore { vcrp_session_keyboard_set_text($0, text) }
    }

    /// Enters the keyboard's text (`accept`) or closes the keyboard without it.
    public func finishKeyboard(accept: Bool) {
        withCore { if accept { vcrp_session_keyboard_accept($0) } else { vcrp_session_keyboard_reject($0) } }
    }

    /// Starts leaving; `.ended` follows. With `restingConsole` the console is
    /// asked to go into rest mode.
    public func leave(restingConsole: Bool = false) {
        withCore { vcrp_session_leave($0, restingConsole) }
    }

    /// Leaves if still playing, waits for the end and frees the session. Call
    /// it once, when done with the session.
    ///
    /// Safe to call while other threads are still calling into the session:
    /// it waits for calls already inside the core to return, and later ones
    /// do nothing. A second call does nothing.
    public func close() async {
        microphone.stop()
        let native = native
        let destroyed = await RemotePlay.detached {
            native.close { vcrp_session_destroy(OpaquePointer(bitPattern: $0)) }
        }
        guard destroyed else { return }
        sound.stop()
        // The reference the core's callbacks held, taken in `begin`.
        Unmanaged.passUnretained(self).release()
    }
}

extension RemotePlayFeedback {
    init?(_ feedback: vcrp_feedback) {
        switch feedback.kind {
        case VCRP_FEEDBACK_RUMBLE:
            self = .rumble(left: Float(feedback.rumble_left) / 255, right: Float(feedback.rumble_right) / 255)
        case VCRP_FEEDBACK_TRIGGERS:
            let bytes = withUnsafeBytes(of: feedback.triggers) { Array($0) }
            self = .triggers(
                left: RemotePlayTriggerEffect(mode: bytes[0], parameters: Array(bytes[1..<11])),
                right: RemotePlayTriggerEffect(mode: bytes[11], parameters: Array(bytes[12..<22])))
        case VCRP_FEEDBACK_LIGHTBAR:
            self = .lightBar(red: Float(feedback.red) / 255, green: Float(feedback.green) / 255, blue: Float(feedback.blue) / 255)
        case VCRP_FEEDBACK_PLAYER: self = .playerNumber(Int(feedback.player))
        case VCRP_FEEDBACK_HAPTICS:
            guard let samples = feedback.haptics, feedback.haptic_frames > 0 else { return nil }
            // The fine haptics come as sound for the controller's motors.
            // Apple's controllers API takes a strength, so send its loudness.
            var sums: (Float, Float) = (0, 0)
            for frame in 0..<feedback.haptic_frames {
                let left = Float(samples[frame * 2]) / 32_768
                let right = Float(samples[frame * 2 + 1]) / 32_768
                sums.0 += left * left
                sums.1 += right * right
            }
            let count = Float(feedback.haptic_frames)
            self = .haptics(left: min(1, (sums.0 / count).squareRoot() * 2), right: min(1, (sums.1 / count).squareRoot() * 2))
        case VCRP_FEEDBACK_MOTION_RESET: self = .motionReset
        default: return nil
        }
    }
}
