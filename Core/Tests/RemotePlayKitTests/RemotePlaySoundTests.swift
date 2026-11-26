// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import AVFAudio
import Testing
@testable import RemotePlayKit

/// The buffer for surround sound, and which sound goes where (26 Nov 2026).
@Suite struct RemotePlaySoundTests {
    /// Frames of `channels` samples each, every sample its own number from `start`.
    private func write(_ ring: ManyChannelRing, frames: Int, channels: Int, from start: Int = 0, reserveFrames: Int) {
        let samples = (0..<(frames * channels)).map { Int16(truncatingIfNeeded: start + $0) }
        samples.withUnsafeBufferPointer { ring.write($0, reserveFrames: reserveFrames) }
    }

    /// One read, as the audio thread makes it: each channel's frames.
    private func read(_ ring: ManyChannelRing, frames: Int, channels: Int) -> [[Float]] {
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        defer { list.unsafeMutablePointer.deallocate() }
        var stores: [UnsafeMutablePointer<Float>] = []
        for channel in 0..<channels {
            let store = UnsafeMutablePointer<Float>.allocate(capacity: frames)
            store.initialize(repeating: 9, count: frames)
            stores.append(store)
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: store)
        }
        defer { stores.forEach { $0.deallocate() } }
        ring.read(into: list, frames: frames)
        return stores.map { Array(UnsafeBufferPointer(start: $0, count: frames)) }
    }

    @Test func stereoAt48kPlaysThroughTheCaptureViewersBuffer() {
        #expect(RemotePlaySound.playsThroughStereoRing(channels: 2, rate: 48_000))
        #expect(!RemotePlaySound.playsThroughStereoRing(channels: 6, rate: 48_000))
        #expect(!RemotePlaySound.playsThroughStereoRing(channels: 8, rate: 48_000))
        #expect(!RemotePlaySound.playsThroughStereoRing(channels: 2, rate: 44_100))
    }

    @Test func silenceUntilTheReserveHasFilledThenEachChannelItsOwnSamples() {
        let ring = ManyChannelRing()
        ring.reset(channels: 6)
        write(ring, frames: 100, channels: 6, reserveFrames: 200)
        #expect(read(ring, frames: 50, channels: 6).allSatisfy { $0.allSatisfy { $0 == 0 } })
        write(ring, frames: 100, channels: 6, from: 600, reserveFrames: 200)
        let played = read(ring, frames: 50, channels: 6)
        // Frame f, channel c is sample f * 6 + c.
        #expect(played[0][0] == 0)
        #expect(played[5][0] == Float(5) / 32_768)
        #expect(played[2][49] == Float(49 * 6 + 2) / 32_768)
        #expect(ring.waitingFrames == 150)
    }

    @Test func runningDryIsSilenceUntilTheReserveFillsAgain() {
        let ring = ManyChannelRing()
        ring.reset(channels: 2)
        write(ring, frames: 100, channels: 2, from: 1, reserveFrames: 100)
        #expect(read(ring, frames: 80, channels: 2)[0][0] != 0)
        // 20 left and 80 asked for: dry.
        #expect(read(ring, frames: 80, channels: 2).allSatisfy { $0.allSatisfy { $0 == 0 } })
        write(ring, frames: 40, channels: 2, from: 1, reserveFrames: 100)
        #expect(read(ring, frames: 10, channels: 2)[0].allSatisfy { $0 == 0 })
        write(ring, frames: 40, channels: 2, from: 1, reserveFrames: 100)
        #expect(read(ring, frames: 10, channels: 2)[1][0] != 0)
        let counts = ring.takeCounts()
        #expect(counts.dry == 1)
        #expect(counts.received == 180)
        #expect(counts.reads == 4)
        #expect(ring.takeCounts().received == 0)
    }

    @Test func soundThatFellBehindIsLeftOutDownToOneReserve() {
        let ring = ManyChannelRing()
        ring.reset(channels: 2)
        write(ring, frames: 400, channels: 2, reserveFrames: 100)
        #expect(ring.waitingFrames == 100)
        #expect(ring.takeCounts().skipped == 300)
        // The newest hundred frames are what's left: frame 300 comes first.
        #expect(read(ring, frames: 1, channels: 2)[0][0] == Float(600) / 32_768)
    }

    @Test func itWrapsRoundItsEndWithoutLosingItsPlace() {
        // Room for 8 stereo frames.
        let ring = ManyChannelRing(capacitySamples: 16)
        ring.reset(channels: 2)
        var next = 0
        var heard: [Float] = []
        for _ in 0..<10 {
            write(ring, frames: 3, channels: 2, from: next, reserveFrames: 3)
            next += 6
            heard += read(ring, frames: 3, channels: 2)[1]
        }
        // The right channel is every odd sample, in order, none missed.
        let expected: [Float] = (0..<30).map { (index: Int) -> Float in Float(index * 2 + 1) / 32_768 }
        #expect(heard == expected)
    }

    @Test func moreThanThereIsRoomForKeepsTheNewest() {
        let ring = ManyChannelRing(capacitySamples: 16)
        ring.reset(channels: 2)
        write(ring, frames: 20, channels: 2, reserveFrames: 8)
        #expect(ring.waitingFrames == 8)
        #expect(read(ring, frames: 1, channels: 2)[0][0] == Float(24) / 32_768)
    }

    @Test func theLogLineSaysWhatTheSoundDid() {
        var counts = RemotePlaySoundCounts()
        #expect(counts.words == "sound 0 frames, ran dry 0 times, 0 ms skipped, none played, 0 ms bridged, 0 reads")
        counts.receivedFrames = 96_000
        counts.waitingLowMilliseconds = 48
        counts.waitingHighMilliseconds = 71
        counts.reads = 400
        counts.restarts = 1
        #expect(counts.words == "sound 96000 frames, ran dry 0 times, 0 ms skipped, 48 to 71 ms waiting, 0 ms bridged, 400 reads, output started again 1 times (0 refused)")
    }
}
