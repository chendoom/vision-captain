// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct StreamTestTests {
    /// Two rates for a second each at 60 frames a second.
    private let plan = StreamTestPlan(ratesMbps: [12, 48], stepSeconds: 1, framesPerSecond: 60)

    /// Arrivals for every frame of the plan, each `late(index)` seconds after its turn.
    private func arrivals(frames: Int? = nil, late: (Int) -> Double = { _ in 0 }) -> [ThroughputSample] {
        var samples: [ThroughputSample] = []
        var total: Int64 = 0
        for index in 0..<(frames ?? plan.totalFrames) {
            total += Int64(plan.bytesPerFrame(step: index / plan.framesPerStep))
            samples.append(ThroughputSample(elapsedSeconds: Double(index) / plan.framesPerSecond + late(index), totalBytes: total))
        }
        return samples
    }

    @Test func framesOnTheirTurnAreSteadyAtEveryRate() throws {
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals()))
        #expect(result.steps.map(\.rateMbps) == [12, 48])
        #expect(result.steps.allSatisfy { $0.isSteady && $0.framesArrived == 60 && $0.lateFrames == 0 })
        #expect(result.steadyMbps == 48)
        #expect(result.firstUnsteady == nil)
        #expect(result.stalls == 0)
        #expect(result.regularStallSeconds == nil)
    }

    @Test func theSameDelayOnEveryFrameIsNotLate() throws {
        // The two devices' clocks aren't compared, and a steady delay is only delay.
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals { _ in 0.2 }))
        #expect(result.steps.filter(\.isSteady).count == 2)
    }

    @Test func aRateThatArrivesLateIsntSteadyAndTheOneBelowIs() throws {
        // The second rate falls further behind with every frame.
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals { index in
            index < 60 ? 0 : Double(index - 60) * 0.01
        }))
        #expect(result.steps[0].isSteady)
        #expect(!result.steps[1].isSteady)
        #expect(result.steadyMbps == 12)
        #expect(result.firstUnsteady?.rateMbps == 48)
        #expect(result.steps[1].lateInAHundred > 50)
        #expect(result.steps[1].worstLateMs > 500)
    }

    @Test func aConnectionClosedPartWayLeavesTheRestNotArrived() throws {
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals(frames: 80)))
        #expect(result.steps[0].framesArrived == 60)
        #expect(result.steps[1].framesArrived == 20)
        #expect(!result.steps[1].isSteady)
        #expect(result.steps[1].lateInAHundred == 67)
        #expect(result.steadyMbps == 12)
    }

    @Test func aStreamThatEndsAnywhereGivesAResultNotACrash() throws {
        // The Mac ends the stream when the connection can't keep up, which can be
        // in any rate, with later rates never reached at all.
        let four = StreamTestPlan(ratesMbps: [15, 30, 50, 100], stepSeconds: 3, framesPerSecond: 60)
        var samples: [ThroughputSample] = []
        var total: Int64 = 0
        for index in 0..<four.totalFrames {
            total += Int64(four.bytesPerFrame(step: index / four.framesPerStep))
            samples.append(ThroughputSample(elapsedSeconds: Double(index) / 60, totalBytes: total))
        }
        for frames in stride(from: 0, through: four.totalFrames, by: 7) {
            let result = StreamTestMath.result(plan: four, arrivals: Array(samples.prefix(frames)))
            if frames < 30 {
                #expect(result == nil)
            } else {
                let steps = try #require(result).steps
                #expect(steps.count == 4)
                #expect(steps.map(\.framesArrived).reduce(0, +) == frames)
                #expect(steps.filter { $0.framesArrived > $0.frames }.isEmpty)
            }
        }
        // Ended in the first rate: the other three have nothing, and none is steady.
        let early = try #require(StreamTestMath.result(plan: four, arrivals: Array(samples.prefix(100))))
        #expect(early.steps.map(\.framesArrived) == [100, 0, 0, 0])
        #expect(early.steadyMbps == nil)
        #expect(early.steps[1].lateInAHundred == 100)
    }

    @Test func severalFramesInOneArrivalShareItsTime() throws {
        // Data comes in lumps: three frames' bytes at once arrived together.
        var lumps: [ThroughputSample] = []
        let each = Int64(plan.bytesPerFrame(step: 0))
        for lump in 0..<20 {
            lumps.append(ThroughputSample(elapsedSeconds: Double(lump) * 0.05, totalBytes: each * Int64((lump + 1) * 3)))
        }
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: lumps))
        #expect(result.steps[0].framesArrived == 60)
        // Within a lump the first frame waits two turns for the last: 33 ms, not late.
        #expect(result.steps[0].lateFrames == 0)
    }

    @Test func stallsThatComeRoundRegularlyAreFound() throws {
        // Every half second, six frames are held for 100 ms.
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals { index in
            index % 30 < 6 && index >= 30 ? 0.1 : 0
        }))
        #expect(result.stalls == 3)
        let gap = try #require(result.regularStallSeconds)
        #expect(abs(gap - 0.5) < 0.01)
    }

    @Test func stallsAtOddTimesAreNotCalledRegular() throws {
        let starts = [10, 20, 75, 100]
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals { index in
            starts.contains { (0..<4).contains(index - $0) } ? 0.1 : 0
        }))
        #expect(result.stalls == 4)
        #expect(result.regularStallSeconds == nil)
        #expect(StreamTestMath.regularGap([1, 2]) == nil)
    }

    @Test func thePictureHasTheLatestFrameOfEachTenthOfASecond() throws {
        // Every half second, six frames are held for 100 ms.
        let result = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals { index in
            index % 30 < 6 && index >= 30 ? 0.1 : 0
        }))
        let late = try #require(result.lateMsByTenth)
        #expect(late.count == 20)
        #expect(result.stepSeconds == 1)
        // Frames 30 to 35 are the first tenth of each half second after the first.
        #expect(late.enumerated().filter { $0.element > 50 }.map(\.offset) == [5, 10, 15])
        #expect(late[5] == 100)
        // A stream that ended early has tenths only for what arrived.
        let early = try #require(StreamTestMath.result(plan: plan, arrivals: arrivals(frames: 80)))
        #expect(early.lateMsByTenth?.count == 14)
        // It travels to the other device and back, and an older result without it still reads.
        let back = try JSONDecoder().decode(StreamTestResult.self, from: JSONEncoder().encode(result))
        #expect(back == result)
        let older = try JSONDecoder().decode(StreamTestResult.self, from: JSONEncoder().encode(StreamTestResult(steps: result.steps, stalls: 3)))
        #expect(older.lateMsByTenth == nil)
        // The sample for screenshots has the stalls the first real runs had.
        let sample = ScreenshotSample.streamWithStalls()
        #expect(abs((sample.regularStallSeconds ?? 0) - 0.52) < 0.03)
    }

    @Test func tooLittleToJudgeGivesNoResult() {
        #expect(StreamTestMath.result(plan: plan, arrivals: arrivals(frames: 10)) == nil)
        #expect(StreamTestMath.result(plan: plan, arrivals: []) == nil)
    }

    @Test func aPlanFromTheOtherDeviceIsHeldInRange() throws {
        let json = #"{"ratesMbps": [0, 5000, 20, 20, 20, 20, 20, 20, 20, 20], "stepSeconds": 900, "framesPerSecond": 100000}"#
        let plan = try JSONDecoder().decode(StreamTestPlan.self, from: Data(json.utf8))
        #expect(plan.ratesMbps.count == 8)
        #expect(plan.ratesMbps.prefix(2) == [1, 200])
        #expect(plan.stepSeconds == 10)
        #expect(plan.framesPerSecond == 120)
        // An older app's plan has no stream part, and reads as before.
        let old = try JSONDecoder().decode(NetworkTestPlan.self, from: Data(#"{"durationSeconds": 10, "chunkBytes": 65536, "sampleIntervalSeconds": 0.25, "pingsPerSecond": 4}"#.utf8))
        #expect(old.stream == nil)
        #expect(old == .standard)
    }

    @Test func aResultThatCantBeRealIsRefused() throws {
        let good = StreamTestResult(steps: [.init(rateMbps: 15, frames: 180, framesArrived: 180, lateFrames: 2, worstLateMs: 60)], stalls: 1)
        let data = try JSONEncoder().encode(good)
        let back = try JSONDecoder().decode(StreamTestResult.self, from: data)
        #expect(back == good)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var steps = try #require(json["steps"] as? [[String: Any]])
        steps[0]["framesArrived"] = 9_999
        json["steps"] = steps
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(StreamTestResult.self, from: JSONSerialization.data(withJSONObject: json))
        }
    }
}
