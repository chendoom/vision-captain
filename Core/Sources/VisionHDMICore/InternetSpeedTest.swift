// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization

/// The Vision Pro's own internet test. It uses the servers macOS's
/// `networkQuality` uses, so its numbers sit beside the Mac's: download and
/// upload speed over several streams at once, the round trip with nothing
/// going on, and the round trip while the line is busy, which is what makes a
/// streamed game lag. It takes about 20 seconds.
public struct InternetSpeedTest: Sendable {
    public struct Settings: Sendable, Equatable {
        /// Says where the test's downloads, uploads and probes are.
        public var configURL: URL
        /// Streams at once, each on its own connection.
        public var streams: Int
        /// Left out at the start of each phase while the streams speed up.
        public var rampSeconds: Double
        public var measureSeconds: Double
        /// How often a small probe measures the round trip while the line is busy.
        public var probeEverySeconds: Double

        public init(configURL: URL, streams: Int, rampSeconds: Double, measureSeconds: Double, probeEverySeconds: Double) {
            self.configURL = configURL
            self.streams = streams
            self.rampSeconds = rampSeconds
            self.measureSeconds = measureSeconds
            self.probeEverySeconds = probeEverySeconds
        }

        public static let standard = Settings(
            configURL: URL(string: "https://mensura.cdn-apple.com/api/v1/gm/config")!,
            streams: 4,
            rampSeconds: 2,
            measureSeconds: 6,
            probeEverySeconds: 0.25
        )
    }

    public enum Failure: Error, Equatable {
        case noConfig
        case nothingMeasured
    }

    let settings: Settings

    public init(settings: Settings = .standard) {
        self.settings = settings
    }

    /// - Parameter headsetConnection: `headsetConnectionKey` now, kept with the result.
    public func run(headsetConnection: String?) async throws -> InternetTestResult {
        let urls = try await Self.urls(from: settings.configURL)
        let probe = URLSession(configuration: Self.configuration())
        defer { probe.invalidateAndCancel() }
        // The first request sets up the connection, so it isn't counted.
        _ = try await Self.roundTrip(probe, urls.small)
        var idle: [Double] = []
        for _ in 0..<5 {
            idle.append(try await Self.roundTrip(probe, urls.small))
        }
        let download = try await phase(.download(urls.large), probe: probe, small: urls.small)
        let upload = try await phase(.upload(urls.upload), probe: probe, small: urls.small)
        let busy = download.busy + upload.busy
        guard download.mbps > 0, !idle.isEmpty, !busy.isEmpty else { throw Failure.nothingMeasured }
        let idleMs = NetworkTestMath.percentile(idle, 0.5)
        let busyMs = NetworkTestMath.percentile(busy, 0.5)
        return InternetTestResult(
            downloadMbps: download.mbps,
            uploadMbps: upload.mbps,
            idleDelayMs: idleMs,
            busyDelayMs: max(busyMs, idleMs),
            headsetConnection: headsetConnection
        )
    }

    // MARK: Phases

    enum Load {
        case download(URL)
        case upload(URL)
    }

    /// Loads the line with every stream, probing the round trip as it goes, and
    /// measures the speed after the streams have had time to speed up.
    private func phase(_ load: Load, probe: URLSession, small: URL) async throws -> (mbps: Double, busy: [Double]) {
        let counter = ByteCounter()
        let streams = (0..<max(1, settings.streams)).map { _ in LoadStream(load, counter: counter) }
        streams.forEach { $0.start() }
        defer { streams.forEach { $0.stop() } }

        let clock = ContinuousClock()
        let rampEnd = clock.now + .seconds(settings.rampSeconds)
        let end = rampEnd + .seconds(settings.measureSeconds)
        var busy: [Double] = []
        var mark: (time: ContinuousClock.Instant, bytes: Int64)?
        while clock.now < end {
            let sent = clock.now
            if let ms = try? await Self.roundTrip(probe, small), sent >= rampEnd {
                busy.append(ms)
            }
            if mark == nil, clock.now >= rampEnd {
                mark = (clock.now, counter.value)
            }
            try await Task.sleep(for: .seconds(settings.probeEverySeconds))
        }
        guard let mark else { return (0, busy) }
        let seconds = Self.seconds(clock.now - mark.time)
        let bytes = counter.value - mark.bytes
        return (seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0, busy)
    }

    // MARK: Requests

    struct URLs: Equatable {
        let small: URL
        let large: URL
        let upload: URL
    }

    static func urls(from configURL: URL) async throws -> URLs {
        let session = URLSession(configuration: configuration())
        defer { session.finishTasksAndInvalidate() }
        let (data, _) = try await session.data(from: configURL)
        return try urls(fromJSON: data)
    }

    /// The config's `urls`: the small probe, the large download and the upload.
    static func urls(fromJSON data: Data) throws -> URLs {
        struct Config: Decodable {
            struct Links: Decodable {
                let smallHttpsDownloadUrl: URL
                let largeHttpsDownloadUrl: URL
                let httpsUploadUrl: URL
            }
            let urls: Links
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let config = try? decoder.decode(Config.self, from: data) else { throw Failure.noConfig }
        return URLs(small: config.urls.smallHttpsDownloadUrl, large: config.urls.largeHttpsDownloadUrl, upload: config.urls.httpsUploadUrl)
    }

    /// Nothing cached, so every byte crosses the internet.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 10
        return configuration
    }

    /// One small request's round trip, in milliseconds.
    static func roundTrip(_ session: URLSession, _ url: URL) async throws -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        let (_, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.nothingMeasured }
        return seconds(clock.now - start) * 1000
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

/// Bytes moved by all of a phase's streams.
final class ByteCounter: Sendable {
    private let count = Mutex<Int64>(0)

    var value: Int64 { count.withLock { $0 } }

    func add(_ bytes: Int64) {
        count.withLock { $0 += bytes }
    }
}

/// One stream on its own connection, downloading or uploading until stopped,
/// starting again if a request finishes first.
private final class LoadStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// What each upload request sends.
    private static let uploadBody = Data(count: 8 << 20)

    private let load: InternetSpeedTest.Load
    private let counter: ByteCounter
    private let running = Mutex(true)
    private var session: URLSession?

    init(_ load: InternetSpeedTest.Load, counter: ByteCounter) {
        self.load = load
        self.counter = counter
        super.init()
        session = URLSession(configuration: InternetSpeedTest.configuration(), delegate: self, delegateQueue: nil)
    }

    func start() {
        next()
    }

    func stop() {
        running.withLock { $0 = false }
        session?.invalidateAndCancel()
    }

    private func next() {
        guard running.withLock({ $0 }), let session else { return }
        switch load {
        case .download(let url):
            session.dataTask(with: url).resume()
        case .upload(let url):
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            session.uploadTask(with: request, from: Self.uploadBody).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if case .download = load { counter.add(Int64(data.count)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        counter.add(bytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if error == nil { next() }
    }
}
