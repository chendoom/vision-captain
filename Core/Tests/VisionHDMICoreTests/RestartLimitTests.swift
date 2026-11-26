// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// Restarts that don't take must not be tried without end (25 Nov 2026).
struct RestartLimitTests {
    /// Whether each try was allowed, asked at these times in turn.
    private func answers(_ limit: inout RestartLimit, at times: [Double]) -> [Bool] {
        times.map { limit.allows(now: $0) }
    }

    @Test func allowsAFewThenRefuses() {
        var limit = RestartLimit(most: 3, seconds: 10)
        #expect(answers(&limit, at: [0, 0.1, 0.2, 0.3, 9.9]) == [true, true, true, false, false])
        #expect(limit.takeRefused() == 2)
        #expect(limit.takeRefused() == 0)
    }

    @Test func allowsAgainOnceTheOldestHasAgedOut() {
        var limit = RestartLimit(most: 2, seconds: 10)
        // At 10 the first try is ten seconds old; the second still counts until 16.
        #expect(answers(&limit, at: [0, 6, 9, 10, 15, 16]) == [true, true, false, true, false, true])
    }

    @Test func aRefusedTryDoesNotCount() {
        var limit = RestartLimit(most: 1, seconds: 10)
        #expect(answers(&limit, at: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]) == [true] + [Bool](repeating: false, count: 9) + [true])
    }
}
