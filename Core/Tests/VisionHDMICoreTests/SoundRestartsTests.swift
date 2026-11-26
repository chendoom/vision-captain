// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// When the capture viewer starts the Mac's sound again because it comes in
/// gulps: at once a few times, then less and less often, and never while it
/// could not help.
struct SoundRestartsTests {
    private let start = ContinuousClock.now

    /// One report, `seconds` after the start; they come every 5 s.
    private func report(
        _ restarts: inout SoundRestarts, at seconds: Int, gulping: Bool, desktop: Bool = false, inDatagrams: Bool = false,
        allowed: Bool = true, playing: Bool = true, justClosed: Bool = false
    ) -> SoundRestarts.Verdict {
        restarts.take(
            gulping: gulping, longGaps: gulping ? 12 : 0, desktop: desktop, inDatagrams: inDatagrams, allowed: allowed, playing: playing,
            justClosed: justClosed, now: start + .seconds(seconds))
    }

    /// Reports of gulps every 5 s from `from`, until `seconds`: when a restart was asked for, and of what.
    private func restartsWhileGulping(_ restarts: inout SoundRestarts, from: Int = 0, until seconds: Int) -> [(at: Int, of: SoundRestarts.Renewal)] {
        var asked: [(Int, SoundRestarts.Renewal)] = []
        for at in stride(from: from, to: seconds, by: 5) {
            if let renewal = report(&restarts, at: at, gulping: true).restart { asked.append((at, renewal)) }
        }
        return asked
    }

    @Test func cleanSoundIsLeftAlone() {
        var restarts = SoundRestarts()
        for at in stride(from: 0, to: 600, by: 5) {
            #expect(report(&restarts, at: at, gulping: false) == SoundRestarts.Verdict())
        }
    }

    @Test func theFirstReportOfGulpsStartsTheConnectionAgain() {
        var restarts = SoundRestarts()
        let verdict = report(&restarts, at: 0, gulping: true)
        #expect(verdict.restart == .connection)
        #expect(verdict.notes == ["The sound came in gulps (12 waits over 30 ms in 5 s): starting the sound's connection again"])
    }

    /// The report after a restart has the restart's own gap in it, so the one after that judges it.
    @Test func aRestartIsJudgedAtTheSecondReportAfterIt() {
        var restarts = SoundRestarts()
        #expect(report(&restarts, at: 0, gulping: true).restart == .connection)
        #expect(report(&restarts, at: 5, gulping: true) == SoundRestarts.Verdict())
        let cured = report(&restarts, at: 10, gulping: false)
        #expect(cured.restart == nil)
        #expect(cured.notes == ["Starting the sound's connection again cured it: 0 waits over 30 ms in the last 5 s"])
    }

    @Test func aRestartThatDidNotHelpIsSaidAndTriedAgainAtOnce() {
        var restarts = SoundRestarts()
        #expect(report(&restarts, at: 0, gulping: true).restart == .connection)
        #expect(report(&restarts, at: 5, gulping: true) == SoundRestarts.Verdict())
        let again = report(&restarts, at: 10, gulping: true)
        #expect(again.restart == .connection)
        #expect(again.notes == [
            "Starting the sound's connection again didn't help: 12 waits over 30 ms in the last 5 s",
            "The sound came in gulps (12 waits over 30 ms in 5 s): starting the sound's connection again",
        ])
    }

    /// The limit: three tries of the connection alone 10 s apart, then one
    /// every 45 s or so with the output too every other time, then one every
    /// five minutes. Sound that never comes good is not restarted without end.
    @Test func restartsThatKeepFailingComeLessAndLessOften() {
        var restarts = SoundRestarts()
        let asked = restartsWhileGulping(&restarts, until: 1_200)
        #expect(asked.map(\.at) == [0, 10, 20, 65, 110, 155, 455, 755, 1_055])
        #expect(asked.map(\.of) == [
            .connection, .connection, .connection,
            .connectionAndOutput, .connection, .connectionAndOutput,
            .connection, .connectionAndOutput, .connection,
        ])
    }

    @Test func aCureForgetsTheFailuresBeforeIt() {
        var restarts = SoundRestarts()
        #expect(restartsWhileGulping(&restarts, until: 70).map(\.at) == [0, 10, 20, 65])
        // The fourth, of the output too, cures it.
        #expect(report(&restarts, at: 70, gulping: false).restart == nil)
        #expect(report(&restarts, at: 75, gulping: false).notes == ["Starting the sound's connection and its output again cured it: 0 waits over 30 ms in the last 5 s"])
        // Gulps again later: quick tries of the connection alone, as at first.
        let asked = restartsWhileGulping(&restarts, from: 80, until: 105)
        #expect(asked.map(\.at) == [80, 90, 100])
        #expect(asked.allSatisfy { $0.of == .connection })
    }

    @Test func nothingIsStartedAgainWhenSwitchedOffOrWithNoSoundPlaying() {
        var off = SoundRestarts()
        var silent = SoundRestarts()
        for at in stride(from: 0, to: 120, by: 5) {
            #expect(report(&off, at: at, gulping: true, allowed: false) == SoundRestarts.Verdict())
            #expect(report(&silent, at: at, gulping: true, playing: false) == SoundRestarts.Verdict())
        }
    }

    /// Sent without resends there is no connection to go bad.
    @Test func nothingIsStartedAgainForSoundInDatagrams() {
        var restarts = SoundRestarts()
        for at in stride(from: 0, to: 120, by: 5) {
            #expect(report(&restarts, at: at, gulping: true, inDatagrams: true) == SoundRestarts.Verdict())
        }
        // Once it comes the usual way again, gulps are acted on as at first.
        #expect(report(&restarts, at: 120, gulping: true).restart == .connection)
    }

    /// While the Mac's link for Mac Virtual Display is up a new connection
    /// changes nothing: it is said once and nothing is restarted.
    @Test func gulpsWhileTheDesktopLinkIsUpAreSaidOnceAndNotRestarted() {
        var restarts = SoundRestarts()
        let first = report(&restarts, at: 0, gulping: true, desktop: true)
        #expect(first.restart == nil)
        #expect(first.notes == ["The sound comes in gulps while the Mac's link for Mac Virtual Display is up (12 waits over 30 ms in 5 s): it's steadier once that has gone"])
        for at in stride(from: 5, to: 120, by: 5) {
            #expect(report(&restarts, at: at, gulping: true, desktop: true) == SoundRestarts.Verdict())
        }
    }

    @Test func theConnectionIsStartedAgainAsSoonAsTheDesktopLinkGoes() {
        var restarts = SoundRestarts()
        #expect(report(&restarts, at: 0, gulping: false, desktop: true) == SoundRestarts.Verdict())
        // Gone, and the sound not even in gulps this report.
        let gone = report(&restarts, at: 5, gulping: false, justClosed: true)
        #expect(gone.restart == .connection)
        #expect(gone.notes == ["The Mac's link for Mac Virtual Display has gone: starting the sound's connection again"])
        // Not again for the same going.
        #expect(report(&restarts, at: 10, gulping: false, justClosed: true) == SoundRestarts.Verdict())
        #expect(report(&restarts, at: 15, gulping: false, justClosed: true).restart == nil)
    }

    @Test func theDesktopLinkGoingStartsNothingWhenSwitchedOff() {
        var restarts = SoundRestarts()
        #expect(report(&restarts, at: 0, gulping: true, desktop: true, allowed: false).restart == nil)
        #expect(report(&restarts, at: 5, gulping: true, allowed: false, justClosed: true) == SoundRestarts.Verdict())
    }

    /// For a while after the desktop closes its link may still be up, so
    /// every judged report of gulps is worth another try of the connection,
    /// however many have failed, and never of the output.
    @Test func justAfterTheDesktopClosesEveryFailureIsTriedAgainAtOnce() {
        var restarts = SoundRestarts()
        #expect(report(&restarts, at: 0, gulping: true, desktop: true).restart == nil)
        var asked: [Int] = []
        for at in stride(from: 5, to: 80, by: 5) {
            let verdict = report(&restarts, at: at, gulping: true, justClosed: true)
            if let renewal = verdict.restart {
                #expect(renewal == .connection)
                asked.append(at)
            }
        }
        #expect(asked == [5, 15, 25, 35, 45, 55, 65, 75])
    }

    /// Failures from before the desktop showed are forgotten when it goes.
    @Test func theDesktopLinkGoingForgetsEarlierFailures() {
        var restarts = SoundRestarts()
        #expect(restartsWhileGulping(&restarts, until: 60).map(\.at) == [0, 10, 20])
        #expect(report(&restarts, at: 60, gulping: true, desktop: true).restart == nil)
        #expect(report(&restarts, at: 65, gulping: true).restart == .connection)
        // Quick again, three in all with the one at 65, though the minute
        // after the desktop closed is not claimed here.
        let asked = restartsWhileGulping(&restarts, from: 70, until: 100)
        #expect(asked.map(\.at) == [75, 85])
    }

    /// Opening the viewer again starts with nothing remembered.
    @Test func resetForgetsFailuresAndARestartNotYetJudged() {
        var restarts = SoundRestarts()
        #expect(restartsWhileGulping(&restarts, until: 70).map(\.at) == [0, 10, 20, 65])
        restarts.reset()
        let verdict = report(&restarts, at: 70, gulping: true)
        #expect(verdict.restart == .connection)
        #expect(verdict.notes.count == 1)
    }
}
