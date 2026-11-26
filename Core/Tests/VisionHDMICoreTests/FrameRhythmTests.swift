// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

@Suite struct FrameRhythmTests {
    /// A picture whose brightness is `level` everywhere, plus a little pattern.
    private func picture(_ level: Int) -> [UInt8] {
        (0..<64).map { UInt8(clamping: level + $0 % 4) }
    }

    @Test func aThirtyFpsGameGetsAFrameBetweenEachPair() {
        var rhythm = FrameRhythm()
        // Each picture twice, as a console sends a 30 fps game at 60 Hz.
        var verdicts: [FrameRhythm.Verdict] = []
        for level in stride(from: 100, to: 140, by: 8) {
            verdicts.append(rhythm.next(picture(level)))
            verdicts.append(rhythm.next(picture(level)))
        }
        #expect(verdicts.first == .new(framesApart: 1, makeBetween: false))
        #expect(verdicts.filter { $0 == .repeated }.count == 5)
        #expect(verdicts.filter { $0 == .new(framesApart: 2, makeBetween: true) }.count == 4)
    }

    @Test func aSixtyFpsGamePassesThrough() {
        var rhythm = FrameRhythm()
        let verdicts = stride(from: 100, to: 160, by: 6).map { rhythm.next(picture($0)) }
        #expect(verdicts.dropFirst().allSatisfy { $0 == .new(framesApart: 1, makeBetween: false) })
    }

    @Test func aSceneCutIsNotBlended() {
        var rhythm = FrameRhythm()
        _ = rhythm.next(picture(20))
        _ = rhythm.next(picture(20))
        #expect(rhythm.next(picture(200)) == .new(framesApart: 2, makeBetween: false))
    }

    @Test func otherRhythmsPassThrough() {
        var rhythm = FrameRhythm()
        _ = rhythm.next(picture(100))
        _ = rhythm.next(picture(100))
        _ = rhythm.next(picture(100))
        // Three apart, a 20 fps game: Apple's evenly spaced frames don't fit.
        #expect(rhythm.next(picture(110)) == .new(framesApart: 3, makeBetween: false))
    }

    @Test func aResetStartsAgain() {
        var rhythm = FrameRhythm()
        _ = rhythm.next(picture(100))
        _ = rhythm.next(picture(100))
        rhythm.reset()
        #expect(rhythm.next(picture(110)) == .new(framesApart: 1, makeBetween: false))
        // A grid of another size is a new start too.
        #expect(rhythm.next([1, 2, 3]) == .new(framesApart: 1, makeBetween: false))
    }
}
