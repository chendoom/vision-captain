// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Synchronization
import Testing
@testable import VisionHDMICore

/// A consumer slower than its source must be handed the newest item and hold
/// no backlog: frames waiting for the main thread on their way to the curved
/// or 3D screen.
struct NewestSlotTests {
    /// Counts how many frames are alive at once, as a held pixel buffer would be.
    private final class Counts: Sendable {
        let alive = Mutex(0)
        func born() { alive.withLock { $0 += 1 } }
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

    @Test func onlyTheFirstItemAsksForATurn() {
        let slot = NewestSlot<Int>()
        #expect(slot.put(1))
        #expect(!slot.put(2))
        #expect(!slot.put(3))
    }

    @Test func aSlowConsumerGetsTheNewestAndOlderOnesAreLetGo() {
        let counts = Counts()
        let slot = NewestSlot<Frame>()
        var turnsAsked = 0
        // 100 frames come before the consumer's turn.
        for number in 1...100 {
            if slot.put(Frame(number, counts: counts)) { turnsAsked += 1 }
            #expect(counts.alive.withLock { $0 } == 1)
        }
        #expect(turnsAsked == 1)
        #expect(slot.take()?.number == 100)
        #expect(counts.alive.withLock { $0 } == 0)
        #expect(slot.take() == nil)
    }

    @Test func afterATurnTheNextItemAsksForAnother() {
        let slot = NewestSlot<Int>()
        #expect(slot.put(1))
        #expect(slot.take() == 1)
        #expect(slot.put(2))
        #expect(!slot.put(3))
        #expect(slot.take() == 3)
    }

    /// The viewer closes with a frame waiting: the turn already asked for finds nothing.
    @Test func clearingLetsTheWaitingItemGo() {
        let counts = Counts()
        let slot = NewestSlot<Frame>()
        #expect(slot.put(Frame(1, counts: counts)))
        slot.clear()
        #expect(counts.alive.withLock { $0 } == 0)
        #expect(slot.take() == nil)
        // Opened again: the first frame asks for a turn as before.
        #expect(slot.put(Frame(2, counts: counts)))
        #expect(slot.take()?.number == 2)
    }

    /// A turn asked for before a clear runs after a newer frame came: it takes
    /// that frame, and the turn the newer frame asked for finds nothing.
    @Test func aTurnFromBeforeAClearTakesWhatIsThereOnce() {
        let slot = NewestSlot<Int>()
        #expect(slot.put(1))
        slot.clear()
        #expect(slot.put(2))
        #expect(slot.take() == 2)
        #expect(slot.take() == nil)
    }

    @Test func manyThreadsPuttingNeverHoldMoreThanOne() async {
        let counts = Counts()
        let slot = NewestSlot<Frame>()
        let turns = Mutex(0)
        let taken = Mutex(0)
        await withTaskGroup(of: Void.self) { group in
            for writer in 0..<8 {
                group.addTask {
                    for number in 0..<500 {
                        if slot.put(Frame(writer * 1_000 + number, counts: counts)) { turns.withLock { $0 += 1 } }
                        if number % 50 == 0, slot.take() != nil { taken.withLock { $0 += 1 } }
                    }
                }
            }
        }
        // Every turn asked for had an item to take, or still has.
        let left = slot.take() == nil ? 0 : 1
        #expect(turns.withLock { $0 } == taken.withLock { $0 } + left)
        #expect(counts.alive.withLock { $0 } == 0)
    }
}
