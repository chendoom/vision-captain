// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// The shape of a network test. Data flows from the Mac to the headset.
///
/// A plan comes from the catalogue or the other device, so every value is held in
/// range however it arrives. A value outside it could crash a timer or a view.
public struct NetworkTestPlan: Codable, Sendable, Equatable {
    public var durationSeconds: Double
    public var chunkBytes: Int
    public var sampleIntervalSeconds: Double
    public var pingsPerSecond: Double
    /// Set for a stream test: frames at a few rates, in place of data flat out.
    /// Only asked of a Mac that says it can (`MacFacts.streamTest`); an older
    /// one would ignore this and send flat out.
    public var stream: StreamTestPlan?

    /// A request from the other device can't run for longer than this.
    static let longestSeconds: Double = 60

    /// By JSON key. The catalogue check rejects a file outside these, so a bad
    /// plan is noticed rather than quietly corrected.
    static let limits: [String: ClosedRange<Double>] = [
        "durationSeconds": 1...longestSeconds,
        "chunkBytes": 1_024...1_048_576,
        "sampleIntervalSeconds": 0.05...1,
        "pingsPerSecond": 1...20,
    ]

    private static func held(_ value: Double, _ key: String) -> Double {
        limits[key]?.clamping(value) ?? value
    }

    public init(durationSeconds: Double = 10, chunkBytes: Int = 64 * 1024, sampleIntervalSeconds: Double = 0.25, pingsPerSecond: Double = 4) {
        self.durationSeconds = Self.held(durationSeconds, "durationSeconds")
        self.chunkBytes = Int(Self.held(Double(chunkBytes), "chunkBytes"))
        self.sampleIntervalSeconds = Self.held(sampleIntervalSeconds, "sampleIntervalSeconds")
        self.pingsPerSecond = Self.held(pingsPerSecond, "pingsPerSecond")
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationSeconds = Self.held(try c.decode(Double.self, forKey: .durationSeconds), "durationSeconds")
        chunkBytes = Int(Self.held(try c.decode(Double.self, forKey: .chunkBytes), "chunkBytes"))
        sampleIntervalSeconds = Self.held(try c.decode(Double.self, forKey: .sampleIntervalSeconds), "sampleIntervalSeconds")
        pingsPerSecond = Self.held(try c.decode(Double.self, forKey: .pingsPerSecond), "pingsPerSecond")
        stream = try? c.decodeIfPresent(StreamTestPlan.self, forKey: .stream)
    }

    /// 64 KiB chunks for 10 seconds, counted every 250 ms, with four pings a second.
    public static let standard = NetworkTestPlan()
}

public struct NetworkTestRequest: Codable, Sendable, Equatable {
    public var testID: UUID
    public var plan: NetworkTestPlan

    public init(testID: UUID = UUID(), plan: NetworkTestPlan = .standard) {
        self.testID = testID
        self.plan = plan
    }
}

public struct NetworkTestResult: Codable, Sendable, Equatable {
    public var averageMbps: Double
    /// What the verdict is based on.
    public var worstSecondMbps: Double
    public var medianRoundTripMs: Double
    /// 95th percentile round trip minus the median.
    public var jitterMs: Double
    public var durationSeconds: Double
    public var measuredOn: Date
    /// The Mac's link the test data left by, such as `en0`, `en5` or the strap's
    /// `anri2`. The Mac fills it in when the result comes back. Nil when unknown.
    public var macInterface: String?

    public init(averageMbps: Double, worstSecondMbps: Double, medianRoundTripMs: Double, jitterMs: Double, durationSeconds: Double, measuredOn: Date = Date(), macInterface: String? = nil) {
        self.averageMbps = averageMbps
        self.worstSecondMbps = worstSecondMbps
        self.medianRoundTripMs = medianRoundTripMs
        self.jitterMs = jitterMs
        self.durationSeconds = durationSeconds
        self.measuredOn = measuredOn
        self.macInterface = macInterface
    }

    // A result comes from the other device, so a value that can't be real is refused here.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        averageMbps = try c.decode(Double.self, forKey: .averageMbps)
        worstSecondMbps = try c.decode(Double.self, forKey: .worstSecondMbps)
        medianRoundTripMs = try c.decode(Double.self, forKey: .medianRoundTripMs)
        jitterMs = try c.decode(Double.self, forKey: .jitterMs)
        durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        macInterface = try c.decodeIfPresent(String.self, forKey: .macInterface)
        try SensibleValues.require(
            SensibleValues.mbps.contains(averageMbps),
            SensibleValues.mbps.contains(worstSecondMbps),
            SensibleValues.milliseconds.contains(medianRoundTripMs),
            SensibleValues.milliseconds.contains(jitterMs),
            SensibleValues.seconds.contains(durationSeconds)
        )
    }
}

/// The running total at a moment in the test.
public struct ThroughputSample: Sendable, Equatable {
    public var elapsedSeconds: Double
    public var totalBytes: Int64

    public init(elapsedSeconds: Double, totalBytes: Int64) {
        self.elapsedSeconds = elapsedSeconds
        self.totalBytes = totalBytes
    }
}

public enum NetworkTestMath {
    private static func mbps(bytes: Int64, seconds: Double) -> Double {
        Double(bytes) * 8 / seconds / 1_000_000
    }

    /// The lowest speed over any stretch of at least one second, checked from
    /// every sample. A run shorter than a second gives its own average.
    public static func worstSecondMbps(_ samples: [ThroughputSample]) -> Double {
        guard let first = samples.first, let last = samples.last, last.elapsedSeconds > first.elapsedSeconds else { return 0 }
        var worst: Double?
        for (index, start) in samples.enumerated() {
            guard let end = samples[index...].first(where: { $0.elapsedSeconds - start.elapsedSeconds >= 1 }) else { break }
            let speed = mbps(bytes: end.totalBytes - start.totalBytes, seconds: end.elapsedSeconds - start.elapsedSeconds)
            worst = min(worst ?? speed, speed)
        }
        return worst ?? mbps(bytes: last.totalBytes - first.totalBytes, seconds: last.elapsedSeconds - first.elapsedSeconds)
    }

    public static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let position = fraction * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    /// Nil if there's nothing to measure from.
    public static func result(samples: [ThroughputSample], roundTripsMs: [Double], measuredOn: Date = Date()) -> NetworkTestResult? {
        guard let first = samples.first, let last = samples.last, !roundTripsMs.isEmpty else { return nil }
        let duration = last.elapsedSeconds - first.elapsedSeconds
        guard duration > 0 else { return nil }
        let median = percentile(roundTripsMs, 0.5)
        return NetworkTestResult(
            averageMbps: mbps(bytes: last.totalBytes - first.totalBytes, seconds: duration),
            worstSecondMbps: worstSecondMbps(samples),
            medianRoundTripMs: median,
            jitterMs: percentile(roundTripsMs, 0.95) - median,
            durationSeconds: duration,
            measuredOn: measuredOn
        )
    }
}

/// Mac side: sends chunks until time is up, then closes the connection.
enum NetworkTestSender {
    static func run(over channel: SecureChannel, plan: NetworkTestPlan) {
        let chunk = Data((0..<plan.chunkBytes).map { _ in UInt8.random(in: .min ... .max) })
        let deadline = DispatchTime.now() + plan.durationSeconds
        let pump = Pump(channel: channel, chunk: chunk, deadline: deadline)
        channel.queue.async {
            pump.start()
        }
    }

    /// `@unchecked Sendable` because `inFlight` and `hasEnded` are only touched on the channel's queue.
    private final class Pump: @unchecked Sendable {
        /// Two chunks in flight keeps the pipe full between completions.
        private static let chunksInFlight = 2
        /// Sending with no gaps starves every other connection in the process, so
        /// the test's own pings arrive only once the data stops. A short rest every
        /// 2 MiB keeps them flowing. The socket's buffer carries on draining during
        /// it, so this costs nothing on a link slower than the pipe, such as Wi-Fi.
        private static let chunkBytesBeforeRest = 2 * 1024 * 1024
        private static let rest = DispatchTimeInterval.milliseconds(1)

        private let channel: SecureChannel
        private let chunk: Data
        private let deadline: DispatchTime
        private var inFlight = 0
        private var hasEnded = false
        private var bytesSinceRest = 0
        private var isResting = false

        init(channel: SecureChannel, chunk: Data, deadline: DispatchTime) {
            self.channel = channel
            self.chunk = chunk
            self.deadline = deadline
        }

        func start() {
            for _ in 0..<(Self.chunksInFlight - inFlight) {
                sendNext()
            }
        }

        func sendNext() {
            guard !hasEnded, !isResting else { return }
            guard DispatchTime.now() < deadline else {
                if inFlight == 0 {
                    hasEnded = true
                    channel.close()
                }
                return
            }
            if bytesSinceRest >= Self.chunkBytesBeforeRest {
                bytesSinceRest = 0
                isResting = true
                channel.queue.asyncAfter(deadline: .now() + Self.rest) { [self] in
                    isResting = false
                    start()
                }
                return
            }
            bytesSinceRest += chunk.count
            inFlight += 1
            channel.sendRaw(chunk) { [self] succeeded in
                channel.queue.async { [self] in
                    inFlight -= 1
                    if succeeded {
                        sendNext()
                    } else {
                        hasEnded = true
                        channel.close()
                    }
                }
            }
        }
    }
}

/// Headset side: counts bytes every 250 ms, sends pings, and times the replies.
///
/// `@unchecked Sendable` because all its state is only touched on `queue`.
final class NetworkTestReceiver: @unchecked Sendable {
    let queue: DispatchQueue

    private let plan: NetworkTestPlan
    private let sendPing: @Sendable (UInt64) -> Void
    private var totalBytes: Int64 = 0
    private var startTime: UInt64?
    private var samples: [ThroughputSample] = []
    private var pingTimes: [UInt64: UInt64] = [:]
    private var roundTripsMs: [Double] = []
    private var nextPing: UInt64 = 0
    private var timers: [any DispatchSourceTimer] = []
    private var continuation: CheckedContinuation<NetworkTestResult, any Error>?
    private var outcome: Result<NetworkTestResult, LinkFailure>?

    init(plan: NetworkTestPlan, queue: DispatchQueue, sendPing: @escaping @Sendable (UInt64) -> Void) {
        self.plan = plan
        self.queue = queue
        self.sendPing = sendPing
    }

    /// Starts the pings and a limit that ends a test that never finishes.
    func start() {
        queue.async { [self] in
            addTimer(every: 1 / plan.pingsPerSecond) { [self] in ping() }
            let limit = DispatchSource.makeTimerSource(queue: queue)
            limit.schedule(deadline: .now() + plan.durationSeconds + 10)
            limit.setEventHandler { [self] in finish(.failure(.testFailed)) }
            limit.resume()
            timers.append(limit)
        }
    }

    private func addTimer(every interval: Double, _ action: @escaping @Sendable () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler(handler: action)
        timer.resume()
        timers.append(timer)
    }

    private var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

    private func elapsedSeconds(since start: UInt64) -> Double {
        Double(now - start) / 1_000_000_000
    }

    private func ping() {
        nextPing += 1
        pingTimes[nextPing] = now
        sendPing(nextPing)
    }

    private func recordSample() {
        guard let startTime else { return }
        samples.append(ThroughputSample(elapsedSeconds: elapsedSeconds(since: startTime), totalBytes: totalBytes))
    }

    /// Call on `queue`, which is the data connection's own queue.
    func addBytes(_ count: Int) {
        // Bytes can still land after the test ended, and nothing would stop a new timer.
        guard outcome == nil else { return }
        if startTime == nil {
            // The clock starts with the first byte, so setup time isn't counted as a slow network.
            startTime = now
            samples.append(ThroughputSample(elapsedSeconds: 0, totalBytes: 0))
            addTimer(every: plan.sampleIntervalSeconds) { [self] in recordSample() }
        }
        totalBytes += Int64(count)
    }

    func pongReceived(_ id: UInt64) {
        queue.async { [self] in
            guard let sentAt = pingTimes.removeValue(forKey: id) else { return }
            roundTripsMs.append(Double(now - sentAt) / 1_000_000)
        }
    }

    /// Call on `queue` when the data connection ends.
    func dataEnded(failure: LinkFailure?) {
        if failure != nil {
            finish(.failure(.testFailed))
            return
        }
        recordSample()
        // A sender that stops early looks the same as one that finished, so the
        // run must have lasted nearly the full time to count.
        guard let result = NetworkTestMath.result(samples: samples, roundTripsMs: roundTripsMs),
              result.durationSeconds >= plan.durationSeconds * 0.8 else {
            finish(.failure(.testFailed))
            return
        }
        finish(.success(result))
    }

    func cancel() {
        queue.async { [self] in
            finish(.failure(.testFailed))
        }
    }

    /// For tests. Call on `queue`.
    var runningTimers: Int { timers.count }

    private func finish(_ result: Result<NetworkTestResult, LinkFailure>) {
        guard outcome == nil else { return }
        outcome = result
        timers.forEach { $0.cancel() }
        timers = []
        continuation?.resume(with: result.mapError { $0 as any Error })
        continuation = nil
    }

    func wait() async throws -> NetworkTestResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                if let outcome {
                    continuation.resume(with: outcome.mapError { $0 as any Error })
                } else {
                    self.continuation = continuation
                }
            }
        }
    }
}
