// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// The stream test: after the network test has found how much the connection
// carries flat out, the Mac sends what a game stream sends, a frame's worth of
// data sixty times a second, at a few rates in turn, and the Vision Pro times
// each frame's arrival. A connection can carry plenty on average and still
// deliver it unevenly, which a stream shows as stutter. Frames that come late,
// and stalls that come round regularly, say which (a tester's idea, 18 Nov 2026).

/// The shape of a stream test. Data flows from the Mac to the Vision Pro.
///
/// A plan can come from the other device, so every value is held in range
/// however it arrives.
public struct StreamTestPlan: Codable, Sendable, Equatable {
    /// The rates tried, in order, in Mbps.
    public var ratesMbps: [Double]
    public var stepSeconds: Double
    public var framesPerSecond: Double

    static let mostSteps = 8
    static let rateLimits: ClosedRange<Double> = 1...200
    static let stepLimits: ClosedRange<Double> = 1...10
    static let frameRateLimits: ClosedRange<Double> = 10...120

    public init(ratesMbps: [Double] = [15, 30, 50, 100], stepSeconds: Double = 3, framesPerSecond: Double = 60) {
        self.ratesMbps = ratesMbps.prefix(Self.mostSteps).map(Self.rateLimits.clamping)
        self.stepSeconds = Self.stepLimits.clamping(stepSeconds)
        self.framesPerSecond = Self.frameRateLimits.clamping(framesPerSecond)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            ratesMbps: try c.decode([Double].self, forKey: .ratesMbps),
            stepSeconds: try c.decode(Double.self, forKey: .stepSeconds),
            framesPerSecond: try c.decode(Double.self, forKey: .framesPerSecond)
        )
    }

    /// 15, 30, 50 and 100 Mbps for 3 seconds each, at 60 frames a second.
    public static let standard = StreamTestPlan()

    var framesPerStep: Int { Int((stepSeconds * framesPerSecond).rounded()) }
    var totalFrames: Int { framesPerStep * ratesMbps.count }
    var totalSeconds: Double { stepSeconds * Double(ratesMbps.count) }

    /// One frame's bytes at a step's rate.
    func bytesPerFrame(step: Int) -> Int {
        max(1, Int(ratesMbps[step] * 1_000_000 / 8 / framesPerSecond))
    }
}

public struct StreamTestResult: Codable, Sendable, Equatable {
    /// How one rate went.
    public struct Step: Codable, Sendable, Equatable {
        public var rateMbps: Double
        /// The frames sent at this rate.
        public var frames: Int
        public var framesArrived: Int
        /// Frames that arrived more than `StreamTestMath.lateMs` after their turn.
        public var lateFrames: Int
        public var worstLateMs: Double

        public init(rateMbps: Double, frames: Int, framesArrived: Int, lateFrames: Int, worstLateMs: Double) {
            self.rateMbps = rateMbps
            self.frames = frames
            self.framesArrived = framesArrived
            self.lateFrames = lateFrames
            self.worstLateMs = worstLateMs
        }

        /// Every frame arrived, and no more than 2 in 100 late.
        public var isSteady: Bool {
            frames > 0 && framesArrived == frames && Double(lateFrames) <= Double(frames) * StreamTestMath.steadyLateShare
        }

        /// Late frames in every 100 sent. A frame that never arrived counts as late.
        public var lateInAHundred: Int {
            guard frames > 0 else { return 0 }
            return Int((Double(lateFrames + frames - framesArrived) * 100 / Double(frames)).rounded())
        }
    }

    public var steps: [Step]
    /// Times the stream fell behind and caught up again.
    public var stalls: Int
    /// The time from one stall to the next, when they came round regularly.
    public var regularStallSeconds: Double?
    public var measuredOn: Date
    /// For the picture: how late, in ms, the latest frame of each tenth of a
    /// second was, in order, for as far as frames arrived. Nil from a build
    /// before the picture.
    public var lateMsByTenth: [Double]?
    /// How long each rate was sent for. Nil from a build before the picture.
    public var stepSeconds: Double?

    /// The most a tenth of a second's lateness is kept as: enough to show a
    /// dead patch, without one deciding the picture's whole height.
    public static let mostLateMsKept: Double = 5_000

    public init(steps: [Step], stalls: Int, regularStallSeconds: Double? = nil, measuredOn: Date = Date(), lateMsByTenth: [Double]? = nil, stepSeconds: Double? = nil) {
        self.steps = steps
        self.stalls = stalls
        self.regularStallSeconds = regularStallSeconds
        self.measuredOn = measuredOn
        self.lateMsByTenth = lateMsByTenth
        self.stepSeconds = stepSeconds
    }

    // A result comes from the other device, so one that can't be real is refused.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        steps = try c.decode([Step].self, forKey: .steps)
        stalls = try c.decode(Int.self, forKey: .stalls)
        regularStallSeconds = try c.decodeIfPresent(Double.self, forKey: .regularStallSeconds)
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        lateMsByTenth = try c.decodeIfPresent([Double].self, forKey: .lateMsByTenth)
        stepSeconds = try c.decodeIfPresent(Double.self, forKey: .stepSeconds)
        try SensibleValues.require(
            (lateMsByTenth?.count ?? 0) <= StreamTestPlan.mostSteps * 100,
            lateMsByTenth?.allSatisfy { (0...Self.mostLateMsKept).contains($0) } ?? true,
            StreamTestPlan.stepLimits.contains(stepSeconds ?? StreamTestPlan.stepLimits.lowerBound),
            steps.count <= StreamTestPlan.mostSteps,
            (0...100_000).contains(stalls),
            SensibleValues.seconds.contains(regularStallSeconds ?? 0),
            steps.allSatisfy { step in
                SensibleValues.mbps.contains(step.rateMbps)
                    && (0...100_000).contains(step.frames)
                    && (0...step.frames).contains(step.framesArrived)
                    && (0...step.frames).contains(step.lateFrames)
                    && SensibleValues.milliseconds.contains(step.worstLateMs)
            }
        )
    }

    /// The highest rate that was steady, with every rate below it steady too.
    /// Nil when even the lowest wasn't.
    public var steadyMbps: Double? {
        steps.prefix(while: \.isSteady).last?.rateMbps
    }

    /// The first rate that wasn't steady, if any.
    public var firstUnsteady: Step? {
        steps.first { !$0.isSteady }
    }
}

public enum StreamTestMath {
    /// A frame this late would show: three frames at 60 a second.
    public static let lateMs: Double = 50
    static let steadyLateShare = 0.02
    /// Too few frames to say anything.
    static let fewestFrames = 30

    /// What the arrivals say. Frames have no marks of their own: the Mac sends
    /// every one, in order, so each frame's last byte is at a known place in
    /// the bytes, and it arrived when the count first reached that place.
    ///
    /// - Parameter arrivals: the running byte count at each moment data came
    ///   in, in order, timed from the first.
    public static func result(plan: StreamTestPlan, arrivals: [ThroughputSample], measuredOn: Date = Date()) -> StreamTestResult? {
        let perStep = plan.framesPerStep
        guard perStep > 0, !plan.ratesMbps.isEmpty else { return nil }
        // When each frame arrived, for as many as did.
        var times: [Double] = []
        times.reserveCapacity(plan.totalFrames)
        var end: Int64 = 0
        var next = arrivals.startIndex
        arriving: for step in plan.ratesMbps.indices {
            let bytes = Int64(plan.bytesPerFrame(step: step))
            for _ in 0..<perStep {
                end += bytes
                while next < arrivals.endIndex, arrivals[next].totalBytes < end { next += 1 }
                guard next < arrivals.endIndex else { break arriving }
                times.append(arrivals[next].elapsedSeconds)
            }
        }
        guard times.count >= fewestFrames else { return nil }

        // Each frame's turn is its place in the order. The clocks of the two
        // devices aren't compared: the frame that came soonest after its turn
        // sets the mark the others are late against.
        let interval = 1 / plan.framesPerSecond
        let waits = times.enumerated().map { $0.element - Double($0.offset) * interval }
        let soonest = waits.min() ?? 0
        let lateMsEach = waits.map { ($0 - soonest) * 1_000 }

        var steps: [StreamTestResult.Step] = []
        for (step, rate) in plan.ratesMbps.enumerated() {
            // A stream that ended early has no frames at all for its later rates,
            // so both ends are held to what arrived. (Not holding the first one
            // stopped the Vision Pro app, 18 Nov 2026.)
            let first = min(step * perStep, lateMsEach.count)
            let last = min((step + 1) * perStep, lateMsEach.count)
            let late = Array(lateMsEach[first..<last])
            steps.append(StreamTestResult.Step(
                rateMbps: rate,
                frames: perStep,
                framesArrived: late.count,
                lateFrames: late.count { $0 > lateMs },
                worstLateMs: min(late.max() ?? 0, SensibleValues.milliseconds.upperBound)
            ))
        }

        // A stall is a run of late frames. When each began, by its frame's turn.
        var starts: [Double] = []
        var wasLate = false
        for (index, late) in lateMsEach.enumerated() {
            let isLate = late > lateMs
            if isLate, !wasLate { starts.append(Double(index) * interval) }
            wasLate = isLate
        }
        // For the picture: the latest frame of each tenth of a second, by its turn.
        var byTenth: [Double] = []
        for (index, late) in lateMsEach.enumerated() {
            let tenth = Int(Double(index) * interval * 10 + 0.0001)
            let kept = min(late.rounded(), StreamTestResult.mostLateMsKept)
            if tenth < byTenth.count {
                byTenth[tenth] = max(byTenth[tenth], kept)
            } else {
                byTenth.append(kept)
            }
        }
        return StreamTestResult(steps: steps, stalls: starts.count, regularStallSeconds: regularGap(starts), measuredOn: measuredOn, lateMsByTenth: byTenth, stepSeconds: plan.stepSeconds)
    }

    /// The gap between stalls when there were at least three and every gap is
    /// within 30% of the middle one. Anything looser is taken as chance.
    static func regularGap(_ starts: [Double]) -> Double? {
        guard starts.count >= 3 else { return nil }
        let gaps = zip(starts.dropFirst(), starts).map { $0 - $1 }
        let middle = NetworkTestMath.percentile(gaps, 0.5)
        guard middle > 0, gaps.allSatisfy({ abs($0 - middle) <= middle * 0.3 }) else { return nil }
        return middle
    }
}

/// Mac side: a frame's worth of data at each frame's turn, at each rate in
/// order, then closes the connection. If the connection falls a second behind,
/// it can't carry that rate, so the test ends there rather than queueing more.
enum StreamTestSender {
    static func run(over channel: SecureChannel, plan: StreamTestPlan) {
        guard !plan.ratesMbps.isEmpty else {
            channel.close()
            return
        }
        let largest = plan.ratesMbps.indices.map(plan.bytesPerFrame).max() ?? 1
        let filler = Data((0..<largest).map { _ in UInt8.random(in: .min ... .max) })
        let pacer = Pacer(channel: channel, plan: plan, filler: filler)
        channel.queue.async { pacer.start() }
    }

    /// `@unchecked Sendable` because its state is only touched on the channel's queue.
    private final class Pacer: @unchecked Sendable {
        private let channel: SecureChannel
        private let plan: StreamTestPlan
        private let filler: Data
        private var timer: (any DispatchSourceTimer)?
        private var began = DispatchTime.now()
        private var sent = 0
        private var inFlight = 0
        private var hasEnded = false

        init(channel: SecureChannel, plan: StreamTestPlan, filler: Data) {
            self.channel = channel
            self.plan = plan
            self.filler = filler
        }

        func start() {
            began = .now()
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: channel.queue)
            timer.schedule(deadline: .now(), repeating: 1 / plan.framesPerSecond, leeway: .milliseconds(1))
            timer.setEventHandler { [self] in tick() }
            self.timer = timer
            timer.resume()
        }

        /// Sends every frame whose turn has come, so a tick that fires late catches up.
        private func tick() {
            guard !hasEnded else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1_000_000_000
            let due = min(plan.totalFrames, Int(elapsed * plan.framesPerSecond) + 1)
            while sent < due {
                // A second's frames still waiting to leave: it can't carry this rate.
                guard inFlight < Int(plan.framesPerSecond) else {
                    end()
                    return
                }
                let step = sent / plan.framesPerStep
                sent += 1
                inFlight += 1
                channel.sendRaw(filler.prefix(plan.bytesPerFrame(step: step))) { [self] succeeded in
                    channel.queue.async { [self] in
                        inFlight -= 1
                        if !succeeded {
                            end()
                        } else if sent == plan.totalFrames, inFlight == 0 {
                            end()
                        }
                    }
                }
            }
            if sent == plan.totalFrames {
                timer?.cancel()
                timer = nil
            }
        }

        private func end() {
            guard !hasEnded else { return }
            hasEnded = true
            timer?.cancel()
            timer = nil
            channel.close()
        }
    }
}

/// Vision Pro side: notes the byte count each time data comes in, and works
/// out the result when the Mac closes the connection.
///
/// `@unchecked Sendable` because all its state is only touched on `queue`.
final class StreamTestReceiver: @unchecked Sendable {
    let queue: DispatchQueue

    private let plan: StreamTestPlan
    private var totalBytes: Int64 = 0
    private var startTime: UInt64?
    private var arrivals: [ThroughputSample] = []
    private var limit: (any DispatchSourceTimer)?
    private var continuation: CheckedContinuation<StreamTestResult?, Never>?
    private var outcome: StreamTestResult??

    init(plan: StreamTestPlan, queue: DispatchQueue) {
        self.plan = plan
        self.queue = queue
    }

    /// Starts a limit that ends a test that never finishes, with what arrived.
    func start() {
        queue.async { [self] in
            let limit = DispatchSource.makeTimerSource(queue: queue)
            limit.schedule(deadline: .now() + plan.totalSeconds + 15)
            limit.setEventHandler { [self] in finish() }
            limit.resume()
            self.limit = limit
        }
    }

    /// Call on `queue`, which is the data connection's own queue.
    func addBytes(_ count: Int) {
        guard outcome == nil else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let start = startTime ?? now
        startTime = start
        totalBytes += Int64(count)
        arrivals.append(ThroughputSample(elapsedSeconds: Double(now - start) / 1_000_000_000, totalBytes: totalBytes))
    }

    /// Call on `queue` when the data connection ends, however it does: a
    /// connection that couldn't keep up is closed early, and that's a result.
    func dataEnded() {
        finish()
    }

    func cancel() {
        queue.async { [self] in
            arrivals = []
            finish()
        }
    }

    private func finish() {
        guard outcome == nil else { return }
        let result = StreamTestMath.result(plan: plan, arrivals: arrivals)
        outcome = .some(result)
        limit?.cancel()
        limit = nil
        continuation?.resume(returning: result)
        continuation = nil
    }

    /// Nil when too little arrived to say anything.
    func wait() async -> StreamTestResult? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let outcome {
                    continuation.resume(returning: outcome)
                } else {
                    self.continuation = continuation
                }
            }
        }
    }
}
