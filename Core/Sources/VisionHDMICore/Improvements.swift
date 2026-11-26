// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// What would make one platform better, each tied to the part of the one picture
// of the home it's about, so pointing at it there can light that part up. A fix
// that helps more than one platform is listed under each, because each card
// lists everything that would improve its own platform.

/// Something that could be better on a link, and what to do about it.
public struct LinkWarning: Sendable, Equatable {
    /// What to do, such as "Swap the strap's cable for a faster one".
    public let fix: String
    /// Why, with the numbers.
    public let text: String
}

/// A part of the one picture of the home: a device, or the line between two.
public enum PicturePart: Codable, Sendable, Hashable {
    case device(HomeSpot)
    case link(HomeSpot, HomeSpot)

    /// The line between two spots, the same whichever way round.
    public static func between(_ a: HomeSpot, _ b: HomeSpot) -> PicturePart {
        let order = HomeSpot.allCases
        let first = order.firstIndex(of: a) ?? 0
        let second = order.firstIndex(of: b) ?? 0
        return first <= second ? .link(a, b) : .link(b, a)
    }

    /// A line's two ends, or the device itself.
    public var devices: [HomeSpot] {
        switch self {
        case .device(let spot): [spot]
        case .link(let a, let b): [a, b]
        }
    }
}

/// A test this app runs, other than the network test, which the one screen asks
/// for before anything else.
public enum SetupTest: Sendable, Equatable {
    /// The Wi-Fi, or cable, from this Mac to the Vision Pro.
    case network
    /// The Mac turns test video into a stream.
    case encode
    case sharpness, smoothness
    /// This Mac's internet, with macOS's own network test.
    case internet
    /// The Vision Pro's internet, measured in the Vision Pro.
    case headsetInternet
}

/// One way to make a platform better.
public struct Improvement: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Something on its path that costs nothing to put right, or little.
        case fix
        /// A setting to choose in an app.
        case setting
        case test(SetupTest)
        /// What the next medal takes.
        case nextTier
    }

    /// The same for the same fix on every platform, so it reads as one thing.
    public let id: String
    public let kind: Kind
    public let title: String
    /// Why, or what it takes.
    public let text: String
    /// Where it is on the picture. Empty when it has no one place there.
    public let parts: Set<PicturePart>
    /// The next tier's own name, such as "Mac Virtual Display over a cable".
    public var tierName: String? = nil
    /// The next tier takes something you'd have to get: gear still to buy,
    /// such as a strap or a capture card, or a faster network. A free one,
    /// such as an app on the Mac you have, doesn't.
    public var needsNewGear = false
    /// For the next medal: none of its ways is built yet, such as the cable
    /// stream. It's listed as coming, but it can't make a verdict yellow.
    public var isPlannedOnly = false
    /// For the next medal: what gets harder there, such as sound.
    public var caveat: String? = nil
}

/// A platform's ways to improve, cheapest first: fixes on its path, and for
/// Mac games on this Mac's link to the router, its app settings, tests not run
/// yet, then what the next tier takes.
///
/// - Parameter testedOn: `networkConnectionKey` when the network result arrived.
public func improvements(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String? = nil) -> [Improvement] {
    improvements(for: target, on: tierRoute(for: target, facts: facts, findings: findings, catalogue: catalogue), facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn)
}

/// The same, for one way to play, such as a lower one that works now.
func improvements(for target: PlayTarget, on route: Route?, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String?) -> [Improvement] {
    let path = route.flatMap { route in
        wayTier(route: route.id, target: target, facts: facts, findings: findings, catalogue: catalogue)
            .flatMap { makeWayDiagram(route, on: $0, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn) }
            .flatMap(wayPath)
    }
    var list: [Improvement] = []

    for leg in path?.legs ?? [] {
        guard let fix = leg.link.fix else { continue }
        list.append(Improvement(id: "fix:\(fix)", kind: .fix, title: fix, text: leg.link.warning ?? leg.link.detail, parts: [.between(leg.from, leg.to)]))
    }

    // Multiplayer Mac games play over this Mac's own link to the router, which
    // isn't on Mac games' path to the Vision Pro.
    if target == .macGames, facts.mac != nil {
        let link = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: testedOn).macToRouter
        let fix: ScreenText? = link.warning != nil ? .fixEthernetUSB3 : link.isPerfect ? nil : .fixMacNetwork
        if let fix {
            let title = catalogue.text(fix)
            list.append(Improvement(id: "fix:\(title)", kind: .fix, title: title, text: link.warning ?? multiplayerWords(link, mac: facts.mac, catalogue: catalogue), parts: [.between(.mac, .router)]))
        }
    }

    if let route {
        // GeForce NOW's quality is set by how fast the stream reaches the Vision Pro.
        var findings = findings
        if target == .geforceNow { findings.streamMbps = streamSpeedMbps(for: target, facts: facts, findings: findings, catalogue: catalogue) }
        for setting in bestSettings(for: route, findings: findings, catalogue: catalogue) {
            list.append(Improvement(id: "setting:\(setting.short)", kind: .setting, title: setting.short, text: setting.text, parts: parts(for: setting.place)))
        }
    }

    // The Mac's test matters only where the game passes through the Mac.
    if path?.device(at: .mac) != nil, facts.testResults.encode == nil {
        list.append(test(.encode, .checkEncodeTitle, .checkEncodeText, at: .mac, catalogue: catalogue))
    }
    if facts.testResults.sharpness == nil {
        list.append(test(.sharpness, .checkSharpnessTitle, .checkSharpnessText, at: .headset, catalogue: catalogue))
    }
    if facts.testResults.smoothness == nil {
        list.append(test(.smoothness, .checkSmoothnessTitle, .checkSmoothnessText, at: .headset, catalogue: catalogue))
    }

    if let next = nextTier(for: target, yours: path, showing: route?.id, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn) {
        list.append(next)
    }
    return list
}

private func test(_ test: SetupTest, _ title: ScreenText, _ text: ScreenText, at spot: HomeSpot, catalogue: Catalogue) -> Improvement {
    Improvement(id: "test:\(test)", kind: .test(test), title: catalogue.text(title), text: catalogue.text(text), parts: [.device(spot)])
}

private func parts(for place: StepPlace?) -> Set<PicturePart> {
    switch place {
    case .mac: [.device(.mac)]
    case .headset: [.device(.headset)]
    case .both: [.device(.mac), .device(.headset)]
    case .console: [.device(.source)]
    case nil: []
    }
}

/// The next tier, lit where it differs from yours: the devices it adds, and
/// the links it joins differently or that fall short of what it needs. A link
/// this app can't see, such as the console's, isn't lit for that alone.
///
/// - Parameter showing: the way these improvements are for. It can be one the
///   person chose from a higher tier than their own, and then the next tier
///   is the one they're looking at, so there's nothing further to name.
private func nextTier(for target: PlayTarget, yours: WayPath?, showing: String?, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String?) -> Improvement? {
    let tiers = tierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
    guard let nextIndex = tiers.firstIndex(where: { $0.status == .next }) else { return nil }
    var next = tiers[nextIndex]
    // The way shown is the next tier's own, and not also theirs (as GeForce NOW
    // at a higher quality is): further is the first tier above it with a way
    // that's built, if there is one.
    if let showing, let here = tiers.first(where: { $0.status == .youAreHere }),
       next.rung.routes.contains(showing), !here.rung.routes.contains(showing) {
        let above = tiers[(nextIndex + 1)...].first { tier in
            tier.rung.routes.compactMap(catalogue.route).contains { $0.kind != .planned }
        }
        guard let above else { return nil }
        next = above
    }
    let routes = next.rung.routes.compactMap(catalogue.route)
    let route = routes.first { $0.kind != .planned } ?? routes.first
    let path = route
        .flatMap { makeWayDiagram($0, on: next.rung, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn) }
        .flatMap(wayPath)
    var lit = Set<PicturePart>()
    for device in path?.devices ?? [] where yours?.device(at: device.spot) == nil {
        lit.insert(.device(device.spot))
    }
    for leg in path?.legs ?? [] where yours?.joins(leg.from, leg.to) != true || [.couldBeBetter, .needsBuying].contains(leg.link.state) {
        lit.insert(.between(leg.from, leg.to))
    }
    let title = catalogue.text(.fixNextTier, value: next.rung.shortTitle ?? next.rung.title)
    let text = [next.rung.shortTitle == nil ? nil : next.rung.title, next.rung.cost].compactMap { $0 }.joined(separator: " · ")
    let needsNewGear = next.rung.minNetworkMbps != nil || (path?.legs.contains { $0.link.state == .needsBuying } ?? true)
    let plannedOnly = !routes.isEmpty && routes.allSatisfy { $0.kind == .planned }
    return Improvement(id: "next:\(target.rawValue):\(next.rung.id)", kind: .nextTier, title: title, text: text, parts: lit, tierName: next.rung.shortTitle ?? next.rung.title, needsNewGear: needsNewGear, isPlannedOnly: plannedOnly, caveat: next.rung.caveat)
}
