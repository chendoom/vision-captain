// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct NetworkMathTests {
    /// Quarter-second samples, at a rate in Mbps for each sample.
    private func samples(_ rates: [Double]) -> [ThroughputSample] {
        var total: Int64 = 0
        var result = [ThroughputSample(elapsedSeconds: 0, totalBytes: 0)]
        for (index, rate) in rates.enumerated() {
            total += Int64(rate * 1_000_000 / 8 / 4)
            result.append(ThroughputSample(elapsedSeconds: Double(index + 1) * 0.25, totalBytes: total))
        }
        return result
    }

    @Test func standardPlanMatchesTheSpec() {
        let plan = NetworkTestPlan.standard
        #expect(plan.durationSeconds == 10)
        #expect(plan.chunkBytes == 65536)
        #expect(plan.sampleIntervalSeconds == 0.25)
        #expect(plan.pingsPerSecond == 4)
    }

    @Test func steadySpeed() throws {
        let result = try #require(NetworkTestMath.result(samples: samples(Array(repeating: 100, count: 8)), roundTripsMs: [5]))
        #expect(abs(result.averageMbps - 100) < 0.01)
        #expect(abs(result.worstSecondMbps - 100) < 0.01)
        #expect(abs(result.durationSeconds - 2) < 0.001)
    }

    @Test func worstSecondFindsADipTheAverageHides() throws {
        // Fast for four seconds, a one-second dip, then fast again.
        let rates = Array(repeating: 400.0, count: 16) + Array(repeating: 20.0, count: 4) + Array(repeating: 400.0, count: 16)
        let result = try #require(NetworkTestMath.result(samples: samples(rates), roundTripsMs: [5]))
        #expect(result.averageMbps > 300)
        #expect(abs(result.worstSecondMbps - 20) < 0.01)
    }

    @Test func aDipAcrossTwoWindowsIsStillFound() {
        // Starts mid-window, so only a sliding window sees the whole second.
        let rates = Array(repeating: 400.0, count: 2) + Array(repeating: 10.0, count: 4) + Array(repeating: 400.0, count: 2)
        #expect(abs(NetworkTestMath.worstSecondMbps(samples(rates)) - 10) < 0.01)
    }

    @Test func aRunUnderASecondGivesItsAverage() {
        #expect(abs(NetworkTestMath.worstSecondMbps(samples([100, 100])) - 100) < 0.01)
    }

    @Test func emptyInputGivesNoResult() {
        #expect(NetworkTestMath.result(samples: [], roundTripsMs: [1]) == nil)
        #expect(NetworkTestMath.result(samples: samples([100]), roundTripsMs: []) == nil)
        #expect(NetworkTestMath.worstSecondMbps([]) == 0)
    }

    @Test func roundTripAndJitter() throws {
        // Twenty values from 1 to 20: the median is 10.5 and the 95th percentile 19.05.
        let trips = (1...20).map(Double.init).shuffled()
        let result = try #require(NetworkTestMath.result(samples: samples([100, 100]), roundTripsMs: trips))
        #expect(abs(result.medianRoundTripMs - 10.5) < 0.001)
        #expect(abs(result.jitterMs - (19.05 - 10.5)) < 0.001)
    }

    @Test func percentileOfOneValue() {
        #expect(NetworkTestMath.percentile([7], 0.95) == 7)
        #expect(NetworkTestMath.percentile([], 0.5) == 0)
    }
}

@Suite struct NetworkTestPlanTests {
    private func decoded(_ json: String) throws -> NetworkTestPlan {
        try JSONDecoder().decode(NetworkTestPlan.self, from: Data(json.utf8))
    }

    @Test func anOrdinaryPlanIsLeftAlone() throws {
        let plan = try decoded(#"{"durationSeconds":10,"chunkBytes":65536,"sampleIntervalSeconds":0.25,"pingsPerSecond":4}"#)
        #expect(plan == .standard)
    }

    @Test func nothingOutOfRangeGetsInFromJSON() throws {
        let plan = try decoded(#"{"durationSeconds":1e300,"chunkBytes":1e12,"sampleIntervalSeconds":-1,"pingsPerSecond":0}"#)
        #expect(plan.durationSeconds == 60)
        #expect(plan.chunkBytes == 1_048_576)
        #expect(plan.sampleIntervalSeconds == 0.05)
        #expect(plan.pingsPerSecond == 1)

        let low = try decoded(#"{"durationSeconds":-5,"chunkBytes":0,"sampleIntervalSeconds":1e9,"pingsPerSecond":1e9}"#)
        #expect(low.durationSeconds == 1)
        #expect(low.chunkBytes == 1_024)
        #expect(low.sampleIntervalSeconds == 1)
        #expect(low.pingsPerSecond == 20)
    }

    @Test func aRequestFromTheOtherDeviceIsHeldInRangeToo() throws {
        let request = #"{"runNetworkTest":{"_0":{"testID":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","plan":{"durationSeconds":1e300,"chunkBytes":1e12,"sampleIntervalSeconds":0,"pingsPerSecond":0}}}}"#
        guard case .runNetworkTest(let decoded) = LinkFraming.message(from: Data(request.utf8)) else {
            Issue.record("Not a request")
            return
        }
        #expect(decoded.plan.durationSeconds == 60)
        #expect(decoded.plan.sampleIntervalSeconds == 0.05)
    }

    @Test func aPlanInCodeIsHeldInRangeToo() {
        #expect(NetworkTestPlan(durationSeconds: -1, chunkBytes: 0, sampleIntervalSeconds: 0, pingsPerSecond: 0).durationSeconds == 1)
    }

    @Test func aDurationFromAPlanCanAlwaysBecomeATimer() {
        // These two trapped on a huge or negative value before.
        let plan = NetworkTestPlan(durationSeconds: 1e300)
        #expect(Int(plan.durationSeconds) == 60)
        _ = Duration.seconds(plan.durationSeconds + 15)
    }

    @Test func bytesAfterTheEndStartNoTimer() async throws {
        let queue = DispatchQueue(label: "test.receiver")
        let receiver = NetworkTestReceiver(plan: NetworkTestPlan(durationSeconds: 1), queue: queue) { _ in }
        receiver.cancel()
        let timers = queue.sync {
            receiver.addBytes(1_024)
            return receiver.runningTimers
        }
        #expect(timers == 0)
    }
}
