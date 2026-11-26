// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Accelerate
import CoreAudioTypes
import Foundation
import os

/// Ways to play the Mac's sound in the capture viewer, to compare by ear from
/// its Logs in a debug build (decided 19 Nov 2026). The defaults are what ships.
public struct SoundLab: Codable, Equatable, Sendable {
    public enum Buffer: String, Codable, CaseIterable, Sendable {
        /// Starts at 80 ms, the least Wi-Fi's bursts of about 100 ms allow:
        /// closest to the picture, and the first to break up in a stall.
        case short
        /// Starts at 80 ms and grows 60 ms each time it runs dry, up to 500 ms,
        /// then shrinks 20 ms after each 30 s without running dry.
        case steady
        /// Holds 300 ms: rides out most stalls, furthest behind the picture.
        case long
        /// Measures how unevenly the sound arrives and holds only what that
        /// needs, plus a margin: see `SampleRing`'s automatic buffer.
        case auto
        /// Holds `manualMilliseconds`, to find by hand how little is enough.
        case manual
    }

    public enum Placement: String, Codable, CaseIterable, Sendable {
        /// Head-tracked, front-focused, anchored to the viewer's window.
        case window
        /// Wherever visionOS puts an app's sound.
        case automatic
        /// Anchored to the person's front, which they can move.
        case front
        /// Two RealityKit sources at the picture's left and right edges.
        case speakers
    }

    public var buffer = Buffer.short
    public var placement = Placement.window
    /// The manual buffer's size. Optional so setups saved before it still load.
    public var manualMilliseconds: Int?

    public static let manualRange = 10...300
    public static let manualStart = 80
    /// What Short holds when the sound comes without resends. Its copies mend
    /// gaps of up to 21 ms, and 40 ms waits those out: five rounds with no
    /// breaks and the sound 3 to 7 ms after the picture (chosen 20
    /// Nov 2026). On the connection that resends, Short stays at 80 ms.
    public static let withoutResendsMilliseconds = 40

    public init() {}

    /// The buffer to play with, given how the sound comes.
    public func playing(withoutResends: Bool) -> (buffer: Buffer, milliseconds: Int) {
        if buffer == .short, withoutResends { return (.manual, Self.withoutResendsMilliseconds) }
        return (buffer, manualMilliseconds ?? Self.manualStart)
    }
}

/// How much sound the buffer holds, in frames at 48 kHz.
public struct BufferSizes: Equatable, Sendable {
    /// Playing starts, and starts again after running dry, once this much has come.
    public var start: Int
    /// After late sound is dropped, this much is left.
    public var keep: Int
    /// More than this waiting is dropped back to `keep`.
    public var most: Int
    /// More than this waiting at the least over two seconds is only delay, and
    /// is dropped back to `start`.
    public var late: Int

    public init(start: Int) {
        self.start = start
        keep = start + 960
        most = max(19_200, start * 4)
        late = start + Self.lateMargin
    }

    /// What may wait beyond the start size for two seconds before it's dropped,
    /// 10 ms: the ripple of sound coming and going in pieces. It was the start
    /// size again, so a 40 ms buffer rested at up to 80 ms and the sync test's
    /// played line hardly followed the setting (measured 20 Nov 2026).
    public static let lateMargin = 480

    /// 80 ms, keeping 100 ms, dropping past 400 ms.
    public static let short = BufferSizes(start: 3_840)
    /// 300 ms.
    public static let long = BufferSizes(start: 14_400)
    public static let steadyStep = 2_880
    public static let steadyMost = 24_000
    public static let steadyShrink = 960
    /// The automatic buffer looks at each 10 s of playing, remembers the last
    /// 5 minutes of them, and keeps 30 ms more than the worst needed.
    public static let autoPeriodFrames = 480_000
    public static let autoPeriods = 30
    public static let autoMargin = 1_440
    public static let autoLeast = 480
    /// It holds this much more straight after running dry, 40 ms.
    public static let autoStepAfterDry = 1_920
    /// The steady buffer drops what waits beyond its start size by more than this, 40 ms.
    public static let steadyLateMargin = 1_920
    public static let steadyCalmFrames = 1_440_000

    public var milliseconds: Int { start * 1_000 / Int(SoundStreamFormat.sampleRate) }
}

/// Interleaved 16-bit stereo frames, written by the network and read by the
/// audio thread: both channels at once, or one at a time for the viewer's two
/// speakers.
///
/// The audio thread waits on the same lock as the network, so nothing under it
/// allocates, and samples move a run at a time, not one by one.
public final class SampleRing: @unchecked Sendable {
    private struct State {
        /// In samples. Both only ever move by whole frames, so a frame never
        /// straddles the end of the ring.
        var readIndex = 0
        var count = 0
        var playing = false
        var pendingByte: UInt8?
        /// The first sample of a frame whose second hasn't come yet.
        var pendingSample: Int16?
        var dryRuns = 0
        var droppedFrames = 0
        var receivedFrames = 0
        var lowestFrames = Int.max
        var highestFrames = 0
        /// Frames played, and the fewest waiting, since the last look for lateness.
        var windowFrames = 0
        var windowLowestFrames = Int.max
        var sizes = BufferSizes.short
        /// True for the steady buffer, which grows when it runs dry.
        var grows = false
        /// Frames played since it last ran dry, for the steady buffer to shrink.
        var calmFrames = 0
        /// Soft gaps: the sound fades out as it runs dry and in as it starts
        /// again, rather than cutting, and how much of the fade in is left.
        var softGaps = false
        var fadeInLeft = 0
        /// The automatic buffer: in each period, the fewest and most waiting at
        /// a read and whether it ran dry; and the swing between fewest and most
        /// in each of the last `autoPeriods`, which is how much buffer the
        /// uneven arrival really used.
        /// Gentle catch-up: sound that is only delay is played through a little
        /// fast instead of skipped. What's still to catch up, in frames, and
        /// what has been since the last look.
        var gentle = false
        var debt = 0
        var caughtUpFrames = 0
        /// Bridging: as it runs low the sound is played a little slow, so a
        /// short wait for the next piece is covered instead of heard. Frames
        /// gained that way since the last look.
        var bridges = false
        var bridgedFrames = 0
        var auto = false
        var periodFrames = 0
        var periodLow = Int.max
        var periodHigh = 0
        var periodRanDry = false
        var swings = [Int](repeating: 0, count: BufferSizes.autoPeriods)
        var swingIndex = 0
        /// The render cycle `held` was pulled for, and which channels have taken theirs.
        var heldTime = -1.0
        var heldFrames = 0
        /// A bit per channel. Nothing that allocates runs on the audio thread.
        var heldTaken: UInt8 = 0b11
        /// Speaker reads, and the pulls they made, since the last look; the
        /// frames those pulls took and the largest one asked for.
        var speakerReads = 0
        var speakerPulls = 0
        var speakerFrames = 0
        var speakerLargestAsk = 0
        /// The engine's reads since the last `takeEngineCounts`, and the most
        /// frames it asked for at once.
        var engineReads = 0
        var engineLargestAsk = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// The ring's size in samples, a whole number of frames.
    private let capacity: Int
    /// The ring. Only touched under the lock.
    private let samples: UnsafeMutablePointer<Int16>
    /// One render cycle's frames, a channel each, pulled by whichever speaker
    /// asks first and handed to the other at the same sample time, so the two
    /// stay in step. Only touched under the lock.
    private let held: [UnsafeMutablePointer<Float>]
    /// Room for one read's frames and the few more a catch-up takes, a channel
    /// each. Only touched under the lock.
    private let scratch: [UnsafeMutablePointer<Float>]
    /// While catching up, one frame more in every this many: half a percent
    /// fast, about a twelfth of a semitone.
    public static let catchUpEvery = 200
    /// Two seconds of playing, over which the least waiting decides lateness.
    public static let lateWindowFrames = 96_000
    /// A soft gap's fade, 5 ms each way: long enough not to click.
    public static let fadeFrames = 240
    public static let mostRenderFrames = 8_192

    public init(capacityFrames: Int) {
        capacity = capacityFrames * SoundStreamFormat.channels
        samples = .allocate(capacity: capacity)
        samples.initialize(repeating: 0, count: capacity)
        scratch = (0..<SoundStreamFormat.channels).map { _ in
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: Self.mostRenderFrames * 2)
            buffer.initialize(repeating: 0, count: Self.mostRenderFrames * 2)
            return buffer
        }
        held = (0..<SoundStreamFormat.channels).map { _ in
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: Self.mostRenderFrames)
            buffer.initialize(repeating: 0, count: Self.mostRenderFrames)
            return buffer
        }
    }

    deinit {
        scratch.forEach { $0.deallocate() }
        samples.deallocate()
        held.forEach { $0.deallocate() }
    }

    /// Soft gaps on or off: see `fadeFrames`.
    public func setSoftGaps(_ on: Bool) {
        state.withLock { state in
            state.softGaps = on
            state.fadeInLeft = 0
        }
    }

    /// Bridging on or off. With less than half the buffer left, which only
    /// happens when the next piece is late, it plays an eighth slow, and with
    /// less than a quarter left, a quarter slow: at 40 ms that covers a wait
    /// about 6 ms longer than the buffer, where it would have run dry. What
    /// was gained is then played through a little fast, as the gentle
    /// catch-up does. Voice apps hide late sound the same way (chosen
    /// over a longer buffer, 21 Nov 2026).
    public func setBridging(_ on: Bool) {
        state.withLock { $0.bridges = on }
    }

    /// Gentle catch-up on or off: see `catchUpEvery`.
    public func setGentleCatchUp(_ on: Bool) {
        state.withLock { state in
            state.gentle = on
            state.debt = 0
        }
    }

    /// The manual buffer holds `manualMilliseconds`; the others ignore it.
    public func setBuffer(_ buffer: SoundLab.Buffer, manualMilliseconds: Int = SoundLab.manualStart) {
        state.withLock { state in
            switch buffer {
            case .long: state.sizes = .long
            case .manual:
                let milliseconds = min(max(manualMilliseconds, SoundLab.manualRange.lowerBound), SoundLab.manualRange.upperBound)
                state.sizes = BufferSizes(start: milliseconds * Int(SoundStreamFormat.sampleRate) / 1_000)
            case .short, .steady, .auto: state.sizes = .short
            }
            state.grows = buffer == .steady
            state.calmFrames = 0
            state.auto = buffer == .auto
            state.periodFrames = 0
            state.periodLow = Int.max
            state.periodHigh = 0
            state.periodRanDry = false
            for index in 0..<BufferSizes.autoPeriods { state.swings[index] = 0 }
        }
    }

    /// Adds little-endian 16-bit samples, however the network cut them up.
    public func write(_ pcm: Data) {
        let channels = SoundStreamFormat.channels
        let capacity = capacity
        let samples = samples
        pcm.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard var bytes = raw.baseAddress, raw.count > 0 else { return }
            var left = raw.count
            state.withLockUnchecked { state in
                // A sample cut in two by the network: its first byte came last time.
                if let low = state.pendingByte {
                    let sample = Int16(bitPattern: UInt16(low) | UInt16(bytes.load(as: UInt8.self)) << 8)
                    state.pendingByte = nil
                    bytes += 1
                    left -= 1
                    Self.add(sample, to: &state, samples: samples, capacity: capacity)
                }
                // A frame cut in two: its second sample is the first here.
                if state.pendingSample != nil, left >= 2 {
                    Self.add(bytes.loadUnaligned(as: Int16.self).littleEndian, to: &state, samples: samples, capacity: capacity)
                    bytes += 2
                    left -= 2
                }
                var frames = left / (2 * channels)
                // More than the whole ring at once: only its newest part can stay.
                if frames * channels > capacity {
                    let skip = frames - capacity / channels
                    bytes += skip * 2 * channels
                    left -= skip * 2 * channels
                    state.droppedFrames += skip
                    state.receivedFrames += skip
                    frames -= skip
                }
                let incoming = frames * channels
                // No room: the oldest go, in whole frames.
                if state.count + incoming > capacity {
                    let drop = state.count + incoming - capacity
                    state.readIndex = (state.readIndex + drop) % capacity
                    state.count -= drop
                    state.droppedFrames += drop / channels
                }
                // Apple's processors are little-endian, as the stream is, so the bytes are the samples.
                let writeIndex = (state.readIndex + state.count) % capacity
                let first = min(incoming, capacity - writeIndex)
                UnsafeMutableRawPointer(samples + writeIndex).copyMemory(from: bytes, byteCount: first * 2)
                UnsafeMutableRawPointer(samples).copyMemory(from: bytes + first * 2, byteCount: (incoming - first) * 2)
                state.count += incoming
                state.receivedFrames += frames
                bytes += incoming * 2
                left -= incoming * 2
                // What's left is less than a frame: kept for next time.
                if left >= 2 {
                    Self.add(bytes.loadUnaligned(as: Int16.self).littleEndian, to: &state, samples: samples, capacity: capacity)
                    bytes += 2
                    left -= 2
                }
                if left == 1 { state.pendingByte = bytes.load(as: UInt8.self) }
                state.highestFrames = max(state.highestFrames, state.count / channels)
                // Too far behind: drop the oldest.
                if state.count > state.sizes.most * channels {
                    let drop = state.count - state.sizes.keep * channels
                    state.readIndex = (state.readIndex + drop) % capacity
                    state.count -= drop
                    state.droppedFrames += drop / channels
                    state.debt = max(0, state.debt - drop / channels)
                }
            }
        }
    }

    /// One sample that came apart from the rest of its frame: held until its
    /// frame is whole, then added, so the ring only holds whole frames.
    private static func add(_ sample: Int16, to state: inout State, samples: UnsafeMutablePointer<Int16>, capacity: Int) {
        guard let first = state.pendingSample else {
            state.pendingSample = sample
            return
        }
        state.pendingSample = nil
        let channels = SoundStreamFormat.channels
        if state.count + channels > capacity {
            state.readIndex = (state.readIndex + channels) % capacity
            state.count -= channels
            state.droppedFrames += 1
        }
        let writeIndex = (state.readIndex + state.count) % capacity
        samples[writeIndex] = first
        samples[writeIndex + 1] = sample
        state.count += channels
        state.receivedFrames += 1
    }

    /// Fills both channels with what's there, or silence until enough has come.
    /// For the audio thread: the pointers are only used inside.
    public func read(left: UnsafeMutablePointer<Float>?, right: UnsafeMutablePointer<Float>?, frames: Int) {
        let capacity = capacity
        let samples = samples
        let scratch = scratch
        state.withLockUnchecked { state in
            state.engineReads += 1
            state.engineLargestAsk = max(state.engineLargestAsk, frames)
            Self.pull(&state, frames: frames, samples: samples, capacity: capacity, scratch: scratch, left: left, right: right)
        }
    }

    /// The engine's reads since the last call and the most frames one asked
    /// for. Sound asked for in large pieces has to wait in the ring for a whole
    /// piece, whatever the buffer is set to.
    public func takeEngineCounts() -> (reads: Int, largestAsk: Int) {
        state.withLock { state in
            defer {
                state.engineReads = 0
                state.engineLargestAsk = 0
            }
            return (state.engineReads, state.engineLargestAsk)
        }
    }

    /// One channel of the cycle at `sampleTime`, for one of the viewer's
    /// speakers. The first to ask in a cycle pulls both channels; the other gets
    /// its own from the same frames.
    public func read(channel: Int, sampleTime: Double, into output: UnsafeMutablePointer<Float>, frames: Int) {
        let capacity = capacity
        let samples = samples
        let held = held
        let scratch = scratch
        let count = min(frames, Self.mostRenderFrames)
        state.withLockUnchecked { state in
            let bit = UInt8(1) << UInt8(channel)
            if state.heldTime != sampleTime || state.heldFrames != count || state.heldTaken & bit != 0 {
                Self.pull(&state, frames: count, samples: samples, capacity: capacity, scratch: scratch, left: held[0], right: held[1])
                state.heldTime = sampleTime
                state.heldFrames = count
                state.heldTaken = 0
                state.speakerPulls += 1
                state.speakerFrames += count
                state.speakerLargestAsk = max(state.speakerLargestAsk, count)
            }
            state.speakerReads += 1
            output.update(from: held[channel], count: count)
            state.heldTaken |= bit
        }
        if frames > count { (output + count).update(repeating: 0, count: frames - count) }
    }

    /// The automatic buffer, at each read while playing. The swing between the
    /// fewest and most waiting over a period is the buffer the uneven arrival
    /// used; the fewest is what was never needed. At each period's end it holds
    /// the worst swing of the last 5 minutes plus a margin, and lets go of what
    /// waits beyond that, so it settles as close to the picture as the network
    /// has allowed without having to run dry to find out.
    private static func adjust(_ state: inout State, waiting: Int, frames: Int, capacity: Int) {
        state.periodLow = min(state.periodLow, waiting)
        state.periodHigh = max(state.periodHigh, waiting)
        state.periodFrames += frames
        guard state.periodFrames >= BufferSizes.autoPeriodFrames else { return }
        var swing = state.periodHigh - state.periodLow
        // Running dry says it needed more than it had, by an unknown amount.
        if state.periodRanDry { swing = max(swing, state.sizes.start) }
        state.swings[state.swingIndex] = swing
        state.swingIndex = (state.swingIndex + 1) % BufferSizes.autoPeriods
        var need = 0
        for index in 0..<BufferSizes.autoPeriods { need = max(need, state.swings[index]) }
        let start = min(BufferSizes.steadyMost, max(BufferSizes.autoLeast, need + BufferSizes.autoMargin))
        state.sizes = BufferSizes(start: start)
        // With the worst swing, the fewest waiting would still be the margin.
        let spare = state.periodLow - BufferSizes.autoMargin - (need - swing)
        if spare >= BufferSizes.autoLeast, !state.periodRanDry {
            shed(&state, frames: min(spare, waiting), capacity: capacity)
        }
        state.periodFrames = 0
        state.periodLow = Int.max
        state.periodHigh = 0
        state.periodRanDry = false
    }

    /// Lets go of sound that is only delay: skipped at once, or with gentle
    /// catch-up, owed, and played through a little fast from here on.
    private static func shed(_ state: inout State, frames: Int, capacity: Int) {
        guard frames > 0 else { return }
        if state.gentle {
            state.debt += frames
            return
        }
        let drop = frames * SoundStreamFormat.channels
        state.readIndex = (state.readIndex + drop) % capacity
        state.count -= drop
        state.droppedFrames += frames
    }

    /// Takes `frames` from the ring into `left` and `right`, with silence for
    /// what isn't there, or for all of it until enough has come. Under the lock.
    private static func pull(_ state: inout State, frames: Int, samples: UnsafeMutablePointer<Int16>, capacity: Int, scratch: [UnsafeMutablePointer<Float>], left: UnsafeMutablePointer<Float>?, right: UnsafeMutablePointer<Float>?) {
        let channels = SoundStreamFormat.channels
        if !state.playing, state.count >= state.sizes.start * channels {
            state.playing = true
            state.fadeInLeft = state.softGaps ? fadeFrames : 0
            state.windowFrames = 0
            state.windowLowestFrames = Int.max
        }
        var taken = 0
        if state.playing {
            let waiting = state.count / channels
            state.lowestFrames = min(state.lowestFrames, waiting)
            // What's owed to a catch-up is already as good as gone.
            let counted = max(0, waiting - state.debt)
            state.windowLowestFrames = min(state.windowLowestFrames, counted)
            state.windowFrames += frames
            if state.auto {
                adjust(&state, waiting: counted, frames: frames, capacity: capacity)
            } else if state.windowFrames >= lateWindowFrames {
                // Never fewer waiting than this for two seconds: that much is only delay.
                // The steady buffer's start size moves, so it trims to a margin
                // above it. Twice the start would leave what it grew by waiting
                // long after it shrank, then drop it all at once.
                let late = state.grows ? state.sizes.start + BufferSizes.steadyLateMargin : state.sizes.late
                if state.windowLowestFrames > late {
                    shed(&state, frames: state.windowLowestFrames - state.sizes.start, capacity: capacity)
                }
                state.windowFrames = 0
                state.windowLowestFrames = Int.max
            }
            // The steady buffer gives back a little after each calm spell.
            if state.grows {
                state.calmFrames += frames
                if state.calmFrames >= BufferSizes.steadyCalmFrames {
                    state.calmFrames = 0
                    if state.sizes.start > BufferSizes.short.start {
                        state.sizes = BufferSizes(start: max(BufferSizes.short.start, state.sizes.start - BufferSizes.steadyShrink))
                    }
                }
            }
            let available = state.count / channels
            taken = min(frames, available)
            // Catching up: a few more frames than are asked for, squeezed into
            // the same time. Only when there's a whole read and more to spare.
            var extra = 0
            // Bridging: fewer frames than are asked for, spread over the same
            // time. One frame past them is read for the last to lean on.
            var fewer = 0
            if state.bridges, frames >= 64, frames <= mostRenderFrames, available < state.sizes.start / 2 {
                let slow = available < state.sizes.start / 4 ? frames / 4 : frames / 8
                // All that was asked for comes out, from fewer than that going in.
                if available > frames - slow {
                    fewer = slow
                    taken = frames
                }
            }
            if fewer == 0, state.debt > 0, frames >= 64, frames <= mostRenderFrames {
                extra = min(state.debt, max(1, frames / catchUpEvery), available - frames)
                if extra < 0 { extra = 0 }
            }
            let consumed = taken + extra - fewer
            let resampled = extra > 0 || fewer > 0
            let lookedAt = consumed + (fewer > 0 ? 1 : 0)
            // Up to the ring's end, then from its start.
            let first = min(lookedAt, (capacity - state.readIndex) / channels)
            var scale: Float = 1 / 32_768
            let from = state.readIndex
            // No array of the two: nothing here may allocate.
            func fill(_ output: UnsafeMutablePointer<Float>?, channel: Int) {
                guard let output else { return }
                let whole = resampled ? scratch[channel] : output
                vDSP_vflt16(samples + from + channel, channels, whole, 1, vDSP_Length(first))
                vDSP_vflt16(samples + channel, channels, whole + first, 1, vDSP_Length(lookedAt - first))
                vDSP_vsmul(whole, 1, &scale, whole, 1, vDSP_Length(lookedAt))
                guard resampled else { return }
                // Each output frame from between the two input frames it falls on.
                let step = Float(consumed) / Float(taken)
                for frame in 0..<taken {
                    let place = Float(frame) * step
                    let index = Int(place)
                    let part = place - Float(index)
                    output[frame] = whole[index] + (whole[index + 1] - whole[index]) * part
                }
            }
            fill(left, channel: 0)
            fill(right, channel: 1)
            state.debt -= extra
            state.caughtUpFrames += extra
            // What bridging gained is delay now, to be caught up once sound is back.
            state.debt += fewer
            state.bridgedFrames += fewer
            // Each channel gets the same ramp, from `start` by `step` a frame.
            func ramp(_ output: UnsafeMutablePointer<Float>?, from start: Float, step: Float, count: Int) {
                guard let output else { return }
                var start = start
                var step = step
                vDSP_vrampmul(output, 1, &start, &step, output, 1, vDSP_Length(count))
            }
            if state.fadeInLeft > 0, taken > 0 {
                let count = min(state.fadeInLeft, taken)
                let start = Float(fadeFrames - state.fadeInLeft) / Float(fadeFrames)
                ramp(left, from: start, step: 1 / Float(fadeFrames), count: count)
                ramp(right, from: start, step: 1 / Float(fadeFrames), count: count)
                state.fadeInLeft -= count
            }
            // Soft gaps stop a moment early: with less than a fade's worth left
            // after this, the next read would cut short or find nothing, so the
            // fade is here, and what's left waits for the fresh start.
            let stopsEarly = state.softGaps && taken > 0 && available - consumed < fadeFrames
            if stopsEarly {
                let count = min(fadeFrames, taken)
                ramp(left.map { $0 + taken - count }, from: 1, step: -1 / Float(count), count: count)
                ramp(right.map { $0 + taken - count }, from: 1, step: -1 / Float(count), count: count)
            }
            state.readIndex = (state.readIndex + consumed * channels) % capacity
            state.count -= consumed * channels
            if taken < frames || stopsEarly {
                // Ran dry: wait for a fresh start rather than crackle. The
                // steady buffer waits for a little more each time.
                state.playing = false
                state.dryRuns += 1
                state.debt = 0
                if state.auto {
                    // More straight away, and the period knows it wasn't enough.
                    state.periodRanDry = true
                    state.sizes = BufferSizes(start: min(BufferSizes.steadyMost, state.sizes.start + BufferSizes.autoStepAfterDry))
                }
                if state.grows {
                    state.calmFrames = 0
                    state.sizes = BufferSizes(start: min(BufferSizes.steadyMost, state.sizes.start + BufferSizes.steadyStep))
                }
            }
        }
        if taken < frames {
            left.map { ($0 + taken).update(repeating: 0, count: frames - taken) }
            right.map { ($0 + taken).update(repeating: 0, count: frames - taken) }
        }
    }

    /// The frames waiting to be played now: how long a frame written now
    /// waits, at the stream's rate.
    public var waitingFrames: Int {
        state.withLock { $0.count / SoundStreamFormat.channels }
    }

    /// Since the last call: frames received, times it ran dry, frames dropped for
    /// being late, the fewest and most frames waiting while playing, and the
    /// buffer's sizes now.
    public func takeCounts() -> (received: Int, dry: Int, dropped: Int, lowest: Int, highest: Int, holding: BufferSizes, caughtUp: Int, bridged: Int) {
        state.withLock { state in
            defer {
                state.dryRuns = 0
                state.droppedFrames = 0
                state.receivedFrames = 0
                state.lowestFrames = Int.max
                state.highestFrames = 0
                state.caughtUpFrames = 0
                state.bridgedFrames = 0
            }
            return (state.receivedFrames, state.dryRuns, state.droppedFrames, state.lowestFrames == Int.max ? -1 : state.lowestFrames, state.highestFrames, state.sizes, state.caughtUpFrames, state.bridgedFrames)
        }
    }

    /// Speaker reads and pulls since the last call. Two reads a pull is in step.
    public func takeSpeakerCounts() -> (reads: Int, pulls: Int, frames: Int, largestAsk: Int) {
        state.withLock { state in
            defer {
                state.speakerReads = 0
                state.speakerPulls = 0
                state.speakerFrames = 0
                state.speakerLargestAsk = 0
            }
            return (state.speakerReads, state.speakerPulls, state.speakerFrames, state.speakerLargestAsk)
        }
    }

    public func clear() {
        state.withLock { state in
            state.readIndex = 0
            state.count = 0
            state.playing = false
            state.pendingByte = nil
            state.pendingSample = nil
            state.debt = 0
        }
    }
}
