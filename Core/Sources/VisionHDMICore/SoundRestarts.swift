// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
/// Decides when the capture viewer starts the Mac's sound again because it
/// comes in gulps, and how much of it: see `CaptureViewerModel.judge`, which
/// tells it each report and does what it says. A restart is a gap in the
/// sound itself, so the more that have failed, the surer it waits to be and
/// the longer it leaves between them.
public struct SoundRestarts: Sendable {
    /// What a restart starts again.
    public enum Renewal: Sendable, Equatable {
        case connection
        case connectionAndOutput

        public var words: String {
            switch self {
            case .connection: "the sound's connection"
            case .connectionAndOutput: "the sound's connection and its output"
            }
        }
    }

    /// What one report came to: lines for the diary, in order, and then what to start again, if anything.
    public struct Verdict: Sendable, Equatable {
        public var notes: [String] = []
        public var restart: Renewal?
    }

    /// Reports in a row in which the sound came in gulps.
    private var gulpingReports = 0
    private var lastRestart: ContinuousClock.Instant?
    /// What the last restart renewed, until the report after it says whether it helped.
    private var restartToJudge: Renewal?
    private var reportsSinceRestart = 0
    /// Restarts one after the other that didn't help.
    private var failedRestarts = 0
    /// Whether the Mac's desktop was showing in the Vision Pro at the last
    /// report, and whether the sound came in gulps while it was.
    private var desktopWasShowing = false
    private var gulpedWithDesktop = false
    private var notedDesktopGulps = false

    public init() {}

    /// As the viewer opens: nothing is remembered from the last time.
    public mutating func reset() {
        gulpingReports = 0
        lastRestart = nil
        restartToJudge = nil
        failedRestarts = 0
        desktopWasShowing = false
        gulpedWithDesktop = false
        notedDesktopGulps = false
    }

    /// One report of the sound.
    /// - Parameters:
    ///   - gulping: The sound came in gulps this report.
    ///   - longGaps: Its waits of over 30 ms between pieces, for the notes.
    ///   - desktop: The Mac's link for Mac Virtual Display is up.
    ///   - inDatagrams: The sound comes without resends.
    ///   - allowed: Starting again is switched on.
    ///   - playing: The Mac's sound is playing.
    ///   - justClosed: The Mac's desktop closed a short while ago, so its link may still be up.
    public mutating func take(
        gulping: Bool, longGaps: Int, desktop: Bool, inDatagrams: Bool, allowed: Bool, playing: Bool, justClosed: Bool,
        now: ContinuousClock.Instant
    ) -> Verdict {
        var verdict = Verdict()
        if let renewed = restartToJudge {
            reportsSinceRestart += 1
            // The first report after it still has the restart's own gap in it.
            if reportsSinceRestart >= 2 {
                verdict.notes.append(gulping
                    ? "Starting \(renewed.words) again didn't help: \(longGaps) waits over 30 ms in the last 5 s"
                    : "Starting \(renewed.words) again cured it: \(longGaps) waits over 30 ms in the last 5 s")
                restartToJudge = nil
                failedRestarts = gulping ? failedRestarts + 1 : 0
            }
        }
        gulpingReports = gulping ? gulpingReports + 1 : 0
        // Sent without resends there is no connection to go bad: gulps are
        // only the radio's, and a restart is a gap for nothing.
        if inDatagrams {
            gulpingReports = 0
            desktopWasShowing = desktop
            return verdict
        }
        if desktop {
            desktopWasShowing = true
            if gulping {
                gulpedWithDesktop = true
                if !notedDesktopGulps {
                    notedDesktopGulps = true
                    verdict.notes.append("The sound comes in gulps while the Mac's link for Mac Virtual Display is up (\(longGaps) waits over 30 ms in 5 s): it's steadier once that has gone")
                }
            }
            return verdict
        }
        if desktopWasShowing {
            desktopWasShowing = false
            notedDesktopGulps = false
            gulpedWithDesktop = false
            failedRestarts = 0
            if allowed, playing, restartToJudge == nil {
                lastRestart = now
                gulpingReports = 0
                reportsSinceRestart = 0
                restartToJudge = .connection
                verdict.notes.append("The Mac's link for Mac Virtual Display has gone: starting the sound's connection again")
                verdict.restart = .connection
                return verdict
            }
        }
        // A restart is a gap in the sound itself, so the more that have failed,
        // the surer it waits to be and the longer it leaves between them.
        // For a minute after the desktop closed, every report of gulps is worth a try.
        let quick = justClosed || failedRestarts < 3
        let wait: Duration = quick ? .zero : failedRestarts < 6 ? .seconds(45) : .seconds(300)
        guard allowed, gulpingReports >= (quick ? 1 : 2), restartToJudge == nil, playing else { return verdict }
        if let lastRestart, lastRestart.duration(to: now) < wait { return verdict }
        // The connection alone three times; then the output too, every other time.
        let whole = !justClosed && failedRestarts >= 3 && failedRestarts % 2 == 1
        let renewal = whole ? Renewal.connectionAndOutput : .connection
        lastRestart = now
        gulpingReports = 0
        reportsSinceRestart = 0
        restartToJudge = renewal
        verdict.notes.append("The sound came in gulps (\(longGaps) waits over 30 ms in 5 s): starting \(renewal.words) again")
        verdict.restart = renewal
        return verdict
    }
}
