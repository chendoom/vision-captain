// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import AVFAudio
import Foundation
import os
import VisionHDMICore

/// What the game's sound did since it was last asked, for finding faults.
public struct RemotePlaySoundCounts: Sendable, Equatable {
    public var receivedFrames = 0
    /// Times it ran out of sound and fell silent until the reserve had filled again.
    public var dryRuns = 0
    /// Sound left out because it had fallen behind, in milliseconds.
    public var skippedMilliseconds = 0
    /// The least and most sound waiting at a read, in milliseconds: the lag
    /// the reserve added. -1 when nothing played.
    public var waitingLowMilliseconds = -1
    public var waitingHighMilliseconds = -1
    /// Gained by playing a little slow over a wait for the next packet, in milliseconds.
    public var bridgedMilliseconds = 0
    /// Times the output asked for sound.
    public var reads = 0
    /// Times the output was started again after the system stopped it, and
    /// times that was refused for coming too soon after others.
    public var restarts = 0
    public var restartsRefused = 0

    public init() {}

    public var words: String {
        let waiting = waitingLowMilliseconds < 0 ? "none played" : "\(waitingLowMilliseconds) to \(waitingHighMilliseconds) ms waiting"
        return "sound \(receivedFrames) frames, ran dry \(dryRuns) times, \(skippedMilliseconds) ms skipped, \(waiting), \(bridgedMilliseconds) ms bridged, \(reads) reads"
            + (restarts > 0 || restartsRefused > 0 ? ", output started again \(restarts) times (\(restartsRefused) refused)" : "")
    }
}

/// Plays the game's sound as it arrives. It holds a short reserve so a late
/// packet doesn't leave a gap, and lets go of the oldest sound when the
/// reserve grows, so the sound never falls behind the picture.
///
/// Stereo at 48 kHz, which is what the console sends unless surround is asked
/// for, plays through the capture viewer's own buffer (`SampleRing`), with
/// what that learnt: nothing allocated where the audio thread waits, a wait
/// a little longer than the reserve played over slowly, not heard, and sound
/// that is only delay let go a little at a time. Anything else plays through
/// `ManyChannelRing`.
///
/// The system stops an app's output when the Vision Pro is taken off or
/// something else takes the sound, and doesn't start it again by itself (found
/// with the capture card's sound, 20 Nov 2026). So it's started again when the
/// system says the interruption is over or the output changed, and when sound
/// has arrived and none was taken.
final class RemotePlaySound: @unchecked Sendable {
    /// The reserve aimed for, in milliseconds, unless set otherwise.
    static let reserveMilliseconds = 60
    static let reserveRange = 20...300
    private let reserveNow = OSAllocatedUnfairLock(initialState: RemotePlaySound.reserveMilliseconds)

    /// Two seconds of stereo: room for the reserve at its largest, with its margin.
    private let stereo: SampleRing = {
        let ring = SampleRing(capacityFrames: 96_000)
        ring.setBuffer(.manual, manualMilliseconds: RemotePlaySound.reserveMilliseconds)
        ring.setBridging(true)
        return ring
    }()
    private let many = ManyChannelRing()
    /// The shape of the sound playing now; no channels when nothing is.
    private let shape = OSAllocatedUnfairLock(initialState: (channels: 0, rate: 0.0))

    // Everything below is only touched while holding `control`.
    private let control = NSLock()
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var watchers: [NSObjectProtocol] = []
    private var restarts = RestartLimit()
    private var restartsMade = 0

    /// Sets the reserve: longer when the picture is held longer too, so the
    /// two stay together.
    func setReserve(milliseconds: Int) {
        let milliseconds = max(Self.reserveRange.lowerBound, min(Self.reserveRange.upperBound, milliseconds))
        reserveNow.withLock { $0 = milliseconds }
        stereo.setBuffer(.manual, manualMilliseconds: milliseconds)
    }

    /// True when this shape of sound plays through the capture viewer's buffer.
    static func playsThroughStereoRing(channels: Int, rate: Double) -> Bool {
        channels == SoundStreamFormat.channels && rate == SoundStreamFormat.sampleRate
    }

    /// Takes interleaved 16-bit samples from the session's thread. The output
    /// starts with the first, and starts again when the format changes.
    func write(_ samples: UnsafeBufferPointer<Int16>, channels: Int, rate: Double) {
        guard channels > 0, rate > 0, let base = samples.baseAddress, samples.count > 0 else { return }
        // Sound that arrives after the end must not start the output again.
        guard !isFinished.withLock({ $0 }) else { return }
        if shape.withLock({ $0.channels != channels || $0.rate != rate }) {
            start(channels: channels, rate: rate)
        }
        if Self.playsThroughStereoRing(channels: channels, rate: rate) {
            // The ring copies what it's given before this returns, so the
            // samples are lent, not copied twice.
            stereo.write(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: samples.count * 2, deallocator: .none))
        } else {
            many.write(samples, reserveFrames: Int(rate) * reserveNow.withLock { $0 } / 1_000)
        }
    }

    private func start(channels: Int, rate: Double) {
        control.lock()
        defer { control.unlock() }
        stopEngine()
        stereo.clear()
        many.reset(channels: channels)
        shape.withLock { $0 = (channels, rate) }
        watch()
        startEngine(channels: channels, rate: rate)
    }

    /// Holding `control`.
    private func startEngine(channels: Int, rate: Double) {
        guard source == nil, let format = Self.format(channels: channels, rate: rate) else { return }
        let source: AVAudioSourceNode
        if Self.playsThroughStereoRing(channels: channels, rate: rate) {
            let ring = stereo
            source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
                let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
                ring.read(
                    left: buffers.count > 0 ? buffers[0].mData?.assumingMemoryBound(to: Float.self) : nil,
                    right: buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil,
                    frames: Int(frameCount))
                return noErr
            }
        } else {
            let ring = many
            source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
                ring.read(into: UnsafeMutableAudioBufferListPointer(bufferList), frames: Int(frameCount))
                return noErr
            }
        }
        self.source = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        // Sound asked for in large pieces waits in the buffer for a whole
        // piece, whatever the reserve is set to.
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)
        #endif
        try? engine.start()
    }

    /// Holding `control`.
    private func stopEngine() {
        engine.stop()
        if let source {
            engine.detach(source)
            self.source = nil
        }
    }

    /// Holding `control`: listens for the system stopping or changing the output.
    private func watch() {
        guard watchers.isEmpty else { return }
        var names: [(Notification.Name, AnyObject?)] = [(.AVAudioEngineConfigurationChange, engine)]
        #if !os(macOS)
        names.append((AVAudioSession.interruptionNotification, nil))
        names.append((AVAudioSession.mediaServicesWereResetNotification, nil))
        #endif
        watchers = names.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                #if !os(macOS)
                // The start of an interruption is nothing to act on.
                if name == AVAudioSession.interruptionNotification,
                    let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                    AVAudioSession.InterruptionType(rawValue: raw) == .began
                {
                    return
                }
                #endif
                self?.revive()
            }
        }
    }

    /// Starts the output again after the system stopped it. Starting it can
    /// itself bring a change of configuration, which asks for another start,
    /// so only a few are made close together: see `RestartLimit`.
    private func revive() {
        control.lock()
        defer { control.unlock() }
        let playing = shape.withLock { $0 }
        guard playing.channels > 0 else { return }
        guard restarts.allows(now: Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000) else { return }
        restartsMade += 1
        stopEngine()
        // What waited while nothing played is only delay now.
        stereo.clear()
        many.reset(channels: playing.channels)
        startEngine(channels: playing.channels, rate: playing.rate)
    }

    /// What the sound did since the last call. Sound that arrived with none
    /// of it taken means the output has stopped, so it's started again.
    func takeCounts() -> RemotePlaySoundCounts {
        let playing = shape.withLock { $0 }
        var counts = RemotePlaySoundCounts()
        if playing.channels > 0, Self.playsThroughStereoRing(channels: playing.channels, rate: playing.rate) {
            let ring = stereo.takeCounts()
            let rate = Int(SoundStreamFormat.sampleRate)
            counts.receivedFrames = ring.received
            counts.dryRuns = ring.dry
            counts.skippedMilliseconds = ring.dropped * 1_000 / rate
            if ring.lowest >= 0 {
                counts.waitingLowMilliseconds = ring.lowest * 1_000 / rate
                counts.waitingHighMilliseconds = ring.highest * 1_000 / rate
            }
            counts.bridgedMilliseconds = ring.bridged * 1_000 / rate
            counts.reads = stereo.takeEngineCounts().reads
        } else if playing.channels > 0 {
            let ring = many.takeCounts()
            let rate = max(1, Int(playing.rate))
            counts.receivedFrames = ring.received
            counts.dryRuns = ring.dry
            counts.skippedMilliseconds = ring.skipped * 1_000 / rate
            if ring.lowest >= 0 {
                counts.waitingLowMilliseconds = ring.lowest * 1_000 / rate
                counts.waitingHighMilliseconds = ring.highest * 1_000 / rate
            }
            counts.reads = ring.reads
        }
        control.lock()
        counts.restarts = restartsMade
        restartsMade = 0
        counts.restartsRefused = restarts.takeRefused()
        control.unlock()
        if counts.receivedFrames > 0, counts.reads == 0 {
            DispatchQueue.main.async { [weak self] in self?.revive() }
        }
        return counts
    }

    /// The format for a channel count. More than two channels need a layout:
    /// the console sends 5.1 as L R C LFE Ls Rs and 7.1 with the back pair before the sides.
    static func format(channels: Int, rate: Double) -> AVAudioFormat? {
        if channels <= 2 { return AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) }
        let tag: AudioChannelLayoutTag =
            switch channels {
            case 6: kAudioChannelLayoutTag_WAVE_5_1_B
            case 8: kAudioChannelLayoutTag_WAVE_7_1
            default: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
            }
        guard let layout = AVAudioChannelLayout(layoutTag: tag) else { return nil }
        return AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
    }

    func setVolume(_ volume: Float) {
        control.lock()
        defer { control.unlock() }
        engine.mainMixerNode.outputVolume = max(0, min(1, volume))
    }

    /// Set by `stop`, which ends this sound for good: each session has its own.
    private let isFinished = OSAllocatedUnfairLock(initialState: false)

    func stop() {
        isFinished.withLock { $0 = true }
        control.lock()
        defer { control.unlock() }
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        stopEngine()
        shape.withLock { $0 = (0, 0) }
        stereo.clear()
        many.reset(channels: 0)
    }
}

/// Interleaved 16-bit sound of any number of channels, written by the
/// session's thread and read by the audio thread: surround, and anything else
/// `SampleRing` doesn't take. The room is set aside once, so nothing is
/// allocated under the lock the audio thread waits on.
///
/// Playing starts once the reserve has filled, and after running dry waits
/// for it to fill again. More than three reserves waiting has fallen behind:
/// all but one reserve is left out.
final class ManyChannelRing: @unchecked Sendable {
    private struct State {
        var channels = 0
        /// In samples. Both only ever move by whole frames.
        var read = 0
        var count = 0
        var playing = false
        var received = 0
        var dry = 0
        var skipped = 0
        var lowest = Int.max
        var highest = 0
        var reads = 0
    }

    /// In samples: two seconds of 7.1 at 48 kHz unless said otherwise.
    private let capacity: Int
    private let samples: UnsafeMutablePointer<Int16>
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(capacitySamples: Int = 48_000 * 8 * 2) {
        capacity = capacitySamples
        samples = .allocate(capacity: capacitySamples)
        samples.initialize(repeating: 0, count: capacitySamples)
    }

    deinit {
        samples.deallocate()
    }

    /// Empties it, for sound of this many channels from now on.
    func reset(channels: Int) {
        state.withLock { state in
            state = State()
            state.channels = channels
        }
    }

    func write(_ incoming: UnsafeBufferPointer<Int16>, reserveFrames: Int) {
        let capacity = capacity
        let samples = samples
        state.withLockUnchecked { state in
            let channels = state.channels
            guard channels > 0, var from = incoming.baseAddress else { return }
            var left = incoming.count - incoming.count % channels
            state.received += left / channels
            // More than there's room for at once: only its newest part can stay.
            let room = capacity - capacity % channels
            if left > room {
                state.skipped += (left - room) / channels
                from += left - room
                left = room
            }
            // No room: the oldest go, in whole frames.
            if state.count + left > room {
                let drop = state.count + left - room
                state.read = (state.read + drop) % capacity
                state.count -= drop
                state.skipped += drop / channels
            }
            let at = (state.read + state.count) % capacity
            let first = min(left, capacity - at)
            (samples + at).update(from: from, count: first)
            samples.update(from: from + first, count: left - first)
            state.count += left
            let reserve = max(1, reserveFrames) * channels
            if state.count > reserve * 3 {
                // Fell behind: jump to one reserve from the newest.
                let drop = state.count - reserve
                state.read = (state.read + drop) % capacity
                state.count -= drop
                state.skipped += drop / channels
            }
            if !state.playing, state.count >= reserve { state.playing = true }
        }
    }

    /// Fills each channel's buffer with what's there, or silence until the
    /// reserve has filled. For the audio thread.
    func read(into buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        let capacity = capacity
        let samples = samples
        state.withLockUnchecked { state in
            let channels = state.channels
            state.reads += 1
            let waiting = channels > 0 ? state.count / channels : 0
            if state.playing {
                state.lowest = min(state.lowest, waiting)
                state.highest = max(state.highest, waiting)
                if waiting < frames {
                    // Ran dry: silence until the reserve has filled again.
                    state.playing = false
                    state.dry += 1
                }
            }
            let playing = state.playing
            for channel in 0..<buffers.count {
                guard let out = buffers[channel].mData?.assumingMemoryBound(to: Float.self) else { continue }
                if playing, channel < channels {
                    for frame in 0..<frames {
                        out[frame] = Float(samples[(state.read + frame * channels + channel) % capacity]) / 32_768
                    }
                } else {
                    out.update(repeating: 0, count: frames)
                }
            }
            if playing {
                state.read = (state.read + frames * channels) % capacity
                state.count -= frames * channels
            }
        }
    }

    /// The frames waiting to be played now.
    var waitingFrames: Int {
        state.withLock { $0.channels > 0 ? $0.count / $0.channels : 0 }
    }

    /// Since the last call: frames received, times it ran dry, frames left
    /// out, the fewest and most frames waiting at a read while playing (-1
    /// when nothing played), and the output's reads.
    func takeCounts() -> (received: Int, dry: Int, skipped: Int, lowest: Int, highest: Int, reads: Int) {
        state.withLock { state in
            defer {
                state.received = 0
                state.dry = 0
                state.skipped = 0
                state.lowest = Int.max
                state.highest = 0
                state.reads = 0
            }
            return (state.received, state.dry, state.skipped, state.lowest == Int.max ? -1 : state.lowest, state.highest, state.reads)
        }
    }
}
