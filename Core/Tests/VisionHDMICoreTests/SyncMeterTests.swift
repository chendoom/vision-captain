// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// The sync test's finders and sums (20 Nov 2026).
struct SyncMeterTests {
    /// Stereo sound as the video has it: `silent` frames of silence, then the
    /// tone, which steps up at its start and every second after.
    private func sound(frames: Int, toneFrom silent: Int, peak: Double = SyncPattern.tonePeak) -> Data {
        var samples = [Int16](repeating: 0, count: frames * 2)
        for frame in silent..<frames {
            let value = Int16(peak * SyncPattern.wave(frame: frame - silent))
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    @Test func theToneComesRoundExactlyEachBeat() {
        // A beat is 60 frames of picture at 60 a second.
        #expect(SyncPattern.beatFrames == 48_000)
        // The wave ends a beat where it began, rising through zero.
        #expect(abs(SyncPattern.wave(frame: SyncPattern.beatFrames - 1) + sin(2 * .pi * SyncPattern.toneHertz / SoundStreamFormat.sampleRate)) < 1e-6)
        #expect(SyncPattern.wave(frame: 0) == 0)
        // And never bends as sharply as a jump in the sound would: see `ToneWatch.jumpShare`.
        var sharpest = 0.0
        for frame in 2..<(SyncPattern.beatFrames + 100) {
            sharpest = max(sharpest, abs(SyncPattern.wave(frame: frame) - 2 * SyncPattern.wave(frame: frame - 1) + SyncPattern.wave(frame: frame - 2)))
        }
        #expect(sharpest < 0.03)
    }

    @Test func eachStepIsFoundWhereItStarts() {
        var finder = BeepFinder()
        // The first step has no tone before it, so it can't be found.
        let starts = finder.feed(sound(frames: 200_000, toneFrom: 20_000))
        #expect(starts.count == 3)
        for (start, expected) in zip(starts, [68_000, 116_000, 164_000]) {
            #expect(abs(start - expected) <= 1)
        }
    }

    /// A PS5 played the video's sound about 22 dB down (20 Nov 2026).
    @Test func aToneAsQuietAsAPS5PlaysItHasItsStepsFound() {
        var finder = BeepFinder()
        let starts = finder.feed(sound(frames: 200_000, toneFrom: 20_000, peak: SyncPattern.tonePeak / 12.6))
        #expect(starts.count == 3)
    }

    @Test func silenceAndASteadyToneHaveNoSteps() {
        var finder = BeepFinder()
        #expect(finder.feed(Data(count: 48_000 * 4)).isEmpty)
        var samples = [Int16](repeating: 0, count: 96_000 * 2)
        for frame in 0..<96_000 {
            let value = Int16(SyncPattern.tonePeak * sin(2 * .pi * SyncPattern.toneHertz * Double(frame) / SoundStreamFormat.sampleRate))
            samples[frame * 2] = value
            samples[frame * 2 + 1] = value
        }
        #expect(finder.feed(samples.withUnsafeBytes { Data($0) }).isEmpty)
    }

    @Test func aGapInTheToneIsNotAStep() {
        // 3 ms lost from the tone, well away from a step: the wave leaps, and
        // one crossing is out of place, but two in a row at the step's spacing never come.
        var whole = sound(frames: 96_000, toneFrom: 0)
        whole.removeSubrange((30_000 * 4)..<(30_144 * 4))
        var finder = BeepFinder()
        let starts = finder.feed(whole)
        #expect(starts.count == 1)
        #expect(abs(starts[0] - (48_000 - 144)) <= 1)
    }

    @Test func chunksCutAnywhereGiveTheSameStarts() {
        let whole = sound(frames: 200_000, toneFrom: 20_000)
        var finder = BeepFinder()
        var found: [Int] = []
        var offset = 0
        var size = 1
        while offset < whole.count {
            // Odd sizes, so frames and samples are cut in two.
            let end = min(offset + size, whole.count)
            // A frame begun in the chunk before counts as this chunk's frame 0.
            found += finder.feed(whole.subdata(in: offset..<end)).map { $0 + offset / 4 }
            offset = end
            size = size % 1_999 + 333
        }
        #expect(found.count == 3)
        for (start, expected) in zip(found, [68_000, 116_000, 164_000]) {
            #expect(abs(start - expected) <= 2)
        }
    }

    @Test func aFlashIsTheFirstBrightFrameAfterADarkOne() {
        var finder = FlashFinder()
        // Bright before any dark frame: a picture, not a flash.
        #expect([200, 200, 16, 16, 235, 235, 235, 16, 100, 235].map { finder.feed(brightness: $0) }
            == [false, false, false, false, true, false, false, false, false, true])
    }

    @Test func beepsPairWithTheirFlashesWhicheverComesFirst() {
        var meter = SyncMeter()
        // Sound 150 ms late.
        meter.flash(at: 1)
        meter.beep(arrivedAt: 1.15, playsAt: 1.25)
        // Sound 50 ms early.
        meter.beep(arrivedAt: 1.95, playsAt: nil)
        meter.flash(at: 2)
        #expect(meter.points.count == 2)
        #expect(abs(meter.points[0].arrived - 150) < 0.001)
        #expect(abs((meter.points[0].played ?? 0) - 250) < 0.001)
        #expect(abs(meter.points[1].arrived + 50) < 0.001)
        #expect(meter.points[1].played == nil)
    }

    @Test func aBeepWithNoFlashNearItIsLeftOut() {
        var meter = SyncMeter()
        meter.flash(at: 1)
        // The flash at 2 was lost; this beep belongs to it.
        meter.beep(arrivedAt: 2.15, playsAt: nil)
        meter.flash(at: 3)
        meter.beep(arrivedAt: 3.15, playsAt: nil)
        #expect(meter.points.map { Int($0.arrived.rounded()) } == [150])
        #expect(meter.points[0].at == 3)
    }

    @Test func theReadingIsTheMiddleAndRangeOfTheLastBeats() {
        var meter = SyncMeter()
        for (beat, late) in [0.5, 0.10, 0.12, 0.11, 0.14, 0.13].enumerated() {
            meter.flash(at: Double(beat) * 2)
            meter.beep(arrivedAt: Double(beat) * 2 + late, playsAt: Double(beat) * 2 + late + 0.08)
        }
        // The first beat was over 450 ms apart, so it was never one.
        let reading = meter.reading(last: 4)
        #expect(reading.arrived == SyncReading(middle: 130, low: 110, high: 140, beats: 4))
        #expect(reading.played == SyncReading(middle: 210, low: 190, high: 220, beats: 4))
        #expect(reading.arrived?.words == "sound 130 ms after the picture (110 to 140, 4 beats)")
        #expect(SyncReading([-12.2])?.words == "sound 12 ms before the picture (-12 to -12, 1 beat)")
    }

    @Test func onlyTheLastFewMinutesAreKept() {
        var meter = SyncMeter()
        for beat in 0..<(SyncMeter.mostPoints + 20) {
            meter.flash(at: Double(beat))
            meter.beep(arrivedAt: Double(beat) + 0.1, playsAt: nil)
        }
        #expect(meter.points.count == SyncMeter.mostPoints)
        #expect(meter.points.first?.id == 21)
    }
}

/// The sync test video, made and read back.
struct SyncTestVideoTests {
    @Test func theFileHasEachBeepWithItsFlash() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "sync-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyncTestVideo.write(to: url, seconds: 12)
        let reading = try #require(try await SyncTestVideo.measure(url))
        // Five beats silent, then the tone; its first beat has no tone before it.
        #expect(reading.beats == 6)
        // Within a few milliseconds: the sound's coding blurs a step's start a little.
        #expect(abs(reading.low) <= 5 && abs(reading.high) <= 5, "\(reading.words)")
    }
}

/// The video's cycle: silence, then the tone with its beats.
struct SyncPatternTests {
    @Test func theCycleIsSilenceThenTheTone() {
        #expect(SyncPattern.cycleSeconds == 35)
        #expect((0..<5).allSatisfy { SyncPattern.part(second: $0) == .silence })
        #expect((5..<35).allSatisfy { SyncPattern.part(second: $0) == .tone })
        // And round again.
        #expect(SyncPattern.part(second: 35) == .silence)
        #expect(SyncPattern.part(second: 40) == .tone)
    }

    @Test func flashesComeAtEachSecondOfTheTone() {
        // At 60 frames a second: the first six frames of each second of tone.
        #expect(!SyncTestVideo.isOn(0, rate: 60))
        #expect(SyncTestVideo.isOn(5 * 60, rate: 60))
        #expect(SyncTestVideo.isOn(5 * 60 + 5, rate: 60))
        #expect(!SyncTestVideo.isOn(5 * 60 + 6, rate: 60))
        #expect(SyncTestVideo.isOn(34 * 60, rate: 60))
        #expect(!SyncTestVideo.isOn(36 * 60, rate: 60))
    }
}

/// How long the whole video takes to make, said in the test's output.
struct SyncTestVideoSpeedTests {
    @Test func aMinuteOfVideoIsMadeInAFewSeconds() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "sync-speed-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = ContinuousClock()
        let took = try await clock.measure { try await SyncTestVideo.write(to: url, seconds: 60) }
        print("sync-video: 60 s made in \(took)")
        #expect(took < .seconds(20))
    }
}
