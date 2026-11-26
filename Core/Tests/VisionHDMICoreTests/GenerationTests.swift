// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// Work begun before a restart must not be acted on after it: the capture
/// viewer's openings and closings, and Smooth motion's changes of picture size.
struct GenerationTests {
    @Test func workBegunInThisGenerationIsCurrent() {
        var runs = Generation()
        let run = runs.advance()
        #expect(runs.isCurrent(run))
        #expect(runs.number == run)
    }

    /// A callback from before a restart comes back after it: the viewer was
    /// closed and opened again while a question to the person was still up.
    @Test func aCallbackFromBeforeARestartIsStale() {
        var runs = Generation()
        let first = runs.advance()
        // Closed, then opened again.
        runs.advance()
        let second = runs.advance()
        #expect(!runs.isCurrent(first))
        #expect(runs.isCurrent(second))
    }

    /// Closed while a start was still waiting: the start does nothing more.
    @Test func aStartStillWaitingAtTheStopIsStale() {
        var runs = Generation()
        let start = runs.advance()
        runs.advance()
        #expect(!runs.isCurrent(start))
    }

    /// Opened and closed many times at once: only the last start counts, and
    /// none after the last stop.
    @Test func rapidStartsAndStopsLeaveOnlyTheLastStartCurrent() {
        var runs = Generation()
        var starts: [Int] = []
        for _ in 0..<50 {
            starts.append(runs.advance())
            runs.advance()
        }
        #expect(starts.allSatisfy { !runs.isCurrent($0) })
        let last = runs.advance()
        #expect(starts.allSatisfy { !runs.isCurrent($0) })
        #expect(runs.isCurrent(last))
        #expect(Set(starts).count == starts.count)
    }

    /// The picture's size changes while a frame is being made or a processor
    /// started for the old size: what comes back is for a size that's gone.
    @Test func workForASizeThatChangedMeanwhileIsStale() {
        var sizes = Generation()
        let making = sizes.number
        #expect(sizes.isCurrent(making))
        // The size changes: Smooth motion starts afresh.
        sizes.advance()
        #expect(!sizes.isCurrent(making))
        // Work begun since is kept.
        let next = sizes.number
        #expect(sizes.isCurrent(next))
    }
}
