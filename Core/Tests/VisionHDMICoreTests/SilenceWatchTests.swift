// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// A capture stick sending only silence is said, not passed off as sound playing (26 Nov 2026).
struct SilenceWatchTests {
    private func changes(_ watch: inout SilenceWatch, _ reports: [(frames: Int, peak: Int)]) -> [Bool] {
        reports.map { watch.take(receivedFrames: $0.frames, peak: $0.peak) }
    }

    @Test func fifteenSecondsOfSilenceIsSaidAndSoundTakesItBack() {
        var watch = SilenceWatch()
        #expect(changes(&watch, [(240_000, 3), (240_000, 0), (240_000, 9)]) == [false, false, true])
        #expect(watch.isSilent)
        #expect(changes(&watch, [(240_000, 4)]) == [false])
        #expect(changes(&watch, [(240_000, 2_100)]) == [true])
        #expect(!watch.isSilent)
    }

    @Test func aQuietMomentInAGameIsNotSaid() {
        var watch = SilenceWatch()
        #expect(changes(&watch, [(240_000, 0), (240_000, 0), (240_000, 900), (240_000, 0), (240_000, 0)]) == [false, false, false, false, false])
        #expect(!watch.isSilent)
    }

    @Test func nothingArrivingIsNotSilence() {
        var watch = SilenceWatch()
        #expect(changes(&watch, [(0, 0), (0, 0), (0, 0), (0, 0)]) == [false, false, false, false])
        #expect(!watch.isSilent)
    }

    @Test func howLongTheSilenceLastedIsMeasured() {
        var watch = SilenceWatch()
        #expect(watch.reportsToFirstSound == nil)
        // Nothing arriving doesn't count; four silent reports, then sound.
        _ = watch.take(receivedFrames: 0, peak: 0)
        for _ in 0..<4 { _ = watch.take(receivedFrames: 240_000, peak: 3) }
        #expect(watch.isSilent)
        #expect(watch.reportsToFirstSound == nil)
        let changed = watch.take(receivedFrames: 240_000, peak: 9_000)
        #expect(changed)
        #expect(!watch.isSilent)
        #expect(watch.reportsToFirstSound == 5)
        #expect(watch.endedSilentReports == 4)
        // Later silences don't move the first sound.
        for _ in 0..<3 { _ = watch.take(receivedFrames: 240_000, peak: 2) }
        _ = watch.take(receivedFrames: 240_000, peak: 9_000)
        #expect(watch.reportsToFirstSound == 5)
        #expect(watch.endedSilentReports == 3)
    }

    @Test func soundAtOnceIsTheFirstReport() {
        var watch = SilenceWatch()
        _ = watch.take(receivedFrames: 240_000, peak: 9_000)
        #expect(watch.reportsToFirstSound == 1)
    }
}
