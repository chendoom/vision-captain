// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// Telling AirDrop's and AirPlay's breaks from other trouble (20 Nov 2026).
struct RadioAwayWatchTests {
    @Test func waitsOfATenthOfASecondAgainAndAgainAreTheRadioAway() {
        var watch = RadioAwayWatch()
        // As after an AirDrop: several waits, the longest 415 ms.
        let changed1 = watch.take(longestGapMilliseconds: 415, longGaps: 4)
        #expect(changed1)
        #expect(watch.isAway)
    }

    @Test func aMacOnWiFiIsNotTakenForIt() {
        var watch = RadioAwayWatch()
        // Twice a second, but never over 80 ms.
        let changed2 = watch.take(longestGapMilliseconds: 76, longGaps: 10)
        #expect(!changed2)
        #expect(!watch.isAway)
    }

    @Test func oneLongWaitAloneIsNotIt() {
        var watch = RadioAwayWatch()
        let changed3 = watch.take(longestGapMilliseconds: 6_900, longGaps: 1)
        #expect(!changed3)
        #expect(!watch.isAway)
    }

    @Test func itIsOverAfterTwoCalmReports() {
        var watch = RadioAwayWatch()
        _ = watch.take(longestGapMilliseconds: 230, longGaps: 5)
        let changed4 = watch.take(longestGapMilliseconds: 14, longGaps: 0)
        #expect(!changed4)
        #expect(watch.isAway)
        // Another break starts the count again.
        let changed5 = watch.take(longestGapMilliseconds: 180, longGaps: 3)
        #expect(!changed5)
        let changed6 = watch.take(longestGapMilliseconds: 12, longGaps: 0)
        #expect(!changed6)
        let changed7 = watch.take(longestGapMilliseconds: 11, longGaps: 0)
        #expect(changed7)
        #expect(!watch.isAway)
    }
}
