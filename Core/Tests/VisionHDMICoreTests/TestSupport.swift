// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network
import Synchronization
@testable import VisionHDMICore

/// The live catalogue file, read by path so tests can edit a copy of it.
enum CatalogueFile {
    static var url: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent() // VisionHDMICoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Core
            .deletingLastPathComponent() // vision-hdmi
            .appending(path: "catalogue/v2.json")
    }

    static func data() throws -> Data {
        try Data(contentsOf: url)
    }

    /// The real file with changes applied, as new JSON.
    static func edited(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try require(JSONSerialization.jsonObject(with: data()) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// The same, starting from other catalogue data.
    static func editedData(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// The id of the second way `withTwoWaysOnThePS5sFirstRung` adds.
    static let otherWayID = "ps5-other-app"

    /// The real catalogue with a second way, "Other app", after Vision Captain's
    /// on the PS5's first rung, as when two apps shared it. No rung of the real
    /// file has two different apps now, and the rules for one still stand. The
    /// rung's picture names each way by its title, which is what `appLabel` matches.
    static func withTwoWaysOnThePS5sFirstRung() throws -> Catalogue {
        try Catalogue.decode(edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            var ladder = object["ladder"] as? [[String: Any]] ?? []
            guard var other = routes.first(where: { $0["id"] as? String == "ps5-vision-captain" }),
                  let ours = other["title"] as? String,
                  let rung = ladder.firstIndex(where: { $0["id"] as? String == "remote-play-headset" }) else { return }
            other["id"] = otherWayID
            other["title"] = "Other app"
            other["cost"] = "The price isn't published on its site."
            other["evidence"] = "reported"
            other["play"] = ["startsOn": "headset", "steps": ["Open Other app and choose your PS5."]]
            routes.append(other)
            ladder[rung]["routes"] = ["ps5-vision-captain", otherWayID]
            ladder[rung]["diagram"] = ["nodes": [["kind": "ps5"], ["kind": "router"], ["kind": "headset", "app": "\(ours) or Other app"]], "links": ["consoleNetwork", "headsetWifi"], "needMbps": 15]
            object["routes"] = routes
            object["ladder"] = ladder
        })
    }

    /// The id of the way `withAFreeWayBelowThePS5sBest` adds, and of its rung.
    static let wayBelowID = "ps5-other-mac"
    static let rungBelowID = "other-mac"

    /// The real catalogue with a second free PS5 tier below Vision Captain's own
    /// Remote Play: "Other app on your Mac", seen on Mac Virtual Display with the
    /// controller on the Mac, as Sony's PS Remote Play was until 26 Nov 2026. No
    /// PS5 tier of the real file is free below the best free one now, and the
    /// rules for one still stand: it is a step down, never the next step up.
    static func withAFreeWayBelowThePS5sBest() throws -> Catalogue {
        try Catalogue.decode(edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            var ladder = object["ladder"] as? [[String: Any]] ?? []
            guard var below = routes.first(where: { $0["id"] as? String == "ps5-vision-captain" }) else { return }
            below["id"] = wayBelowID
            below["title"] = "Other app on your Mac"
            below["summary"] = "Other app runs on your Mac, and you see it on Mac Virtual Display."
            below["controller"] = ["to": "mac", "by": "USB"]
            below["needs"] = ["mac", "headset", "ps5"]
            below["lag"] = "Expect more lag, because the stream passes through the Mac."
            below["cost"] = "Free."
            below["evidence"] = "reported"
            below["warnings"] = [String]()
            below["sourcesOfClaim"] = [String]()
            below["fit"] = nil
            below["play"] = ["steps": ["On your Mac, open Other app and choose your PS5.", "Start a game on your PS5 and play."]]
            below["steps"] = [
                ["text": "Install Other app on your Mac.", "check": "askPerson", "place": "mac"],
                ["text": "Wearing your Vision Pro, look at your Mac, then tap Connect above it.", "check": "macVirtualDisplayActive", "place": "headset"],
                ["text": "Play for a while, then come back and say if it was good enough."],
            ]
            routes.append(below)
            ladder.insert([
                "id": rungBelowID,
                "diagram": ["nodes": [["kind": "ps5"], ["kind": "router"], ["kind": "mac", "app": "Other app"], ["kind": "headset"]], "links": ["consoleNetwork", "macNetwork", "virtualDisplay"]],
                "shortTitle": "Other app on your Mac",
                "quality": "Up to 1080p, with more lag",
                "cost": "Free",
                "title": "Other app on your Mac",
                "summary": "Free, seen on Mac Virtual Display, with more lag.",
                "buy": "Nothing.",
                "evidence": "reported",
                "routes": [wayBelowID],
            ], at: 0)
            object["routes"] = routes
            object["ladder"] = ladder
        })
    }

    /// A valid file whose version is `offset` above the built-in one.
    static func newer(by offset: Int = 1) throws -> Data {
        try edited { $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + offset }
    }
}

struct NilInTest: Error {}

/// Unwraps in helpers outside a `@Test`, where the `#require` macro isn't useful.
func require<T>(_ value: T?) throws -> T {
    guard let value else { throw NilInTest() }
    return value
}

/// A fake web server. Tests using it must run one at a time.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Reply: Sendable {
        case status(Int, body: Data = Data(), headers: [String: String] = [:])
        case hang
        case failure(URLError.Code)
    }

    private static let currentReply = Mutex<Reply>(.status(404))
    private static let seen = Mutex<[URLRequest]>([])

    static func reply(with reply: Reply) {
        currentReply.withLock { $0 = reply }
        seen.withLock { $0 = [] }
    }

    static var requests: [URLRequest] {
        seen.withLock { $0 }
    }

    static func session() -> URLSession {
        let configuration = CatalogueStore.anonymousConfiguration()
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.withLock { $0.append(request) }
        let reply = Self.currentReply.withLock { $0 }
        guard let client, let url = request.url else { return }
        switch reply {
        case .hang:
            break
        case .failure(let code):
            client.urlProtocol(self, didFailWithError: URLError(code))
        case .status(let status, let body, let headers):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
            if let response {
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if !body.isEmpty {
                client.urlProtocol(self, didLoad: body)
            }
            client.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

/// A real web server on loopback that records one request, so a test can see
/// every header, including ones the system adds.
final class HeaderServer: Sendable {
    private let listener: NWListener
    private let heads = AsyncStream<String>.makeStream()
    let url: URL

    private init(listener: NWListener, port: UInt16) throws {
        self.listener = listener
        url = try require(URL(string: "http://127.0.0.1:\(port)/catalogue.json"))
    }

    static func start() async throws -> HeaderServer {
        let listener = try NWListener(using: .tcp, on: .any)
        let (ports, sink) = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { [weak listener] state in
            if case .ready = state, let port = listener?.port?.rawValue { sink.yield(port) }
        }
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: DispatchQueue(label: "test.server"))
        var iterator = ports.makeAsyncIterator()
        let server = try HeaderServer(listener: listener, port: try require(await iterator.next()))
        let heads = server.heads.continuation
        listener.newConnectionHandler = { connection in
            connection.start(queue: DispatchQueue(label: "test.server.connection"))
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, _, _ in
                heads.yield(String(decoding: data ?? Data(), as: UTF8.self))
                let reply = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return server
    }

    func requestHead() async -> String {
        var iterator = heads.stream.makeAsyncIterator()
        return await iterator.next() ?? ""
    }

    func stop() {
        listener.cancel()
    }
}

/// A clock tests can move.
final class TestClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { current.withLock { $0 } }

    func advance(hours: Double) {
        current.withLock { $0 = $0.addingTimeInterval(hours * 3600) }
    }
}

func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "vision-hdmi-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Waits for something that happens on another task.
func eventually(seconds: Double = 8, _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

/// Both people say yes, as they would on seeing one code on both screens: the
/// Mac's is pressed once its window shows the code the Vision Pro shows.
func bothAgree(_ host: HostLink) -> @Sendable (String) async -> Bool {
    { code in
        guard await eventually({ await host.pairingWindow?.code == code }) else { return false }
        await host.confirmPairingCode()
        return true
    }
}

// MARK: - Sample facts

func sampleMac(
    wifi: WiFiFact? = WiFiFact(band: .ghz5, rateMbps: 866),
    ethernet: [EthernetFact] = [],
    captureDevices: [CaptureDeviceFact] = [],
    displayNames: [String] = ["Built-in Retina Display"],
    virtualDisplay: Bool = false,
    controllers: [ControllerFact]? = [sampleController]
) -> MacFacts {
    MacFacts(
        modelIdentifier: "Mac16,13",
        friendlyName: "MacBook Air (15-inch, M4)",
        chipName: "Apple M4",
        macOSVersion: "27.0.1",
        memoryGB: 24,
        hardwareH264Encode: true,
        hardwareHEVCEncode: true,
        captureDevices: captureDevices,
        wifi: wifi,
        ethernet: ethernet,
        displayNames: displayNames,
        visionVirtualDisplayActive: virtualDisplay,
        controllers: controllers
    )
}

/// A PS5 controller, as the GameController framework names it.
let sampleController = ControllerFact(name: "DualSense Wireless Controller", category: "DualSense")

func sampleHeadset(
    model: HeadsetModel = .m5,
    identifier: String = "RealityDevice17,1",
    captureDevices: [CaptureDeviceFact] = [],
    thermal: ThermalStateFact = .nominal,
    displayRate: Double? = nil,
    controllers: [ControllerFact]? = [sampleController]
) -> HeadsetFacts {
    HeadsetFacts(
        model: model,
        modelIdentifier: identifier,
        visionOSVersion: "27.2",
        hardwareAV1Decode: true,
        captureDevices: captureDevices,
        networkInterfaceTypes: ["wifi"],
        thermalState: thermal,
        measuredDisplayRateHz: displayRate,
        controllers: controllers
    )
}

let sampleCard = CaptureDeviceFact(
    name: "Game Capture 4K X",
    modelID: "UVC Camera VendorID_1 ProductID_2",
    formats: [CaptureFormatFact(width: 3840, height: 2160, maxFPS: 60, fourCC: "420v")],
    usbSpeedMbps: 10000
)

func networkResult(worst: Double, average: Double? = nil) -> NetworkTestResult {
    NetworkTestResult(averageMbps: average ?? worst, worstSecondMbps: worst, medianRoundTripMs: 4, jitterMs: 2, durationSeconds: 10)
}
