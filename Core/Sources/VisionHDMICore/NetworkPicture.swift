// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// What the tests found, one picture size at a time, and the picture of how the
// Mac, the router and the Vision Pro are joined. Each piece is green when it's
// as good as it gets and yellow when it isn't, always with words that say why.

// MARK: - Levels

/// One picture size a test checked.
public struct LevelCheck: Sendable, Equatable, Identifiable {
    /// Such as `1080p` or `4K`.
    public let name: String
    public let passed: Bool
    /// The numbers behind the light, in plain words.
    public let reason: String
    /// The picture's height, such as 1440.
    public var height: Int? = nil

    public var id: String { name }
}

/// The picture sizes, smallest first, with what each needs over the network.
private func levels(_ thresholds: Thresholds) -> [(name: String, height: Int, mbps: Double)] {
    [("1080p", 1080, thresholds.mbpsFor1080p), ("1440p", 1440, thresholds.mbpsFor1440p), ("4K", 2160, thresholds.mbpsFor4K)]
}

/// Can the network carry each size? Judged on the slowest second, never the average.
public func networkLevels(_ result: NetworkTestResult, catalogue: Catalogue) -> [LevelCheck] {
    let worst = result.worstSecondMbps
    return levels(catalogue.thresholds).map { level in
        let passed = worst >= level.mbps
        let words = catalogue.text(passed ? .levelNetworkPass : .levelNetworkFail, fill: ["value": plainNumber(worst), "need": plainNumber(level.mbps)])
        return LevelCheck(name: level.name, passed: passed, reason: words)
    }
}

/// Can this Mac send each size? A run passes when its slowest frames fit the
/// frame time and it dropped no more frames than allowed.
public func encodeLevels(_ result: EncodeTestResult, catalogue: Catalogue) -> [LevelCheck] {
    let limits = catalogue.thresholds
    return levels(limits).compactMap { level in
        guard let run = result.runs.first(where: { $0.height == level.height }) else { return nil }
        let fitsFrameTime = run.p95Ms <= limits.frameTimeMs
        let fewDrops = run.framesDropped <= limits.encodeDroppedFramesAllowed
        let words: String
        if !fitsFrameTime {
            words = catalogue.text(.levelEncodeSlow, fill: ["value": plainNumber(run.p95Ms), "need": plainNumber(limits.frameTimeMs)])
        } else if !fewDrops {
            words = catalogue.text(.levelEncodeDropped, fill: ["value": String(run.framesDropped), "need": String(limits.encodeDroppedFramesAllowed)])
        } else {
            words = catalogue.text(.levelEncodePass, fill: ["value": plainNumber(run.p95Ms), "need": plainNumber(limits.frameTimeMs)])
        }
        return LevelCheck(name: level.name, passed: fitsFrameTime && fewDrops, reason: words, height: level.height)
    }
}

/// Why the network may not carry every size, from where the slow part most likely is.
public func networkShortfallReason(mac: MacFacts?, catalogue: Catalogue) -> String {
    catalogue.text(mac?.isOnEthernet == true ? .whyNetworkHeadsetWifi : .whyNetworkBothWifi)
}

// MARK: - The picture

/// The Mac, the router and the Vision Pro, and what joins each pair.
public struct NetworkPicture: Sendable, Equatable {
    public struct Link: Sendable, Equatable {
        public let title: String
        public let detail: String
        /// Green when true, yellow when not.
        public let isPerfect: Bool
        /// True when no cable joins the two, drawn dotted. Only the line straight
        /// from the Mac to the Vision Pro can be missing: Mac Virtual Display
        /// then goes over Wi-Fi.
        public let isMissing: Bool
        /// True when nothing goes between the two right now, drawn red. Only the
        /// line straight from the Mac to the Vision Pro can be down: Mac Virtual
        /// Display isn't showing this Mac.
        public let isDown: Bool
        /// True when it can't be known now, drawn grey: in the Vision Pro, a
        /// link to the Mac while the Mac app isn't connected.
        public let isUnknown: Bool
        /// Short lines naming the parts, such as the port, the cable and the strap.
        public let parts: [String]
        /// Something that could be better on a link that works well enough, such
        /// as a strap on a USB 2 cable. The link stays green, with this as a "!" line.
        public let warning: String?

        init(title: String, detail: String, isPerfect: Bool, isMissing: Bool = false, isDown: Bool = false, isUnknown: Bool = false, parts: [String] = [], warning: String? = nil) {
            self.title = title
            self.detail = detail
            self.isPerfect = isPerfect
            self.isMissing = isMissing
            self.isDown = isDown
            self.isUnknown = isUnknown
            self.parts = parts
            self.warning = warning
        }
    }

    public let macToRouter: Link
    public let routerToHeadset: Link
    /// Mac Virtual Display, as it is now: over the strap's cable, over Wi-Fi,
    /// or not showing at all. It never goes through the router.
    public let macToHeadset: Link
    /// What goes through the router, for the middle of the picture.
    public let throughRouter: String
}

/// A short key for how the Mac reaches the network, so a network result can be
/// tied to the connection it was measured on.
public func macConnectionKey(_ mac: MacFacts?) -> String? {
    guard let mac else { return nil }
    if mac.isOnEthernet {
        let speed = mac.ethernet.compactMap(\.linkSpeedMbps).max() ?? 0
        return "ethernet-\(speed)"
    }
    if let wifi = mac.wifi { return "wifi-\(wifi.band.rawValue)" }
    return "offline"
}

/// How both ends reach the network, so a network result is tied to the links it
/// was measured on. The Vision Pro adds to the Mac's key only when it's on
/// Ethernet, so a key saved before this still matches on Wi-Fi.
public func networkConnectionKey(_ facts: SetupFacts, catalogue: Catalogue) -> String? {
    macConnectionKey(facts.mac).map { facts.headsetOnEthernet(catalogue: catalogue) ? "\($0)+headset-ethernet" : $0 }
}

/// The facts as they stand for the way the two are connected now: that
/// connection's own latest network result in place of the newest overall, and
/// the key it was measured on. With no result kept for this connection, the
/// facts are as they were and the key is nil.
public func currentConnectionFacts(_ facts: SetupFacts, catalogue: Catalogue) -> (facts: SetupFacts, testedOn: String?) {
    guard let key = networkConnectionKey(facts, catalogue: catalogue), let result = facts.testResults.networkByConnection?[key] else {
        return (facts, nil)
    }
    var current = facts
    current.testResults.network = result
    return (current, key)
}

/// - Parameters:
///   - testedOn: `networkConnectionKey` when the network result arrived. A result
///     from another connection is out of date, so it can't make a link green.
///   - macIsLive: false in the Vision Pro while the Mac app isn't connected, so
///     the Mac's links can't be known now.
public func makeNetworkPicture(facts: SetupFacts, catalogue: Catalogue, testedOn: String?, macIsLive: Bool = true) -> NetworkPicture {
    let overCable = testWentOverCable(facts, catalogue: catalogue)
    let away = NetworkPicture.Link(title: catalogue.text(.netMacAway), detail: catalogue.text(.focusOpenMacApp), isPerfect: false, isUnknown: true)
    return NetworkPicture(
        macToRouter: macIsLive ? macLink(facts.mac, catalogue: catalogue) : away,
        routerToHeadset: headsetLink(facts, catalogue: catalogue, testedOn: testedOn),
        macToHeadset: macIsLive ? directLink(facts, catalogue: catalogue) : away,
        throughRouter: catalogue.text(overCable ? .netViaRouterNoTest : .netViaRouter)
    )
}

/// True when the last network test left this Mac by the strap's cable, so it
/// measured the cable rather than the router.
func testWentOverCable(_ facts: SetupFacts, catalogue: Catalogue) -> Bool {
    guard let name = facts.testResults.network?.macInterface else { return false }
    return catalogue.strap.isCableInterface(name)
}

private func macLink(_ mac: MacFacts?, catalogue: Catalogue) -> NetworkPicture.Link {
    let good = catalogue.thresholds.ethernetGoodMbps
    if let mac, mac.isOnEthernet {
        guard let port = mac.ethernet.filter(\.hasLink).max(by: { ($0.usableMbps ?? 0) < ($1.usableMbps ?? 0) }),
              let speed = port.linkSpeedMbps, speed > 0 else {
            return .init(title: trimmed(catalogue.text(.netEthernet, value: "")), detail: catalogue.text(.netEthernetUnknownSpeed), isPerfect: true)
        }
        // A USB adapter on USB 2 can't carry what its port says. That still carries
        // far more than any stream, so it's a warning on a green link.
        if let usb = port.usbSpeedMbps, usb < speed, usb <= catalogue.strap.slowLinkMbps {
            return .init(title: catalogue.text(.netEthernet, value: speedWords(speed)), detail: catalogue.text(.netEthernetEnough), isPerfect: true, warning: catalogue.text(.netEthernetUSB2, value: speedWords(usb)))
        }
        let fast = speed >= good
        let detail = fast ? catalogue.text(.netEthernetGood) : catalogue.text(.netEthernetSlow, fill: ["value": speedWords(speed), "need": speedWords(good)])
        return .init(title: catalogue.text(.netEthernet, value: speedWords(speed)), detail: detail, isPerfect: fast)
    }
    if let wifi = mac?.wifi {
        var band: String
        let detail: String
        switch wifi.band {
        case .ghz6: (band, detail) = ("6 GHz", catalogue.text(.netWifi6))
        case .ghz5: (band, detail) = ("5 GHz", catalogue.text(.netWifiBetter))
        case .ghz2_4: (band, detail) = ("2.4 GHz", catalogue.text(.netWifi24))
        case .unknown: (band, detail) = ("", catalogue.text(.netWifiBetter))
        }
        if let rate = wifi.rateMbps { band += band.isEmpty ? speedWords(rate) : ", \(speedWords(rate))" }
        return .init(title: trimmed(catalogue.text(.netWifi, value: band)), detail: detail, isPerfect: false)
    }
    return .init(title: catalogue.text(.netOffline), detail: catalogue.text(.networkOfflineMeaning), isPerfect: false)
}

private func headsetLink(_ facts: SetupFacts, catalogue: Catalogue, testedOn: String?) -> NetworkPicture.Link {
    let title = catalogue.text(facts.headsetOnEthernet(catalogue: catalogue) ? .netHeadsetWired : .netHeadsetWifi)
    guard let result = facts.testResults.network else {
        return .init(title: title, detail: catalogue.text(.netNotTested), isPerfect: false, isUnknown: true)
    }
    // Not known: the test measured the cable, or a connection no longer in use.
    if testWentOverCable(facts, catalogue: catalogue) {
        return .init(title: title, detail: catalogue.text(.netTestOverCable), isPerfect: false, isUnknown: true)
    }
    if let testedOn, testedOn != networkConnectionKey(facts, catalogue: catalogue) {
        return .init(title: title, detail: catalogue.text(.netTestStale), isPerfect: false, isUnknown: true)
    }
    let worst = result.worstSecondMbps
    let limits = catalogue.thresholds
    let key: ScreenText
    if worst >= limits.mbpsFor4K {
        key = .netCarries4K
    } else if worst >= limits.mbpsFor1440p {
        key = .netCarries1440p
    } else if worst >= limits.mbpsFor1080p {
        key = .netCarries1080p
    } else {
        key = .netTooSlow
    }
    return .init(title: title, detail: catalogue.text(key, value: plainNumber(worst)), isPerfect: key == .netCarries4K)
}

/// The strap's cable, with its port, cable and strap, or grey when there's
/// none. Green unless Mac Virtual Display is measured going over Wi-Fi instead.
/// USB 2 speed is a warning on it, not a yellow line: Mac Virtual Display was
/// measured using far less than USB 2 carries.
private func directLink(_ facts: SetupFacts, catalogue: Catalogue) -> NetworkPicture.Link {
    let showing = facts.mac?.visionVirtualDisplayActive == true
    guard let link = facts.strapLink(catalogue: catalogue) else {
        guard showing else {
            return .init(title: catalogue.text(.netDirectDown), detail: catalogue.text(.netDirectDownText), isPerfect: false, isMissing: true, isDown: true)
        }
        // Over Wi-Fi: a cable is better.
        let owned = facts.meetsStrapNeed(catalogue: catalogue)
        return .init(title: catalogue.text(.netDirectWifi), detail: catalogue.text(owned ? .netDirectWifiStrap : .netDirectNoneText), isPerfect: false, isMissing: true)
    }
    let title = link.speedMbps.map { catalogue.text(.netDirectCable, value: speedWords($0)) } ?? catalogue.text(.netDirectCableNoSpeed)
    let overCable = facts.mac?.virtualDisplayOverCable
    var sentences: [String] = []
    let warning = facts.strapWarningWords(catalogue: catalogue)
    if facts.slowStrapMbps(catalogue: catalogue) == nil { sentences.append(catalogue.text(.netDirectFast)) }
    switch (showing, overCable) {
    case (true, true?): sentences.append(catalogue.text(.netDirectVDHere))
    case (true, false?): sentences.append(catalogue.text(.netDirectVDOnWifi))
    case (true, nil): sentences.append(catalogue.text(.netDirectVDOff))
    case (false, _): sentences = [catalogue.text(.netDirectDownText)]
    }
    if testWentOverCable(facts, catalogue: catalogue), let result = facts.testResults.network {
        sentences.append(catalogue.text(.netDirectTest, value: plainNumber(result.worstSecondMbps)))
    }
    return .init(
        title: title,
        detail: sentences.joined(separator: " "),
        isPerfect: showing && overCable != false,
        isDown: !showing,
        parts: strapParts(facts, catalogue: catalogue),
        warning: warning
    )
}

/// "Port 2 (Thunderbolt)", "Anker cable, USB 2 only" and "Developer Strap, Gen 2",
/// for whichever this Mac can read.
func strapParts(_ facts: SetupFacts, catalogue: Catalogue) -> [String] {
    strapParts(port: facts.mac?.strapPort, kind: facts.strapKind(catalogue: catalogue), catalogue: catalogue)
}

func strapParts(port: StrapPortFact?, kind: StrapKind, catalogue: Catalogue) -> [String] {
    var parts: [String] = []
    if let port {
        if let number = port.portNumber {
            let kind: ScreenText = port.portTransports.contains("CIO") ? .netPortThunderbolt : port.portIsFast ? .netPortUSB3 : .netPortUSB2
            parts.append(catalogue.text(.netPort, fill: ["value": String(number), "kind": catalogue.text(kind)]))
        }
        if let cable = port.cable {
            let maker = cable.vendorID.flatMap { catalogue.strap.cableMakers[String($0)] } ?? catalogue.text(.netCableUnknownMaker)
            let speed = cable.highestSpeedMbps.map { $0 <= catalogue.strap.slowLinkMbps ? catalogue.text(.netCableSpeed480) : catalogue.text(.netCableSpeed, value: speedWords($0)) } ?? ""
            parts.append(trimmed(catalogue.text(.netCable, fill: ["maker": maker, "speed": speed])))
        } else if port.portNumber != nil {
            parts.append(catalogue.text(.netCableNoChip))
        }
    }
    switch kind {
    case .gen1: parts.append(catalogue.text(.netStrap, value: "Gen 1"))
    case .gen2: parts.append(catalogue.text(.netStrap, value: "Gen 2"))
    case .none: parts.append(catalogue.text(.netStrapUnknown))
    }
    return parts
}

// MARK: - Numbers

/// "Ethernet, " with nothing to follow becomes "Ethernet".
private func trimmed(_ title: String) -> String {
    title.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
}

/// Such as `2.5 Gbps` or `100 Mbps`.
func speedWords(_ mbps: Int) -> String {
    guard mbps >= 1_000 else { return "\(mbps) Mbps" }
    return "\(plainNumber(Double(mbps) / 1_000)) Gbps"
}

/// A whole number when it is one, otherwise one decimal place.
func plainNumber(_ value: Double) -> String {
    if value.rounded() == value, let whole = Int(exactly: value) { return String(whole) }
    return String(format: "%.1f", value)
}
