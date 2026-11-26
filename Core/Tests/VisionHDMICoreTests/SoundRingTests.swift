// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// The buffer the Vision Pro plays the Mac's sound from (19 Nov 2026).
struct SoundRingTests {
    /// Frames numbered from `first`: left is the number, right its negative,
    /// so a swapped or shifted channel shows.
    private func pcm(_ first: Int, count: Int) -> Data {
        var samples = [Int16](repeating: 0, count: count * 2)
        for index in 0..<count {
            let left = Int16(truncatingIfNeeded: (first + index) % 30_000 + 1)
            samples[index * 2] = left.littleEndian
            samples[index * 2 + 1] = (-left).littleEndian
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    private func read(_ ring: SampleRing, frames: Int) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 9, count: frames)
        var right = [Float](repeating: 9, count: frames)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                ring.read(left: l.baseAddress, right: r.baseAddress, frames: frames)
            }
        }
        return (left, right)
    }

    private func value(_ frame: Int) -> Float { Float(frame % 30_000 + 1) / 32_768 }

    @Test func itStaysSilentUntilEnoughHasComeThenPlaysInOrder() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.write(pcm(0, count: BufferSizes.short.start - 1))
        #expect(read(ring, frames: 480).left.allSatisfy { $0 == 0 })
        ring.write(pcm(BufferSizes.short.start - 1, count: 1))
        let heard = read(ring, frames: 480)
        #expect(heard.left == (0..<480).map(value))
        #expect(heard.right == (0..<480).map { -value($0) })
    }

    @Test func soundCutAnywhereByTheNetworkPlaysTheSame() {
        let whole = SampleRing(capacityFrames: 120_000)
        let cut = SampleRing(capacityFrames: 120_000)
        let data = pcm(0, count: 6_000)
        whole.write(data)
        // Pieces of 1, 2, 3, 5 and 7 bytes, so samples and frames are both cut.
        var at = 0
        var piece = 0
        while at < data.count {
            let size = min([1, 2, 3, 5, 7][piece % 5], data.count - at)
            cut.write(data.subdata(in: at..<(at + size)))
            at += size
            piece += 1
        }
        let a = read(whole, frames: 6_000)
        let b = read(cut, frames: 6_000)
        #expect(a.left == b.left)
        #expect(a.right == b.right)
        #expect(a.left == (0..<6_000).map(value))
    }

    @Test func runningDryIsCountedAndItWaitsForAFreshStart() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.write(pcm(0, count: 4_000))
        let heard = read(ring, frames: 4_480)
        #expect(heard.left[3_999] == value(3_999))
        #expect(heard.left[4_000...].allSatisfy { $0 == 0 })
        // A little more isn't played until the start size is there again.
        ring.write(pcm(4_000, count: 100))
        #expect(read(ring, frames: 100).left.allSatisfy { $0 == 0 })
        ring.write(pcm(4_100, count: BufferSizes.short.start))
        #expect(read(ring, frames: 1).left == [value(4_000)])
        let counts = ring.takeCounts()
        #expect(counts.dry == 1)
        #expect(counts.dropped == 0)
        #expect(counts.received == 4_100 + BufferSizes.short.start)
    }

    @Test func tooFarBehindDropsTheOldest() {
        let ring = SampleRing(capacityFrames: 120_000)
        let sizes = BufferSizes.short
        ring.write(pcm(0, count: sizes.most + 1))
        #expect(ring.takeCounts().dropped == sizes.most + 1 - sizes.keep)
        // What plays next is the newest `keep` frames.
        #expect(read(ring, frames: 1).left == [value(sizes.most + 1 - sizes.keep)])
    }

    @Test func soundThatIsOnlyLateIsTrimmedAfterTwoSeconds() {
        let ring = SampleRing(capacityFrames: 120_000)
        let sizes = BufferSizes.short
        // Three times the start size waiting, and as much coming in as plays.
        ring.write(pcm(0, count: sizes.start * 3))
        var next = sizes.start * 3
        for _ in 0..<(SampleRing.lateWindowFrames / 480 + 1) {
            _ = read(ring, frames: 480)
            ring.write(pcm(next, count: 480))
            next += 480
        }
        // Never fewer than three start sizes waiting at a read: all but one goes.
        #expect(ring.takeCounts().dropped == sizes.start * 2)
    }

    @Test func theSteadyBufferGrowsEachTimeItRunsDryUpToItsMost() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.steady)
        var holding = BufferSizes.short.start
        for _ in 0..<12 {
            ring.write(pcm(0, count: holding))
            _ = read(ring, frames: holding + 1)
            holding = min(BufferSizes.steadyMost, holding + BufferSizes.steadyStep)
            #expect(ring.takeCounts().holding.start == holding)
        }
        #expect(holding == BufferSizes.steadyMost)
    }

    @Test func moreThanTheRingHoldsKeepsLeftOnTheLeft() {
        let ring = SampleRing(capacityFrames: 1_000)
        ring.setBuffer(.long)
        // 14,400 frames to start is more than this ring holds: only overflow is tested.
        ring.write(pcm(0, count: 700))
        ring.write(pcm(700, count: 701))
        #expect(ring.takeCounts().dropped == 401)
    }

    @Test func aWriteLargerThanTheRingKeepsItsNewestWholeFrames() {
        let ring = SampleRing(capacityFrames: 5_000)
        ring.write(pcm(0, count: 5_003))
        let heard = read(ring, frames: 2)
        #expect(heard.left == [value(3), value(4)])
        #expect(heard.right == [-value(3), -value(4)])
    }

    @Test func theTwoSpeakersShareOneCyclesFrames() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.write(pcm(0, count: 5_000))
        var left = [Float](repeating: 9, count: 480)
        var right = left
        for cycle in 0..<3 {
            // Whichever asks first, each gets its own channel of the same frames.
            let order = cycle == 1 ? [1, 0] : [0, 1]
            for channel in order {
                if channel == 0 {
                    left.withUnsafeMutableBufferPointer { ring.read(channel: 0, sampleTime: Double(cycle), into: $0.baseAddress!, frames: 480) }
                } else {
                    right.withUnsafeMutableBufferPointer { ring.read(channel: 1, sampleTime: Double(cycle), into: $0.baseAddress!, frames: 480) }
                }
            }
            #expect(left == (cycle * 480..<(cycle + 1) * 480).map(value))
            #expect(right == left.map { -$0 })
        }
        let counts = ring.takeSpeakerCounts()
        #expect(counts.reads == 6)
        #expect(counts.pulls == 3)
        #expect(counts.frames == 1_440)
    }

    /// A steady loud sound: every frame the same, so only a fade changes it.
    private func loud(_ frames: Int) -> Data {
        var data = Data()
        for _ in 0..<(frames * 2) { data.append(contentsOf: [0x00, 0x40]) }
        return data
    }

    /// Reads in the audio thread's sizes until the sound stops, and gives all that played.
    private func playOut(_ ring: SampleRing, by size: Int) -> [Float] {
        var all: [Float] = []
        for _ in 0..<200 {
            let heard = read(ring, frames: size)
            #expect(heard.right == heard.left)
            all += heard.left
            if heard.left.allSatisfy({ $0 == 0 }) { break }
        }
        return all
    }

    @Test(arguments: [128, 240, 256, 480, 1_024])
    func softGapsFadeInAtTheStartAndOutBeforeItRunsDry(size: Int) {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setSoftGaps(true)
        let fade = SampleRing.fadeFrames
        // 4,096 is a whole number of some of these sizes, and not of others.
        ring.write(loud(4_096))
        let heard = playOut(ring, by: size)
        #expect(heard[0] == 0)
        #expect(zip(heard[0..<fade], heard[1...fade]).allSatisfy { $0 < $1 })
        // It ends on a fade down to nearly nothing, never a cut from full.
        let last = heard.lastIndex { $0 != 0 }!
        let fadeLength = min(fade, size)
        #expect(heard[last] < 0.5 / Float(fadeLength) * 1.5)
        #expect(zip(heard[(last - fadeLength + 2)..<last], heard[(last - fadeLength + 3)...last]).allSatisfy { $0 > $1 })
        #expect(heard[(last + 1)...].allSatisfy { $0 == 0 })
        #expect(ring.takeCounts().dry == 1)
    }

    @Test func theSteadyBufferTrimsWhatItGrewByOnceItShrinks() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.steady)
        // Runs dry once, so it holds 140 ms.
        ring.write(pcm(0, count: BufferSizes.short.start))
        _ = read(ring, frames: BufferSizes.short.start + 1)
        let grown = BufferSizes.short.start + BufferSizes.steadyStep
        #expect(ring.takeCounts().holding.start == grown)
        // Two calm minutes, as much coming in as plays.
        ring.write(pcm(0, count: grown))
        var next = grown
        for _ in 0..<(120 * 100) {
            _ = read(ring, frames: 480)
            ring.write(pcm(next, count: 480))
            next += 480
        }
        let counts = ring.takeCounts()
        #expect(counts.dry == 0)
        #expect(counts.holding.start == BufferSizes.short.start)
        // What waits has come down with it, a little at a time.
        #expect(counts.dropped >= BufferSizes.steadyStep - BufferSizes.steadyLateMargin)
        #expect(counts.dropped <= BufferSizes.steadyStep)
    }

    @Test func withoutSoftGapsNothingIsFaded() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.write(loud(4_000))
        let heard = read(ring, frames: 4_100)
        #expect(heard.left[..<4_000].allSatisfy { $0 == 0.5 })
    }

    // MARK: The manual and automatic buffers

    @Test func theManualBufferStartsAtTheSizeAskedFor() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.manual, manualMilliseconds: 30)
        ring.write(pcm(0, count: 1_439))
        #expect(read(ring, frames: 100).left.allSatisfy { $0 == 0 })
        ring.write(pcm(1_439, count: 1))
        #expect(read(ring, frames: 1).left == [value(0)])
        #expect(ring.takeCounts().holding.milliseconds == 30)
        // Outside its range, the nearest end.
        ring.setBuffer(.manual, manualMilliseconds: 5)
        #expect(ring.takeCounts().holding.milliseconds == 10)
        ring.setBuffer(.manual, manualMilliseconds: 900)
        #expect(ring.takeCounts().holding.milliseconds == 300)
    }

    /// Plays `seconds` of sound that arrives `burst` frames at a time, read 480
    /// at a time as it comes, and gives the fewest waiting over the last 10 s.
    private func play(_ ring: SampleRing, seconds: Int, burst: Int, from first: inout (frame: Int, owed: Int)) -> Int {
        var fewest = Int.max
        // What the network hasn't delivered yet, kept from one call to the
        // next so the sound never falls behind by more than a burst.
        var owed = first.owed
        defer { first.owed = owed }
        for read in 0..<(seconds * 100) {
            owed += 480
            if owed >= burst {
                ring.write(pcm(first.frame, count: owed))
                first.frame += owed
                owed = 0
            }
            if read >= (seconds - 10) * 100 { _ = ring.takeCounts() }
            _ = self.read(ring, frames: 480)
            if read >= (seconds - 10) * 100 { fewest = min(fewest, ring.takeCounts().lowest) }
        }
        return fewest
    }

    @Test func theAutomaticBufferComesDownToWhatEvenSoundNeeds() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.auto)
        var next = (frame: BufferSizes.short.start, owed: 0)
        ring.write(pcm(0, count: next.frame))
        // Sound that comes exactly as it plays needs only the margin.
        let fewest = play(ring, seconds: 30, burst: 480, from: &next)
        let counts = ring.takeCounts()
        #expect(counts.dry == 0)
        #expect(counts.holding.start == BufferSizes.autoMargin)
        #expect(fewest >= BufferSizes.autoMargin - 480)
        #expect(fewest <= BufferSizes.autoMargin + 480)
    }

    @Test func theAutomaticBufferKeepsRoomForBurstsWithoutRunningDry() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.auto)
        var next = (frame: BufferSizes.short.start, owed: 0)
        ring.write(pcm(0, count: next.frame))
        // 100 ms at a time, as Wi-Fi delivered it on 18 Nov 2026, the first at once.
        next.owed = 4_800 - 480
        let fewest = play(ring, seconds: 60, burst: 4_800, from: &next)
        var counts = ring.takeCounts()
        #expect(counts.dry == 0)
        #expect(fewest >= BufferSizes.autoMargin - 480)
        #expect(fewest <= BufferSizes.autoMargin + 960, "fewest \(fewest), holding \(counts.holding.start)")
        // The bursts grow to 200 ms: it may run dry once finding out, then holds more.
        _ = play(ring, seconds: 30, burst: 9_600, from: &next)
        _ = ring.takeCounts()
        _ = play(ring, seconds: 60, burst: 9_600, from: &next)
        counts = ring.takeCounts()
        #expect(counts.dry == 0)
        #expect(counts.holding.start >= 9_600)
        // And remembers for 5 minutes: calm again, it doesn't come straight back down.
        _ = play(ring, seconds: 60, burst: 480, from: &next)
        #expect(ring.takeCounts().holding.start >= 9_600)
        _ = play(ring, seconds: 300, burst: 480, from: &next)
        #expect(ring.takeCounts().holding.start == BufferSizes.autoMargin)
    }

    @Test func aSetupSavedBeforeTheManualBufferStillLoads() throws {
        let old = Data(#"{"buffer":"steady","placement":"front"}"#.utf8)
        let lab = try JSONDecoder().decode(SoundLab.self, from: old)
        #expect(lab.buffer == .steady)
        #expect(lab.manualMilliseconds == nil)
    }

    // MARK: Bridging

    /// Measured 21 Nov 2026: a wait of 37 ms against a 40 ms buffer ran it dry for a moment.
    @Test func bridgingCoversAWaitALittleLongerThanTheBuffer() {
        func run(bridging: Bool, waitReads: Int) -> (dry: Int, bridged: Int, steps: [Float], lowestAfter: Int) {
            let ring = SampleRing(capacityFrames: 120_000)
            ring.setBuffer(.manual, manualMilliseconds: 40)
            ring.setBridging(bridging)
            ring.write(pcm(0, count: 1_920))
            var next = 1_920
            var dry = 0, bridged = 0
            var steps: [Float] = []
            var last: Float?
            func play(_ reads: Int, writing: Bool) {
                for _ in 0..<reads {
                    let heard = read(ring, frames: 128)
                    if writing {
                        ring.write(pcm(next, count: 128))
                        next += 128
                    }
                    for value in heard.left where value != 0 {
                        if let last, value > last { steps.append(value - last) }
                        last = value
                    }
                    let counts = ring.takeCounts()
                    dry += counts.dry
                    bridged += counts.bridged
                }
            }
            play(50, writing: true)
            // Nothing comes for a while, then all of it at once.
            play(waitReads, writing: false)
            ring.write(pcm(next, count: 128 * waitReads))
            next += 128 * waitReads
            // Long enough to play what was gained through fast again.
            play(3_000, writing: true)
            _ = read(ring, frames: 128)
            return (dry, bridged, steps, ring.takeCounts().lowest)
        }
        // 16 reads of 128 frames is 42.7 ms with nothing coming: more than the 40 ms held.
        let plain = run(bridging: false, waitReads: 16)
        #expect(plain.dry == 1)
        #expect(plain.bridged == 0)
        let bridged = run(bridging: true, waitReads: 16)
        #expect(bridged.dry == 0)
        #expect(bridged.bridged > 128)
        // Slowed by a quarter at most, and never skipped: each frame follows the last by 0.75 to a hair over 1 frame's worth.
        let frame = Float(1) / 32_768
        #expect(bridged.steps.allSatisfy { $0 > frame * 0.74 && $0 < frame * 1.02 })
        #expect(bridged.steps.contains { $0 < frame * 0.8 })
        // What it gained was caught up: it ends holding what it's meant to.
        #expect(abs(bridged.lowestAfter - 1_920) <= 128)
        // A wait within the buffer isn't touched below half of it left.
        #expect(run(bridging: true, waitReads: 7).bridged == 0)
        // A much longer wait still runs dry, as before.
        #expect(run(bridging: true, waitReads: 24).dry == 1)
    }

    // MARK: Gentle catch-up

    @Test func gentleCatchUpPlaysLateSoundThroughFastInsteadOfSkipping() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setGentleCatchUp(true)
        let sizes = BufferSizes.short
        // Three start sizes waiting, where one is wanted: two are only delay.
        ring.write(pcm(0, count: sizes.start * 3))
        var next = sizes.start * 3
        var caughtUp = 0
        var steps: [Float] = []
        var last: Float?
        // Two seconds to notice, then 2 frames more in each 480: 160 ms takes 38 s.
        for _ in 0..<(45 * 100) {
            let heard = read(ring, frames: 480)
            ring.write(pcm(next, count: 480))
            next += 480
            for value in heard.left {
                if let last, value > last { steps.append(value - last) }
                last = value
            }
            let counts = ring.takeCounts()
            #expect(counts.dropped == 0)
            #expect(counts.dry == 0)
            caughtUp += counts.caughtUp
        }
        #expect(caughtUp == sizes.start * 2)
        // Nothing was skipped: each frame follows the last by one frame's worth or a hair more.
        let frame = Float(1) / 32_768
        #expect(steps.allSatisfy { $0 > frame * 0.99 && $0 < frame * 1.02 })
        // And it ends holding what it's meant to.
        _ = read(ring, frames: 480)
        #expect(ring.takeCounts().lowest == sizes.start)
    }

    @Test func withoutGentleCatchUpLateSoundIsSkippedAsBefore() {
        let ring = SampleRing(capacityFrames: 120_000)
        let sizes = BufferSizes.short
        ring.write(pcm(0, count: sizes.start * 3))
        var next = sizes.start * 3
        var dropped = 0
        var caughtUp = 0
        for _ in 0..<300 {
            _ = read(ring, frames: 480)
            ring.write(pcm(next, count: 480))
            next += 480
            let counts = ring.takeCounts()
            dropped += counts.dropped
            caughtUp += counts.caughtUp
        }
        #expect(dropped == sizes.start * 2)
        #expect(caughtUp == 0)
    }

    // MARK: Gaps a review found (19 Nov 2026)

    @Test func soundKeepsItsOrderAndChannelsAroundTheRingsEndManyTimes() {
        // A small ring, so the sound goes round it about twenty times, written
        // in pieces that cut samples and frames and read in uneven sizes.
        let ring = SampleRing(capacityFrames: 5_000)
        ring.setBuffer(.manual, manualMilliseconds: 10)
        let data = pcm(0, count: 100_000)
        var written = 0
        var heard: [Float] = []
        var heardRight: [Float] = []
        var turn = 0
        while written < data.count {
            let size = min([1_001, 2_047, 3, 1_919, 4_096][turn % 5], data.count - written)
            ring.write(data.subdata(in: written..<(written + size)))
            written += size
            // As much as was written, so nothing is ever dropped for lateness.
            let played = read(ring, frames: [301, 511, 1, 480, 1_024][turn % 5])
            heard += played.left
            heardRight += played.right
            turn += 1
        }
        for _ in 0..<40 {
            let played = read(ring, frames: 1_000)
            heard += played.left
            heardRight += played.right
        }
        #expect(ring.takeCounts().dropped == 0)
        // Silence comes only where it ran dry; what played is every frame, in order.
        let sound = heard.filter { $0 != 0 }
        let wanted = (0..<100_000).map(value)
        let firstWrong = (0..<min(sound.count, wanted.count)).first { sound[$0] != wanted[$0] }
        // The last few frames wait for a start size that never comes: under 10 ms.
        #expect(wanted.count - sound.count >= 0)
        #expect(wanted.count - sound.count < 480)
        #expect(firstWrong == nil, "first wrong at \(firstWrong ?? -1): \(firstWrong.map { sound[$0] * 32_768 } ?? 0) for \(firstWrong.map { wanted[$0] * 32_768 } ?? 0)")
        #expect(heardRight.filter { $0 != 0 } == sound.map { -$0 })
    }

    @Test func lateSoundIsLeftAloneWhenTheBufferDippedInTheWindow() {
        let ring = SampleRing(capacityFrames: 120_000)
        let sizes = BufferSizes.short
        ring.write(pcm(0, count: sizes.start * 3))
        var next = sizes.start * 3
        for step in 0..<(SampleRing.lateWindowFrames / 480 + 1) {
            _ = read(ring, frames: 480)
            // One stall in the window: a second's worth comes late, all at once.
            if step == 50 { continue }
            ring.write(pcm(next, count: step == 51 + sizes.start * 2 / 480 ? 480 + sizes.start * 2 : 480))
            next += 480
            if step >= 51, step < 51 + sizes.start * 2 / 480 { _ = read(ring, frames: 480) }
        }
        #expect(ring.takeCounts().dropped == 0)
    }

    @Test func clearingForgetsHalfASampleAndHalfAFrame() {
        let ring = SampleRing(capacityFrames: 120_000)
        // Three bytes: one sample and half the next.
        ring.write(pcm(0, count: 1).prefix(3))
        ring.clear()
        ring.write(pcm(0, count: BufferSizes.short.start))
        let heard = read(ring, frames: 2)
        #expect(heard.left == [value(0), value(1)])
        #expect(heard.right == [-value(0), -value(1)])
    }

    @Test func aSpeakerAskedForMoreThanOneCycleHoldsGetsSilenceAfterIt() {
        let ring = SampleRing(capacityFrames: 120_000)
        // Under the 400 ms that would be dropped as too far behind.
        ring.write(pcm(0, count: 15_000))
        let most = SampleRing.mostRenderFrames
        var output = [Float](repeating: 9, count: most + 100)
        output.withUnsafeMutableBufferPointer { ring.read(channel: 0, sampleTime: 1, into: $0.baseAddress!, frames: most + 100) }
        #expect(Array(output[..<3]) == [value(0), value(1), value(2)])
        #expect(output[most...].allSatisfy { $0 == 0 })
    }
}

/// The sync test showed a 40 ms buffer resting at 80 ms or more (20 Nov 2026).
struct SoundRingRestingTests {
    private func sound(frames: Int) -> Data {
        Data(count: frames * SoundStreamFormat.bytesPerFrame)
    }

    @Test func aBufferRestsAtItsSettingNotUpToTwiceIt() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.manual, manualMilliseconds: 40)
        var left = [Float](repeating: 0, count: 480)
        var right = [Float](repeating: 0, count: 480)
        // 70 ms waiting, then sound coming exactly as fast as it plays, for 5 s.
        ring.write(sound(frames: 3_360))
        for _ in 0..<500 {
            ring.write(sound(frames: 480))
            ring.read(left: &left, right: &right, frames: 480)
        }
        // Back to the 40 ms it's set to, less the piece just played.
        #expect(ring.waitingFrames == 1_920 - 480)
        #expect(ring.takeCounts().dropped == 1_920)
    }

    @Test func theRippleOfPiecesComingAndGoingIsNotTrimmed() {
        let ring = SampleRing(capacityFrames: 120_000)
        ring.setBuffer(.manual, manualMilliseconds: 40)
        var left = [Float](repeating: 0, count: 480)
        var right = [Float](repeating: 0, count: 480)
        // 45 ms waiting at the least: within 10 ms of the setting.
        ring.write(sound(frames: 2_160 - 480))
        for _ in 0..<500 {
            ring.write(sound(frames: 480))
            ring.read(left: &left, right: &right, frames: 480)
        }
        #expect(ring.takeCounts().dropped == 0)
    }
}
