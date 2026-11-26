// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// Counting the breaks in the test video's steady tone (20 Nov 2026).
struct ToneWatchTests {
    /// A 1 kHz tone as played: `frames` of it, starting `from` frames into its wave.
    private func tone(frames: Int, from start: Int = 0, level: Float = 0.05) -> [Float] {
        (0..<frames).map { level * Float(sin(2 * Double.pi * 1_000 * Double(start + $0) / 48_000)) }
    }

    private func silence(_ frames: Int) -> [Float] { [Float](repeating: 0, count: frames) }

    /// Feeds it in the blocks visionOS plays in, and gives every report.
    private func reports(_ sound: [Float]) -> [ToneReport] {
        var watch = ToneWatch()
        var found: [ToneReport] = []
        var offset = 0
        while offset < sound.count {
            let end = min(offset + 480, sound.count)
            sound[offset..<end].withUnsafeBufferPointer { if let report = watch.feed($0) { found.append(report) } }
            offset = end
        }
        return found
    }

    @Test func aCleanToneHasNoBreaksOrJumps() throws {
        let report = try #require(reports(silence(4_800) + tone(frames: 480_000) + silence(60_000)).first)
        #expect(abs(report.seconds - 10) < 0.01)
        #expect(report.breaks == 0)
        #expect(report.jumps == 0)
        #expect(report.words == "steady tone 10.0 s: 0 breaks, 0 ms in all, the longest 0 ms; 0 jumps")
    }

    @Test func eachBreakIsCountedWithItsLength() throws {
        // Two holes: 5 ms, as one lost piece leaves, and 100 ms, as a stall does.
        let sound = tone(frames: 240_000) + silence(240) + tone(frames: 96_000, from: 240_240) + silence(4_800) + tone(frames: 96_000, from: 341_040) + silence(60_000)
        let report = try #require(reports(sound).first)
        #expect(report.breaks == 2)
        #expect(abs(report.breakMilliseconds - 105) < 1.5)
        #expect(abs(report.longestBreakMilliseconds - 100) < 1)
        #expect(report.jumps == 0)
        #expect(abs(report.seconds - 9.105) < 0.01)
    }

    @Test func soundSkippedWithNoSilenceIsAJump() throws {
        // Half a wave left out, as when late sound is dropped.
        let sound = tone(frames: 240_000) + tone(frames: 96_000, from: 240_024) + silence(60_000)
        let report = try #require(reports(sound).first)
        #expect(report.breaks == 0)
        #expect(report.jumps == 1)
    }

    /// The video's own tone, with its step up each second.
    private func videoTone(seconds: Int, level: Float = 0.25) -> [Float] {
        (0..<(seconds * 48_000)).map { level * Float(SyncPattern.wave(frame: $0)) }
    }

    @Test func theVideosToneWithItsStepsHasNoBreaksOrJumps() throws {
        let report = try #require(reports(silence(48_000) + videoTone(seconds: 30) + silence(60_000)).first)
        #expect(report.breaks == 0)
        #expect(report.jumps == 0)
        #expect(abs(report.seconds - 30) < 0.01)
    }

    @Test func aBreakInTheVideosToneIsCounted() throws {
        var tone = videoTone(seconds: 10)
        for index in 100_000..<100_480 { tone[index] = 0 }
        let report = try #require(reports(tone + silence(60_000)).first)
        #expect(report.breaks == 1)
        #expect(abs(report.longestBreakMilliseconds - 10) < 1.5)
    }

    @Test func aToneAsQuietAsAPS5PlaysItIsStillHeard() throws {
        // The PS5 played the video's sound about 22 dB down.
        let report = try #require(reports(tone(frames: 240_000, level: 0.004) + silence(60_000)).first)
        #expect(report.breaks == 0)
        #expect(abs(report.seconds - 5) < 0.01)
    }

    @Test func eachCycleOfTheVideoGetsItsOwnReport() {
        let cycle = silence(240_000) + videoTone(seconds: 5) + silence(60_000)
        #expect(reports(cycle + cycle).count == 2)
    }
}
