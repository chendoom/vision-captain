// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// Says when the sound is breaking up the way AirDrop and AirPlay cause it.
///
/// They use Apple's peer link, which takes the Vision Pro's one radio off the
/// home network's channel again and again. On 20 Nov 2026, for two minutes
/// after a photo was sent by AirDrop, the sound stopped arriving for up to
/// 415 ms at a time, several times in each 5 s; then it settled by itself. No
/// buffer worth having rides that out, so the viewer says what it is. A Mac on
/// Wi-Fi gives waits of 30 to 80 ms, which this leaves alone.
public struct RadioAwayWatch: Sendable, Equatable {
    /// A wait this long between pieces of sound is the radio away.
    public static let awayMilliseconds = 100
    /// Reports in a row without one before it's taken to be over.
    public static let calmReports = 2

    public private(set) var isAway = false
    private var calm = 0

    public init() {}

    /// Takes a 5 s report of how the sound came: the longest wait between two
    /// pieces, and how many waits were over 30 ms. True when `isAway` changed.
    public mutating func take(longestGapMilliseconds: Int, longGaps: Int) -> Bool {
        let was = isAway
        if longestGapMilliseconds >= Self.awayMilliseconds {
            calm = 0
            // One long wait alone is a stream starting, or a single stall.
            if longGaps >= 2 { isAway = true }
        } else if isAway {
            calm += 1
            if calm >= Self.calmReports {
                isAway = false
                calm = 0
            }
        }
        return isAway != was
    }
}
