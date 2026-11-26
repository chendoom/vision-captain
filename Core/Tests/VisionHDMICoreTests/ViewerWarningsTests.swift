// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// While playing, the viewer warns only about what is happening now (decided 26 Nov 2026).
struct ViewerWarningsTests {
    @Test func redOnesComeFirst() {
        let yellow = ViewerWarning(id: "a", title: "Sound breaking up", detail: nil, isRed: false)
        let red = ViewerWarning(id: "b", title: "Connection lost for now", detail: nil, isRed: true)
        #expect(viewerWarnings(now: [yellow, red]) == [red, yellow])
        #expect(viewerWarnings(now: []).isEmpty)
    }

    @Test func aGoodStreamHasNothingToSay() {
        var now = StreamNow()
        now.lostPercent = 0.5
        now.roundTripMilliseconds = 2
        now.longestFrameWaitMilliseconds = 30
        #expect(now.warnings.isEmpty)
    }

    @Test func eachTroubleIsNamedWithItsReading() {
        var now = StreamNow()
        now.lostPercent = 4.4
        now.roundTripMilliseconds = 85
        now.longestFrameWaitMilliseconds = 190
        now.soundDryRuns = 2
        #expect(now.warnings.map(\.id) == ["stream.loss", "stream.pauses", "stream.lag", "stream.sound"])
        #expect(now.warnings.map(\.detail) == [
            "4% of the picture is being lost on the way.", "It stopped for 190 ms just now.",
            "The console is taking 85 ms to answer.", "It ran out 2 times just now.",
        ])
        #expect(now.warnings.allSatisfy { !$0.isRed })
    }

    @Test func nothingComingIsRedAndIsNotAlsoCalledAPause() {
        var now = StreamNow()
        now.isWaiting = true
        now.longestFrameWaitMilliseconds = 2_000
        #expect(now.warnings.map(\.id) == ["stream.waiting"])
        #expect(now.warnings.first?.isRed == true)
    }

    @Test func aWarningStaysAWhileAfterItsCauseThenGoes() {
        var hold = WarningHold()
        let lag = ViewerWarning(id: "stream.lag", title: "Lag", detail: "The console is taking 85 ms to answer.", isRed: false)
        let worse = ViewerWarning(id: "stream.lag", title: "Lag", detail: "The console is taking 120 ms to answer.", isRed: false)
        #expect(hold.take([lag], at: 0) == [lag])
        // Not seen again, but still showing; then seen with new words.
        #expect(hold.take([], at: 4) == [lag])
        #expect(hold.take([worse], at: 5) == [worse])
        #expect(hold.take([], at: 10) == [worse])
        #expect(hold.take([], at: 11).isEmpty)
    }
}
