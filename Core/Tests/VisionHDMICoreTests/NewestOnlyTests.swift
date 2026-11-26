// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization
import Testing
@testable import VisionHDMICore

/// A worker slower than its source must not build a backlog: the depth model
/// when its inference is slower than the capture.
struct NewestOnlyTests {
    /// Counts how many frames are alive at once, as a held pixel buffer would be.
    private final class Counts: Sendable {
        let alive = Mutex(0)
        let mostAlive = Mutex(0)
        let worked = Mutex<[Int]>([])

        func born() {
            let now = alive.withLock { value -> Int in
                value += 1
                return value
            }
            mostAlive.withLock { $0 = max($0, now) }
        }

        func died() { alive.withLock { $0 -= 1 } }
    }

    private final class Frame: Sendable {
        let number: Int
        let counts: Counts

        init(_ number: Int, counts: Counts) {
            self.number = number
            self.counts = counts
            counts.born()
        }

        deinit { counts.died() }
    }

    private func settle(_ queue: DispatchQueue) async {
        // Twice: the work may put one more block on the queue.
        for _ in 0..<2 {
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume() }
            }
        }
    }

    @Test func slowWorkHoldsAtMostTwoFramesAndSkipsToTheNewest() async {
        let counts = Counts()
        let queue = DispatchQueue(label: "NewestOnlyTests.slow")
        let slot = NewestOnly<Frame>(queue: queue) { frame in
            // Inference much slower than the frames come.
            Thread.sleep(forTimeInterval: 0.05)
            counts.worked.withLock { $0.append(frame.number) }
        }
        slot.start()
        // 200 frames, 1 ms apart: 200 ms of capture against 50 ms a guess.
        for number in 1...200 {
            slot.offer(Frame(number, counts: counts))
            try? await Task.sleep(for: .milliseconds(1))
        }
        while counts.worked.withLock({ $0.last }) != 200 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        await settle(queue)

        let worked = counts.worked.withLock { $0 }
        // One under way and one waiting, plus the one being offered before it replaces the waiting one.
        #expect(counts.mostAlive.withLock { $0 } <= 3)
        #expect(worked.count < 40)
        #expect(worked == worked.sorted())
        #expect(worked.last == 200)
        #expect(counts.alive.withLock { $0 } == 0)
    }

    @Test func stopTakesEffectAtOnceAndLetsTheWaitingFrameGo() async {
        let counts = Counts()
        let queue = DispatchQueue(label: "NewestOnlyTests.stop")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let slot = NewestOnly<Frame>(queue: queue) { frame in
            counts.worked.withLock { $0.append(frame.number) }
            started.signal()
            release.wait()
        }
        slot.start()
        slot.offer(Frame(1, counts: counts))
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                started.wait()
                continuation.resume()
            }
        }
        // The first is under way and blocked. These wait in the one slot.
        slot.offer(Frame(2, counts: counts))
        slot.offer(Frame(3, counts: counts))
        #expect(counts.alive.withLock { $0 } == 2)

        // Stop doesn't wait behind the work under way.
        slot.stop()
        #expect(!slot.isOn)
        #expect(counts.alive.withLock { $0 } == 1)
        slot.offer(Frame(4, counts: counts))
        #expect(counts.alive.withLock { $0 } == 1)

        release.signal()
        await settle(queue)
        #expect(counts.worked.withLock { $0 } == [1])
        #expect(counts.alive.withLock { $0 } == 0)
    }

    @Test func otherWorkOnTheQueueRunsBetweenFrames() async {
        let queue = DispatchQueue(label: "NewestOnlyTests.between")
        let order = Mutex<[String]>([])
        let first = DispatchSemaphore(value: 0)
        let slot = NewestOnly<Int>(queue: queue) { number in
            order.withLock { $0.append("frame \(number)") }
            if number == 1 {
                first.signal()
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        slot.start()
        slot.offer(1)
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                first.wait()
                continuation.resume()
            }
        }
        // A setting changed while the first frame is being worked on, then a frame.
        queue.async { order.withLock { $0.append("setting") } }
        slot.offer(2)
        while order.withLock({ $0.count }) < 3 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(order.withLock { $0 } == ["frame 1", "setting", "frame 2"])
    }

    @Test func startingAgainAfterStopTakesFrames() async {
        let queue = DispatchQueue(label: "NewestOnlyTests.again")
        let worked = Mutex<[Int]>([])
        let slot = NewestOnly<Int>(queue: queue) { number in worked.withLock { $0.append(number) } }
        slot.offer(1)
        slot.start()
        slot.offer(2)
        await settle(queue)
        slot.stop()
        slot.offer(3)
        slot.start()
        slot.offer(4)
        await settle(queue)
        #expect(worked.withLock { $0 } == [2, 4])
    }
}
