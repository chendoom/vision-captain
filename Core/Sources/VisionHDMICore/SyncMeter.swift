// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreVideo
import Foundation
import os

/// The sync test video, in a cycle of 35 beats: 5 black and silent, then 30
/// of one unbroken tone. A beat is a second: 60 frames at a round 60 a second,
/// which is what a PS5 sends. Made at 59.94 to cure the graph's hills, the
/// flash instead drifted a millisecond a beat and leapt back a frame every 14
/// or so: the PS5's 60 is a true 60 (20 Nov 2026). Once a beat the tone steps
/// up an octave for a tenth
/// of a second, as four white circles flash in the picture's corners: how far
/// the step is from the flash is the sync, and the tone itself shows every
/// break in the sound, which separate beeps mostly miss. One sound for both,
/// and circles for a full-screen flash, which was hard on the eye (decided 20
/// Nov 2026). `SyncTestVideo` makes it for a console to play; the finders here
/// spot the two as they come out of a capture device, and `SyncMeter` says how
/// far apart they came.
public enum SyncPattern {
    /// A beat: 60 frames of picture, and this many of sound.
    public static let beatFrames = 48_000
    public static let periodSeconds = Double(beatFrames) / 48_000
    public static let silenceSeconds = 5
    public static let toneSeconds = 30
    public static var cycleSeconds: Int { silenceSeconds + toneSeconds }

    public enum Part: Sendable { case silence, tone }

    /// Which part of the cycle a beat of the video is in.
    public static func part(second: Int) -> Part {
        second % cycleSeconds < silenceSeconds ? .silence : .tone
    }
    public static let flashSeconds = 0.1
    /// The tone, and what it steps up to at each beat.
    public static let toneHertz = 500.0
    public static let stepHertz = 1_000.0
    /// The tone's peak, about 12 dB under full: half a minute of it is a lot.
    public static let tonePeak = 8_200.0
    /// The pitch slides between the two over a millisecond, so the wave never
    /// bends sharply enough to be taken for a jump in the sound.
    static let slideFrames = 48
    /// Frames at the higher pitch between the slides. With the slides that is
    /// a tenth of a second, and a length that brings the wave round to its
    /// start exactly as each beat ends, so every beat starts alike.
    static let stepFrames = 4_752

    /// The tone `frame` frames into a beat of it, from -1 to 1. Its step up
    /// starts at frame 0.
    public static func wave(frame: Int) -> Double {
        let rate = SoundStreamFormat.sampleRate
        let low = 2 * Double.pi * toneHertz / rate
        let high = 2 * Double.pi * stepHertz / rate
        let bend = (high - low) / Double(2 * slideFrames)
        let slide = Double(slideFrames)
        let n = Double(frame % beatFrames)
        let upEnd = low * slide + bend * slide * slide
        let stepEnd = upEnd + high * Double(stepFrames)
        let downEnd = stepEnd + high * slide - bend * slide * slide
        let phase: Double
        if n < slide {
            phase = low * n + bend * n * n
        } else if n < slide + Double(stepFrames) {
            phase = upEnd + high * (n - slide)
        } else if n < 2 * slide + Double(stepFrames) {
            let m = n - slide - Double(stepFrames)
            phase = stepEnd + high * m - bend * m * m
        } else {
            phase = downEnd + low * (n - 2 * slide - Double(stepFrames))
        }
        return sin(phase)
    }

    /// A step counts only in sound at least this loud, and at least a third as
    /// loud as the loudest of the last two seconds: a PS5 plays the video's
    /// sound about 22 dB down (measured 20 Nov 2026), and this is still far
    /// above a capture device's digital silence.
    static let leastLoud = 300
    /// The wave crosses zero every 48 frames at the tone's pitch and every 24
    /// at the step's. A step is found after this many crossings in a row at
    /// the tone's spacing.
    static let crossingsBefore = 20
    static let toneCrossing = 40...56
    static let stepCrossing = 18...30
    /// A flash starts at the first frame this bright after one this dark, 0 to 255.
    static let bright = 128
    static let dark = 64
    /// A step and a flash further apart than this aren't the same beat.
    static let mostApartSeconds = 0.45

    /// The flash's four circles, as shares of the picture's height: how big
    /// each is, and how far its middle is from the two edges of its corner.
    public static let circleRadius = 0.11
    public static let circleInset = 0.16
    /// Brightness is read this far either side of each circle's middle, well
    /// inside it, so a picture shrunk a little by the console still measures.
    static let circleRead = 0.045

    /// How bright a frame is where the flash's circles are, 0 to 255, from a
    /// grid of points in each corner. Nil for a pixel format this can't read.
    public static func brightness(of image: CVPixelBuffer) -> Int? {
        let format = CVPixelBufferGetPixelFormatType(image)
        // Where a pixel's brightness is: its plane, its byte in the pixel, and
        // the bytes a pixel takes.
        let place: (planar: Bool, offset: Int, step: Int)
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_420YpCbCr8Planar, kCVPixelFormatType_420YpCbCr8PlanarFullRange:
            place = (true, 0, 1)
        case kCVPixelFormatType_422YpCbCr8:
            place = (false, 1, 2)
        case kCVPixelFormatType_422YpCbCr8_yuvs:
            place = (false, 0, 2)
        case kCVPixelFormatType_32BGRA:
            // Green stands in for brightness.
            place = (false, 1, 4)
        default:
            return nil
        }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let base = place.planar ? CVPixelBufferGetBaseAddressOfPlane(image, 0) : CVPixelBufferGetBaseAddress(image)
        guard let base else { return nil }
        let width = place.planar ? CVPixelBufferGetWidthOfPlane(image, 0) : CVPixelBufferGetWidth(image)
        let height = place.planar ? CVPixelBufferGetHeightOfPlane(image, 0) : CVPixelBufferGetHeight(image)
        let rowBytes = place.planar ? CVPixelBufferGetBytesPerRowOfPlane(image, 0) : CVPixelBufferGetBytesPerRow(image)
        guard width >= 64, height >= 64 else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        // A grid of 16 points in the middle of each corner's circle.
        let inset = circleInset * Double(height)
        let read = circleRead * Double(height)
        for corner in 0..<4 {
            let middleX = corner % 2 == 0 ? inset : Double(width) - inset
            let middleY = corner < 2 ? inset : Double(height) - inset
            for rowStep in 0..<4 {
                let row = min(height - 1, max(0, Int(middleY + read * (Double(rowStep) / 1.5 - 1))))
                for columnStep in 0..<4 {
                    let column = min(width - 1, max(0, Int(middleX + read * (Double(columnStep) / 1.5 - 1))))
                    sum += Int(bytes[row * rowBytes + column * place.step + place.offset])
                }
            }
        }
        return sum / 64
    }
}

/// Finds where the tone steps up at each beat, in a stream of
/// `SoundStreamFormat` sound, by how far apart the wave crosses zero: a
/// crossing spaced as the step's, straight after a run spaced as the tone's.
/// Called a beep since the first video had separate beeps.
public struct BeepFinder: Sendable {
    /// The loudest sample in this second and in the one before.
    private var loudestNow = 0
    private var loudestBefore = 0
    private var framesThisSecond = 0
    /// Bytes of a frame the last chunk ended part way through.
    private var carry: [UInt8] = []
    /// Frames taken so far, over every chunk.
    private var position = 0
    /// Which side of zero the wave is on, and since which frame, and the
    /// loudest it has been there.
    private var side = 0
    private var sideSince = 0
    private var sidePeak = 0
    /// Crossings in a row spaced as the tone's.
    private var toneRun = 0
    /// Where a step may have started: it has, if the next crossing is the step's too.
    private var maybeStep: Int?

    public init() {}

    /// Takes the next chunk, however the network cut it. Returns where each
    /// step in it starts, in frames from the chunk's first byte: below zero
    /// for one that started in the chunk before and was only sure in this one.
    public mutating func feed(_ pcm: Data) -> [Int] {
        var starts: [Int] = []
        let frameBytes = SoundStreamFormat.bytesPerFrame
        // Frames are counted from this chunk's first byte, so a frame begun in
        // the last chunk is frame 0 here.
        var source = pcm
        if !carry.isEmpty {
            source = Data(carry + pcm)
            carry = []
        }
        let whole = source.count / frameBytes
        if source.count > whole * frameBytes {
            carry = Array(source.suffix(source.count - whole * frameBytes))
        }
        let chunkStart = position
        source.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for frame in 0..<whole {
                let left = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame * frameBytes, as: Int16.self)))
                let right = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame * frameBytes + 2, as: Int16.self)))
                let level = max(abs(left), abs(right))
                let loud = max(SyncPattern.leastLoud, max(loudestNow, loudestBefore) / 3)
                loudestNow = max(loudestNow, level)
                framesThisSecond += 1
                if framesThisSecond >= Int(SoundStreamFormat.sampleRate) {
                    loudestBefore = loudestNow
                    loudestNow = 0
                    framesThisSecond = 0
                }
                let value = left + right
                let now = value > 0 ? 1 : value < 0 ? -1 : side
                if now != side {
                    crossed(after: position - sideSince, peak: sidePeak, loud: loud).map { starts.append($0 - chunkStart) }
                    side = now
                    sideSince = position
                    sidePeak = 0
                }
                sidePeak = max(sidePeak, level)
                position += 1
            }
        }
        return starts
    }

    /// The wave has just left a side of zero it was on for `frames`. Where a
    /// step started, once that's sure.
    private mutating func crossed(after frames: Int, peak: Int, loud: Int) -> Int? {
        guard peak >= loud else {
            toneRun = 0
            maybeStep = nil
            return nil
        }
        if let start = maybeStep {
            maybeStep = nil
            toneRun = 0
            return SyncPattern.stepCrossing.contains(frames) ? start : nil
        }
        if SyncPattern.toneCrossing.contains(frames) {
            toneRun += 1
        } else if frames < SyncPattern.toneCrossing.lowerBound, frames >= SyncPattern.stepCrossing.lowerBound, toneRun >= SyncPattern.crossingsBefore {
            // The pitch began to rise at this side's start.
            maybeStep = sideSince
        } else {
            toneRun = 0
        }
        return nil
    }
}

/// Finds the frame each flash starts on, from each frame's brightness.
public struct FlashFinder: Sendable {
    private var wasDark = false

    public init() {}

    /// True for the first bright frame after a dark one.
    public mutating func feed(brightness: Int) -> Bool {
        if brightness >= SyncPattern.bright {
            defer { wasDark = false }
            return wasDark
        }
        if brightness <= SyncPattern.dark { wasDark = true }
        return false
    }
}

/// One beat of the sync test: how long after its flash its beep came.
public struct SyncPoint: Sendable, Equatable, Identifiable {
    public var id: Int
    /// When the flash came, in seconds on the meter's clock.
    public var at: Double
    /// The beep's arrival after the flash's, in milliseconds. Negative when
    /// the sound came first.
    public var arrived: Double
    /// When the beep plays, after the flash's arrival, in milliseconds. Nil
    /// where the sound isn't played.
    public var played: Double?
}

/// The middle and range of some beats, in whole milliseconds. Also what the
/// Mac tells the Vision Pro it measured.
public struct SyncReading: Codable, Sendable, Equatable {
    public var middle: Int
    public var low: Int
    public var high: Int
    public var beats: Int

    public init(middle: Int, low: Int, high: Int, beats: Int) {
        self.middle = middle
        self.low = low
        self.high = high
        self.beats = beats
    }

    public init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        self.init(middle: Int(sorted[sorted.count / 2].rounded()), low: Int(sorted[0].rounded()), high: Int(sorted[sorted.count - 1].rounded()), beats: sorted.count)
    }

    /// Such as "sound 42 ms after the picture (38 to 47, 30 beats)".
    public var words: String {
        let side = middle < 0 ? "before" : "after"
        return "sound \(abs(middle)) ms \(side) the picture (\(low) to \(high), \(beats) \(beats == 1 ? "beat" : "beats"))"
    }
}

/// Pairs each beep with its flash, whichever comes first, and keeps the last
/// few minutes of them. Times are seconds on any one clock. A beep more than
/// `SyncPattern.mostApartSeconds` from every flash is left out, so the sound
/// can be measured up to that far ahead or behind.
public struct SyncMeter: Sendable {
    public static let mostPoints = 300

    public private(set) var points: [SyncPoint] = []
    private var flashes: [Double] = []
    private var beeps: [(arrived: Double, plays: Double?)] = []
    private var count = 0

    public init() {}

    public mutating func flash(at time: Double) {
        if let index = beeps.firstIndex(where: { abs($0.arrived - time) <= SyncPattern.mostApartSeconds }) {
            add(flash: time, beep: beeps.remove(at: index))
        } else {
            flashes.append(time)
        }
        forget(before: time)
    }

    public mutating func beep(arrivedAt time: Double, playsAt: Double?) {
        if let index = flashes.firstIndex(where: { abs($0 - time) <= SyncPattern.mostApartSeconds }) {
            add(flash: flashes.remove(at: index), beep: (time, playsAt))
        } else {
            beeps.append((time, playsAt))
        }
        forget(before: time)
    }

    private mutating func add(flash: Double, beep: (arrived: Double, plays: Double?)) {
        count += 1
        points.append(SyncPoint(id: count, at: flash, arrived: (beep.arrived - flash) * 1_000, played: beep.plays.map { ($0 - flash) * 1_000 }))
        if points.count > Self.mostPoints { points.removeFirst(points.count - Self.mostPoints) }
    }

    /// A flash or beep whose other half hasn't come within a period never will.
    private mutating func forget(before time: Double) {
        flashes.removeAll { time - $0 > SyncPattern.periodSeconds }
        beeps.removeAll { time - $0.arrived > SyncPattern.periodSeconds }
    }

    /// The last `beats` arrivals, and when they played.
    public func reading(last beats: Int = 30) -> (arrived: SyncReading?, played: SyncReading?) {
        let recent = points.suffix(beats)
        return (SyncReading(recent.map(\.arrived)), SyncReading(recent.compactMap(\.played)))
    }

    public mutating func clear() {
        self = SyncMeter()
    }
}

/// The finders and the meter together, for a capture queue and a sound thread
/// to feed at once.
public final class SyncBench: Sendable {
    private struct State {
        var flashes = FlashFinder()
        var beeps = BeepFinder()
        var meter = SyncMeter()
        var unreadable = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    /// Seconds on the clock both halves are timed by: the time since the
    /// device started, not counting sleep.
    public static var now: Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    /// A frame from the capture device, and when it came. True when a flash
    /// starts on it.
    @discardableResult
    public func saw(_ image: CVPixelBuffer, at time: Double) -> Bool {
        let brightness = SyncPattern.brightness(of: image)
        return state.withLock { state in
            guard let brightness else {
                state.unreadable = true
                return false
            }
            state.unreadable = false
            guard state.flashes.feed(brightness: brightness) else { return false }
            state.meter.flash(at: time)
            return true
        }
    }

    /// The next sound. `times` gives, for a frame of it counted from its start,
    /// when that frame arrived and when it plays, if it does.
    public func heard(_ pcm: Data, times: (Int) -> (arrived: Double, plays: Double?)) {
        state.withLockUnchecked { state in
            for frame in state.beeps.feed(pcm) {
                let time = times(frame)
                state.meter.beep(arrivedAt: time.arrived, playsAt: time.plays)
            }
        }
    }

    /// A beep at known times, for sample pictures of the graph.
    public func heardSample(arrivedAt: Double, playsAt: Double?) {
        state.withLock { $0.meter.beep(arrivedAt: arrivedAt, playsAt: playsAt) }
    }

    public var points: [SyncPoint] {
        state.withLock { $0.meter.points }
    }

    public func reading(last beats: Int = 30) -> (arrived: SyncReading?, played: SyncReading?) {
        state.withLock { $0.meter.reading(last: beats) }
    }

    /// True when the last frame's pixel format wasn't one this can read.
    public var cantReadPicture: Bool {
        state.withLock { $0.unreadable }
    }

    public func clear() {
        state.withLock { $0 = State() }
    }
}

/// The Mac's side of the sound over a few seconds, to set beside what the
/// Vision Pro measures: which end was struggling.
public struct MacSoundStats: Codable, Sendable, Equatable {
    /// How busy the Mac's processor was, 0 to 100 across all its cores.
    public var processorPercent: Int
    /// The share of the sound the Mac dropped because the Vision Pro wasn't
    /// taking it fast enough, 0 to 100.
    public var droppedPercent: Int

    public init(processorPercent: Int, droppedPercent: Int) {
        self.processorPercent = processorPercent
        self.droppedPercent = droppedPercent
    }
}

/// The shape of some sound at one stage of its way: how many channels, how
/// many samples a second, and how many bits each.
public struct SoundFormatFact: Codable, Sendable, Equatable {
    public var channels: Int
    public var sampleRate: Double
    public var bits: Int

    public init(channels: Int, sampleRate: Double, bits: Int) {
        self.channels = channels
        self.sampleRate = sampleRate
        self.bits = bits
    }

    /// What the sound stream itself carries.
    public static let stream = SoundFormatFact(channels: SoundStreamFormat.channels, sampleRate: SoundStreamFormat.sampleRate, bits: 16)

    /// Such as "stereo (2 channels), 48 kHz, 16-bit".
    public var words: String {
        let layout = switch channels {
        case 1: "mono (1 channel)"
        case 2: "stereo (2 channels)"
        case 6: "5.1 (6 channels)"
        case 8: "7.1 (8 channels)"
        default: "\(channels) channels"
        }
        let rate = sampleRate.truncatingRemainder(dividingBy: 1_000) == 0 ? String(format: "%.0f kHz", sampleRate / 1_000) : String(format: "%.1f kHz", sampleRate / 1_000)
        return bits > 0 ? "\(layout), \(rate), \(bits)-bit" : "\(layout), \(rate)"
    }
}
