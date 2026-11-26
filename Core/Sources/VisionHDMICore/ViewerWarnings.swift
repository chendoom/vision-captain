// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// One thing going wrong right now while playing, for the viewer's menu and
/// the mark on the picture: the sound breaking up, the network dropping, lag.
///
/// What the main window's picture shows yellow or red (a slow link, a part
/// to buy) is not listed here: that belongs on the picture, where it can be
/// put right before playing. While playing, only what is happening now is
/// worth an alert (decided 26 Nov 2026; before that the menu listed both).
public struct ViewerWarning: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String?
    /// Red: can't play, or no sound. Otherwise yellow.
    public let isRed: Bool

    public init(id: String, title: String, detail: String?, isRed: Bool) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isRed = isRed
    }
}

/// The viewer's warnings in the order to show them: red ones first.
public func viewerWarnings(now: [ViewerWarning]) -> [ViewerWarning] {
    now.filter(\.isRed) + now.filter { !$0.isRed }
}

/// How a game streamed over the network is doing right now, as measured over
/// the last couple of seconds.
public struct StreamNow: Equatable, Sendable {
    /// Nothing has come from the console for a while.
    public var isWaiting = false
    /// The share of the picture's packets lost, 0 to 100.
    public var lostPercent = 0.0
    /// How long the console takes to answer, there and back, in milliseconds.
    public var roundTripMilliseconds = 0.0
    /// The longest wait between two frames, in milliseconds.
    public var longestFrameWaitMilliseconds = 0.0
    /// Times the sound ran out and fell silent.
    public var soundDryRuns = 0

    public init() {}

    /// Lost packets from this share up are seen as blocks or a stutter.
    public static let lossWorthSaying = 2.0
    /// An answer this slow is felt in the controller.
    public static let slowAnswerMilliseconds = 60.0
    /// A wait this long between frames is seen as a judder: six frames at 60 a second.
    public static let longFrameWaitMilliseconds = 100.0

    /// What is going wrong now, worst first; empty when all is well.
    public var warnings: [ViewerWarning] {
        var found: [ViewerWarning] = []
        if isWaiting {
            found.append(ViewerWarning(id: "stream.waiting", title: "Connection lost for now", detail: "Nothing is coming from the console. It carries on by itself if the network comes back.", isRed: true))
        }
        if lostPercent >= Self.lossWorthSaying {
            found.append(ViewerWarning(id: "stream.loss", title: "Network dropping", detail: "\(Int(lostPercent.rounded()))% of the picture is being lost on the way.", isRed: false))
        }
        if longestFrameWaitMilliseconds >= Self.longFrameWaitMilliseconds, !isWaiting {
            found.append(ViewerWarning(id: "stream.pauses", title: "Picture pausing", detail: "It stopped for \(Int(longestFrameWaitMilliseconds.rounded())) ms just now.", isRed: false))
        }
        if roundTripMilliseconds >= Self.slowAnswerMilliseconds {
            found.append(ViewerWarning(id: "stream.lag", title: "Lag", detail: "The console is taking \(Int(roundTripMilliseconds.rounded())) ms to answer.", isRed: false))
        }
        if soundDryRuns > 0 {
            found.append(ViewerWarning(id: "stream.sound", title: "Sound breaking up", detail: "It ran out \(soundDryRuns == 1 ? "once" : "\(soundDryRuns) times") just now.", isRed: false))
        }
        return found
    }
}

/// Keeps a warning showing for a little after its cause was last seen, so the
/// mark on the picture doesn't flicker with every reading. Times are seconds
/// on any one clock.
public struct WarningHold: Sendable {
    /// How long a warning stays after it was last seen.
    public static let seconds = 6.0

    private var seen: [(warning: ViewerWarning, at: Double)] = []

    public init() {}

    /// Takes the warnings seen now and gives those to show: these, and any
    /// seen within the last `seconds`, each with its newest words, in the
    /// order they were first given.
    public mutating func take(_ now: [ViewerWarning], at time: Double) -> [ViewerWarning] {
        for warning in now {
            if let index = seen.firstIndex(where: { $0.warning.id == warning.id }) {
                seen[index] = (warning, time)
            } else {
                seen.append((warning, time))
            }
        }
        seen.removeAll { time - $0.at >= Self.seconds }
        return seen.map(\.warning)
    }

    public mutating func clear() { seen = [] }
}
