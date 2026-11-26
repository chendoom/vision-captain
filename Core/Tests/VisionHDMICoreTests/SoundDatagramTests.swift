// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation
import Testing
@testable import VisionHDMICore

/// The sound sent once, in sealed and numbered pieces (20 Nov 2026).
struct SoundDatagramTests {
    private let key = SymmetricKey(size: .bits256)

    private func sound(frames: Int, from first: Int = 0) -> Data {
        Data((0..<(frames * 4)).map { UInt8(truncatingIfNeeded: first + $0) })
    }

    private func asMonoAndBack(_ pcm: Data) -> Data { SoundDatagram.stereo(SoundDatagram.mono(pcm)) }

    @Test func aPieceComesBackAsItWentInWithItsCopiesInMono() throws {
        let pcm = sound(frames: 128, from: 5)
        let covers: [SoundDatagram.Cover] = [(1_664, sound(frames: 128, from: 1)), (1_280, sound(frames: 128, from: 2)), (768, sound(frames: 128, from: 3))]
        let sealed = try #require(SoundDatagram.seal(sequence: 7, position: 1_792, pcm: pcm, covers: covers, times: (4_000_000_000, 12), key: key))
        // The piece, three copies in mono with their places, the number, the place, the Mac's two times, the count and the seal: one packet's worth.
        #expect(sealed.count == 8 + 8 + 8 + 1 + 3 * (4 + 256) + 512 + 16)
        #expect(SoundDatagram.open(sealed, key: key)?.times.got == 4_000_000_000)
        #expect(SoundDatagram.open(sealed, key: key)?.times.sent == 12)
        #expect(sealed.count < 1_400)
        let opened = try #require(SoundDatagram.open(sealed, key: key))
        #expect(opened.sequence == 7)
        #expect(opened.position == 1_792)
        #expect(opened.pcm == pcm)
        #expect(opened.covers.map(\.position) == [1_664, 1_280, 768])
        #expect(opened.covers.map(\.pcm) == covers.map { asMonoAndBack($0.pcm) })
        // The first piece of a stream has none before it.
        let first = try #require(SoundDatagram.seal(sequence: 0, position: 0, pcm: pcm, key: key))
        #expect(SoundDatagram.open(first, key: key)?.covers.isEmpty == true)
    }

    @Test func monoIsTheTwoSidesAveragedAndComesBackOnBoth() {
        var stereo = Data()
        for value in [Int16(1_000), 3_000, -200, -400] { withUnsafeBytes(of: value.littleEndian) { stereo.append(contentsOf: $0) } }
        let mono = SoundDatagram.mono(stereo)
        #expect(mono.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } == [2_000, -300])
        #expect(SoundDatagram.stereo(mono).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } == [2_000, 2_000, -300, -300])
    }

    @Test func aPieceSealedWithAnotherKeyOrChangedOnTheWayIsRefused() throws {
        var sealed = try #require(SoundDatagram.seal(sequence: 1, position: 0, pcm: sound(frames: 16), key: key))
        #expect(SoundDatagram.open(sealed, key: SymmetricKey(size: .bits256)) == nil)
        sealed[20] ^= 1
        #expect(SoundDatagram.open(sealed, key: key) == nil)
        #expect(SoundDatagram.open(Data(count: 10), key: key) == nil)
    }

    /// The piece numbered `index`, 128 frames, each with its own sound.
    private func piece(_ index: Int) -> Data { sound(frames: 128, from: index * 7 + 1) }

    /// Sends pieces 0 to `count - 1` as the Mac does, each with its copies of
    /// the pieces 1, 4 and 8 before it, leaving out `lost`. What's handed on.
    private func played(count: Int, lost: Set<Int>, order: inout SoundDatagramOrder) -> Data {
        var out = Data()
        for index in 0..<count where !lost.contains(index) {
            let covers = SoundDatagram.coverBack.filter { $0 <= index }.map { (position: UInt64((index - $0) * 128), pcm: piece(index - $0)) }
            if let sound = order.take(position: UInt64(index * 128), pcm: piece(index), covers: covers) { out.append(sound) }
        }
        return out
    }

    private func all(_ count: Int) -> Data { (0..<count).reduce(Data()) { $0 + piece($1) } }

    @Test func piecesThatFollowOnPassStraightThrough() {
        var order = SoundDatagramOrder()
        let first = order.take(position: 5_000, pcm: sound(frames: 256))
        let second = order.take(position: 5_256, pcm: sound(frames: 256, from: 9))
        let counts = order.takeCounts()
        #expect(first == sound(frames: 256))
        #expect(second == sound(frames: 256, from: 9))
        #expect(counts == (0, 0, 0))
    }

    @Test func nothingLostNothingHeldAndNoCopyPlayed() {
        var order = SoundDatagramOrder()
        #expect(played(count: 40, lost: [], order: &order) == all(40))
        #expect(order.takeCounts() == (0, 0, 0))
    }

    @Test func aLostPieceIsMadeGoodByTheNextOne() {
        var order = SoundDatagramOrder()
        #expect(played(count: 40, lost: [10], order: &order) == all(40))
        #expect(order.takeCounts() == (0, 128, 0))
    }

    @Test func eightLostInARowAreAllMadeGood() {
        var order = SoundDatagramOrder()
        #expect(played(count: 40, lost: Set(10..<18), order: &order) == all(40))
        #expect(order.takeCounts() == (0, 8 * 128, 0))
    }

    @Test func aSecondGapWhileTheFirstIsBeingMendedIsMadeGoodToo() {
        var order = SoundDatagramOrder()
        #expect(played(count: 60, lost: [10, 11, 12, 14, 15, 20, 21, 22, 23], order: &order) == all(60))
        #expect(order.takeCounts().lostFrames == 0)
    }

    @Test func nineLostInARowLeaveOnePieceOfSilence() {
        var order = SoundDatagramOrder()
        // Piece 10's copies were in 11, 14 and 18, all lost.
        let expected = (0..<40).reduce(Data()) { $0 + ($1 == 10 ? Data(count: 512) : piece($1)) }
        #expect(played(count: 40, lost: Set(10..<19), order: &order) == expected)
        #expect(order.takeCounts() == (128, 8 * 128, 0))
    }

    @Test func soundPastAGapWaitsNoLongerThanTheLastCopyCouldCome() {
        var order = SoundDatagramOrder()
        _ = order.take(position: 0, pcm: piece(0))
        // Piece 1 never comes, and nothing brings a copy of it.
        for index in 2..<9 {
            #expect(order.take(position: UInt64(index * 128), pcm: piece(index)) == nil)
        }
        // Piece 9 would have carried it: with that here, the gap is given up.
        let taken = order.take(position: 9 * 128, pcm: piece(9))
        #expect(taken == (1..<10).reduce(Data()) { $0 + ($1 == 1 ? Data(count: 512) : piece($1)) })
        #expect(order.takeCounts() == (128, 0, 0))
    }

    @Test func aPieceThatComesAfterItsPlaceHasGoneIsLeftOut() {
        var order = SoundDatagramOrder()
        _ = order.take(position: 0, pcm: piece(0))
        _ = order.take(position: 128, pcm: piece(1))
        let late = order.take(position: 0, pcm: piece(0))
        #expect(late == nil)
        #expect(order.takeCounts() == (0, 0, 1))
    }

    @Test func piecesOutOfOrderAreHandedOnInOrder() {
        var order = SoundDatagramOrder()
        _ = order.take(position: 0, pcm: piece(0))
        #expect(order.take(position: 256, pcm: piece(2)) == nil)
        #expect(order.take(position: 128, pcm: piece(1)) == piece(1) + piece(2))
        #expect(order.takeCounts() == (0, 0, 0))
    }

    @Test func aLongJumpIsNotFilledWithSilence() throws {
        var order = SoundDatagramOrder()
        _ = order.take(position: 0, pcm: sound(frames: 256))
        // Over 200 ms on: the stream stalled, and silence that long would only add lag.
        let taken = order.take(position: 48_000, pcm: sound(frames: 256))
        let played = try #require(taken)
        #expect(played.count == 256 * 4)
    }
}

@Suite("Sound pieces spaced out")
struct SoundPiecePacerTests {
    @Test func fourPiecesHandedOverAtOnceLeaveOneAfterAnother() {
        var pacer = SoundPiecePacer()
        let times = (0..<4).map { _ in pacer.time(now: 10) }
        #expect(times[0] == 10)
        for index in 1..<4 {
            #expect(abs(times[index] - times[index - 1] - SoundPiecePacer.spacing) < 1e-9)
        }
        // All away before the next four come, a capture's 512 frames later.
        #expect(times[3] + SoundPiecePacer.spacing < 10 + 512 / SoundStreamFormat.sampleRate)
    }

    @Test func aPieceThatComesByItselfGoesAtOnce() {
        var pacer = SoundPiecePacer()
        _ = pacer.time(now: 10)
        #expect(pacer.time(now: 10.0027) == 10.0027)
    }

    @Test func noPieceWaitsLongerThanTheLimit() {
        var pacer = SoundPiecePacer()
        let times = (0..<40).map { _ in pacer.time(now: 10) }
        #expect(times.allSatisfy { $0 <= 10 + SoundPiecePacer.mostWait })
    }
}

/// The buffer Short holds, by how the sound comes (20 Nov 2026).
struct SoundLabBufferTests {
    @Test func shortHoldsFortyMillisecondsWithoutResendsAndEightyWithThem() {
        let lab = SoundLab()
        #expect(lab.playing(withoutResends: true) == (.manual, 40))
        #expect(lab.playing(withoutResends: false) == (.short, 80))
    }

    @Test func aBufferChosenInTheTestsIsLeftAlone() {
        var lab = SoundLab()
        lab.buffer = .manual
        lab.manualMilliseconds = 20
        #expect(lab.playing(withoutResends: true) == (.manual, 20))
        lab.buffer = .long
        #expect(lab.playing(withoutResends: true).buffer == .long)
    }
}

struct SoundArrivalWatchTests {
    /// Pieces 128 frames apart are due 2.67 ms apart: about 27 tenths.
    @Test func aWaitThatLeftTheMacLateIsTheMacs() {
        var watch = SoundArrivalWatch()
        watch.take(sequence: 10, got: 1_000, sent: 1_020, arrived: 5.000)
        // The next piece: its sound reached the app 35 ms after the last, sent at once, here 36 ms after.
        watch.take(sequence: 11, got: 1_350, sent: 1_370, arrived: 5.036)
        let report = watch.takeReport()
        #expect(report.long == 1)
        #expect(report.fromMac == 1)
        #expect(report.longest == SoundArrivalWatch.Wait(milliseconds: 36, stickLate: 32, appLate: 0, wayLate: 1, missing: 0))
        #expect(watch.takeReport().long == 0)
    }

    @Test func aWaitAfterLeavingOnTimeIsTheWays() {
        var watch = SoundArrivalWatch()
        watch.take(sequence: 10, got: 1_000, sent: 1_020, arrived: 5.000)
        watch.take(sequence: 11, got: 1_027, sent: 1_047, arrived: 5.040)
        let report = watch.takeReport()
        #expect(report.long == 1)
        #expect(report.fromMac == 0)
        #expect(report.longest?.wayLate == 37)
        #expect(report.longest?.stickLate == 0)
    }

    @Test func theAppHoldingAPieceIsTheMacs() {
        var watch = SoundArrivalWatch()
        watch.take(sequence: 10, got: 1_000, sent: 1_020, arrived: 5.000)
        // Got on time, sent 40 ms after the last.
        watch.take(sequence: 11, got: 1_027, sent: 1_420, arrived: 5.041)
        let report = watch.takeReport()
        #expect(report.fromMac == 1)
        #expect(report.longest?.appLate == 37)
    }

    @Test func lostPiecesBetweenAreNobodysWaitAndTheClockMayWrap() {
        var watch = SoundArrivalWatch()
        watch.take(sequence: 10, got: UInt32.max - 100, sent: UInt32.max - 80, arrived: 5.000)
        // Twelve pieces on, 32 ms later on both clocks: eleven were lost, nothing was late.
        watch.take(sequence: 22, got: 219, sent: 239, arrived: 5.032)
        let report = watch.takeReport()
        #expect(report.long == 1)
        #expect(report.longest?.missing == 11)
        #expect(report.longest?.stickLate == 0)
        #expect(report.longest?.wayLate == 0)
        #expect(report.fromMac == 0)
        // An old piece arriving late changes nothing.
        watch.take(sequence: 15, got: 0, sent: 0, arrived: 5.100)
        #expect(watch.takeReport().long == 0)
    }

    @Test func piecesAtTheirUsualSpacingAreNoWait() {
        var watch = SoundArrivalWatch()
        for index in 0..<50 {
            watch.take(sequence: UInt64(index), got: UInt32(index * 27), sent: UInt32(index * 27 + 5), arrived: Double(index) * 0.00267)
        }
        var even = SoundArrivalWatch.Report()
        even.longestBetweenSends = 3
        #expect(watch.takeReport() == even)
    }

    @Test func piecesSentBackToBackAreCounted() {
        var watch = SoundArrivalWatch()
        // Three sent within half a millisecond, then one 8 ms on.
        watch.take(sequence: 1, got: 0, sent: 100, arrived: 1.000)
        watch.take(sequence: 2, got: 27, sent: 102, arrived: 1.001)
        watch.take(sequence: 3, got: 54, sent: 105, arrived: 1.002)
        watch.take(sequence: 4, got: 81, sent: 185, arrived: 1.010)
        // One after a lost piece isn't judged: its neighbour never came.
        watch.take(sequence: 6, got: 135, sent: 186, arrived: 1.011)
        let report = watch.takeReport()
        #expect(report.sentTogether == 2)
        #expect(report.longestBetweenSends == 8)
    }
}
