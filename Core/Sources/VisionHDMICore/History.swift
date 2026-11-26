// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// Every run of every test, kept with the setup it ran on, so a new cable or a
// change of connection can be seen beside the result it gave.

/// What a test ran on: how the Mac reached the network, which way the test
/// went, the strap, and the two devices. Only what a person could change.
public struct RunSetup: Codable, Sendable, Equatable {
    /// The Ethernet port in use, if any.
    public var ethernet: EthernetFact?
    public var wifi: WiFiFact?
    /// The Mac's link a network test left by, such as `en0` or `anri2`.
    public var testInterface: String?
    /// Nil with no strap plugged in.
    public var strapSpeedMbps: Int?
    public var hasStrap: Bool
    public var strapPort: StrapPortFact?
    public var strapKind: StrapKind?
    public var macName: String?
    public var macOSVersion: String?
    public var headsetName: String?
    public var visionOSVersion: String?
    /// True when the Vision Pro was on Ethernet, through its strap. Nil on Wi-Fi,
    /// and in runs saved before this was kept.
    public var headsetOnEthernet: Bool?

    public init(facts: SetupFacts, testInterface: String? = nil, catalogue: Catalogue) {
        let mac = facts.mac
        ethernet = mac?.ethernet.filter(\.hasLink).max { ($0.usableMbps ?? 0) < ($1.usableMbps ?? 0) }
        wifi = mac?.wifi
        self.testInterface = testInterface
        let strap = facts.strapLink(catalogue: catalogue)
        hasStrap = strap != nil
        strapSpeedMbps = strap?.speedMbps
        strapPort = strap == nil ? nil : mac?.strapPort
        strapKind = strap == nil ? nil : facts.strapKind(catalogue: catalogue)
        macName = mac.map { catalogue.macTitle(forIdentifier: $0.modelIdentifier) }
        macOSVersion = mac?.macOSVersion
        headsetName = facts.headset.map(catalogue.headsetTitle(for:))
        visionOSVersion = facts.headset?.visionOSVersion
        headsetOnEthernet = facts.headsetOnEthernet(catalogue: catalogue) ? true : nil
    }
}

/// One run of one test.
public struct TestRun: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case network, encode, sharpness, smoothness
    }

    public let kind: Kind
    public let measuredOn: Date
    /// Only this run's own kind is filled in.
    public let results: TestResults
    public let setup: RunSetup

    public var id: String { "\(kind.rawValue)-\(measuredOn.timeIntervalSinceReferenceDate)" }

    public init(kind: Kind, measuredOn: Date, results: TestResults, setup: RunSetup) {
        self.kind = kind
        self.measuredOn = measuredOn
        self.results = results
        self.setup = setup
    }

    private enum CodingKeys: String, CodingKey { case kind, measuredOn, results, setup }

    // A test from a newer build skips only its own runs.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = Kind(rawValue: try c.decode(String.self, forKey: .kind)) else { throw SkipEntry() }
        self.kind = kind
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        results = try c.decode(TestResults.self, forKey: .results)
        setup = try c.decode(RunSetup.self, forKey: .setup)
    }
}

/// Every test's runs, newest first, kept between launches.
public struct TestHistory: Codable, Sendable, Equatable {
    public private(set) var runs: [TestRun]
    /// Older runs of a test than this many are dropped.
    public static let keptPerTest = 30
    /// A result older than this when it arrives was measured on a setup this
    /// app didn't see, such as one saved before history was kept, so it isn't recorded.
    public static let freshFor: TimeInterval = 600

    public init(runs: [TestRun] = []) {
        self.runs = runs
    }

    // One run this build can't read leaves out only itself.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runs = (try c.decodeIfPresent([Lossy<TestRun>].self, forKey: .runs) ?? []).compactMap(\.value)
    }

    public func runs(of kind: TestRun.Kind) -> [TestRun] {
        runs.filter { $0.kind == kind }
    }

    /// Adds each result newer than the last run of its test, with the setup now.
    /// Returns true when anything was added.
    @discardableResult
    public mutating func record(_ results: TestResults, facts: SetupFacts, catalogue: Catalogue, now: Date = Date()) -> Bool {
        var added = false
        func add(_ kind: TestRun.Kind, _ measuredOn: Date?, _ only: TestResults, interface: String? = nil) {
            guard let measuredOn, now.timeIntervalSince(measuredOn) < Self.freshFor else { return }
            if let last = runs(of: kind).first, last.measuredOn >= measuredOn { return }
            runs.insert(TestRun(kind: kind, measuredOn: measuredOn, results: only, setup: RunSetup(facts: facts, testInterface: interface, catalogue: catalogue)), at: 0)
            added = true
        }
        add(.network, results.network?.measuredOn, TestResults(network: results.network), interface: results.network?.macInterface)
        add(.encode, results.encode?.measuredOn, TestResults(encode: results.encode))
        add(.sharpness, results.sharpness?.measuredOn, TestResults(sharpness: results.sharpness))
        add(.smoothness, results.smoothness?.measuredOn, TestResults(smoothness: results.smoothness))
        guard added else { return false }
        runs.sort { $0.measuredOn > $1.measuredOn }
        var counts: [TestRun.Kind: Int] = [:]
        runs = runs.filter { run in
            counts[run.kind, default: 0] += 1
            return counts[run.kind, default: 0] <= Self.keptPerTest
        }
        return true
    }
}


// MARK: - Rows

/// One run, ready to show: its result, and its setup with what changed since
/// the run before it marked.
public struct HistoryRow: Sendable, Equatable, Identifiable {
    public struct Line: Sendable, Equatable {
        public let text: String
        public let changed: Bool
    }

    public let id: String
    public let measuredOn: Date
    public let result: String
    /// Green for as good as it gets, yellow for short of it, nil for no verdict.
    public let mark: AdviceMark?
    public let lines: [Line]
}

/// The runs of one test, newest first. The oldest run has nothing to compare
/// with, so nothing on it is marked.
public func historyRows(_ kind: TestRun.Kind, history: TestHistory, catalogue: Catalogue) -> [HistoryRow] {
    let runs = history.runs(of: kind)
    return runs.enumerated().map { index, run in
        let previous = runs.indices.contains(index + 1) ? setupLines(runs[index + 1], catalogue: catalogue) : nil
        let lines = setupLines(run, catalogue: catalogue).enumerated().map { place, text in
            HistoryRow.Line(text: text, changed: previous.map { $0.indices.contains(place) && $0[place] != text } ?? false)
        }
        let (result, mark) = resultWords(run, catalogue: catalogue)
        return HistoryRow(id: run.id, measuredOn: run.measuredOn, result: result, mark: mark, lines: lines)
    }
}

/// The setup lines a test shows, always the same ones in the same order, so
/// each can be compared with the same line of the run before.
private func setupLines(_ run: TestRun, catalogue: Catalogue) -> [String] {
    let setup = run.setup
    switch run.kind {
    case .network:
        return [macLinkLine(setup, catalogue: catalogue), testPathLine(setup, catalogue: catalogue), headsetLinkLine(setup, catalogue: catalogue), strapLine(setup, catalogue: catalogue), headsetLine(setup, catalogue: catalogue)]
    case .encode:
        return [catalogue.text(.histMac, fill: ["value": setup.macName ?? catalogue.text(.yourMac), "version": setup.macOSVersion ?? "?"])]
    case .sharpness, .smoothness:
        return [headsetLine(setup, catalogue: catalogue)]
    }
}

private func macLinkLine(_ setup: RunSetup, catalogue: Catalogue) -> String {
    if let port = setup.ethernet, let speed = port.linkSpeedMbps {
        if let usb = port.usbSpeedMbps, usb < speed, usb <= catalogue.strap.slowLinkMbps {
            return catalogue.text(.histEthernetUSB2, value: speedWords(speed))
        }
        return catalogue.text(.histEthernet, value: speedWords(speed))
    }
    guard let wifi = setup.wifi else { return catalogue.text(.histOffline) }
    var words: [String] = []
    switch wifi.band {
    case .ghz6: words.append("6 GHz")
    case .ghz5: words.append("5 GHz")
    case .ghz2_4: words.append("2.4 GHz")
    case .unknown: break
    }
    if let rate = wifi.rateMbps { words.append(speedWords(rate)) }
    return trimmedLine(catalogue.text(.histWifi, value: words.joined(separator: ", ")))
}

private func testPathLine(_ setup: RunSetup, catalogue: Catalogue) -> String {
    guard let name = setup.testInterface else { return catalogue.text(.histTestUnknown) }
    if catalogue.strap.isCableInterface(name) { return catalogue.text(.histTestCable) }
    if setup.ethernet?.name == name { return catalogue.text(.histTestEthernet) }
    if setup.wifi != nil, name == "en0" { return catalogue.text(.histTestWifi) }
    return catalogue.text(.histTestOther, value: name)
}

/// How the Vision Pro reached the router: Wi-Fi, or Ethernet through its strap.
private func headsetLinkLine(_ setup: RunSetup, catalogue: Catalogue) -> String {
    catalogue.text(setup.headsetOnEthernet == true ? .histHeadsetEthernet : .histHeadsetWifi)
}

private func strapLine(_ setup: RunSetup, catalogue: Catalogue) -> String {
    if setup.headsetOnEthernet == true, !setup.hasStrap { return catalogue.text(.histStrapEthernet) }
    guard setup.hasStrap else { return catalogue.text(.histNoStrap) }
    var parts = strapParts(port: setup.strapPort, kind: setup.strapKind ?? .none, catalogue: catalogue)
    if let speed = setup.strapSpeedMbps { parts.append(catalogue.text(.histStrapSpeed, value: speedWords(speed))) }
    return catalogue.text(.histStrap, value: parts.joined(separator: ", "))
}

private func headsetLine(_ setup: RunSetup, catalogue: Catalogue) -> String {
    guard let name = setup.headsetName else { return catalogue.text(.histNoHeadset) }
    return catalogue.text(.histHeadset, fill: ["value": name, "version": setup.visionOSVersion ?? "?"])
}

private func trimmedLine(_ text: String) -> String {
    text.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
}

private func resultWords(_ run: TestRun, catalogue: Catalogue) -> (String, AdviceMark?) {
    resultSummary(run.kind, results: run.results, catalogue: catalogue).map { ($0.text, $0.mark) } ?? ("", nil)
}

/// One test's result in a sentence, such as "Carries 4K. 250 Mbps at its
/// slowest.", with a green tick for the best and a "!" for short of it. Nil
/// when that test hasn't been run.
public func resultSummary(_ kind: TestRun.Kind, results: TestResults, catalogue: Catalogue) -> (text: String, mark: AdviceMark?)? {
    let limits = catalogue.thresholds
    switch kind {
    case .network:
        guard let result = results.network else { return nil }
        let worst = result.worstSecondMbps
        let level: ScreenText = worst >= limits.mbpsFor4K ? .netCarries4K : worst >= limits.mbpsFor1440p ? .netCarries1440p : worst >= limits.mbpsFor1080p ? .netCarries1080p : .netTooSlow
        return (catalogue.text(level, value: plainNumber(worst)), level == .netCarries4K ? .good : .short)
    case .encode:
        guard let result = results.encode else { return nil }
        let passed = encodeLevels(result, catalogue: catalogue).filter(\.passed).map(\.name)
        guard let best = passed.last else { return (catalogue.text(.histEncodeNone), .short) }
        return (catalogue.text(.histEncode, value: best), best == "4K" ? .good : .short)
    case .sharpness:
        guard let result = results.sharpness else { return nil }
        switch result.lowestSameAs4K {
        case .p1080: return (catalogue.text(.histSharp1080), nil)
        case .p1440: return (catalogue.text(.histSharp1440), nil)
        case .p2160: return (catalogue.text(.histSharp4K), nil)
        }
    case .smoothness:
        guard let result = results.smoothness else { return nil }
        let rate = result.measuredRateAfterHz.map { catalogue.text(.histSmoothRate, value: plainNumber($0.rounded())) } ?? catalogue.text(.histSmoothNoRate)
        let words = result.reached120Hz ? catalogue.text(.histSmooth120) : rate
        return (words, result.reached120Hz ? .good : .short)
    }
}
