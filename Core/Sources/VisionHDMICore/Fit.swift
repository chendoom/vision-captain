// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization

// How well each way to play suits this setup, and the settings to choose, from
// the person's own tests. The rules and their words are catalogue data, keyed to
// measured numbers such as the network's slowest second, so the advice can be
// corrected with no release.

/// What the tests found, as the fit rules read it.
public struct TestFindings: Sendable, Equatable {
    /// Only a result measured on the Mac's current connection. See `AppModel.currentNetworkResult`.
    public var network: NetworkTestResult?
    public var encode: EncodeTestResult?
    public var virtualDisplayShowing: Bool
    /// The Vision Pro on Ethernet, through an adapter in the strap.
    public var headsetOnEthernet: Bool
    /// The strap's link is slow, such as USB 2 speed. See `SetupFacts.strapWarningWords`.
    public var strapSlow: Bool
    /// Mac Virtual Display measured going over the strap's cable, or over Wi-Fi. Nil when not measured.
    public var virtualDisplayOverCable: Bool?
    /// The strap's cable is plugged into this Mac.
    public var strapOnMac: Bool
    /// The Mac's facts are as it is now. False in the Vision Pro while the Mac
    /// app isn't connected: what it last heard may have changed since.
    public var macIsLive: Bool
    /// For a stream from the internet, such as GeForce NOW's, how fast it
    /// reaches the Vision Pro (`streamSpeedMbps`). Advice rules read it in place
    /// of the network test, which measures the Mac's way, not the stream's.
    public var streamMbps: Double?

    public init(network: NetworkTestResult? = nil, encode: EncodeTestResult? = nil, virtualDisplayShowing: Bool = false, headsetOnEthernet: Bool = false, strapSlow: Bool = false, virtualDisplayOverCable: Bool? = nil, strapOnMac: Bool = false, macIsLive: Bool = true) {
        self.macIsLive = macIsLive
        self.network = network
        self.encode = encode
        self.virtualDisplayShowing = virtualDisplayShowing
        self.headsetOnEthernet = headsetOnEthernet
        self.strapSlow = strapSlow
        self.virtualDisplayOverCable = virtualDisplayOverCable
        self.strapOnMac = strapOnMac
    }
}

/// What the tests found, the same in both apps.
///
/// - Parameters:
///   - testedOn: `networkConnectionKey` when the network result arrived. A result
///     from another connection is out of date, so it isn't a finding.
///   - macIsLive: false in the Vision Pro while the Mac app isn't connected.
public func makeFindings(facts: SetupFacts, testedOn: String?, macIsLive: Bool = true, catalogue: Catalogue) -> TestFindings {
    let mac = facts.mac
    var network = facts.testResults.network
    if let testedOn, testedOn != networkConnectionKey(facts, catalogue: catalogue) { network = nil }
    return TestFindings(
        network: network,
        encode: facts.testResults.encode,
        virtualDisplayShowing: macIsLive && mac?.visionVirtualDisplayActive == true,
        headsetOnEthernet: facts.headsetOnEthernet(catalogue: catalogue),
        strapSlow: facts.strapWarningWords(catalogue: catalogue) != nil,
        virtualDisplayOverCable: mac?.virtualDisplayOverCable,
        strapOnMac: facts.strapLink(catalogue: catalogue) != nil,
        macIsLive: macIsLive
    )
}

/// How sure a line of advice is, shown as its light. Green only for what this
/// app measured, so a claim nobody has tested here never looks settled.
public enum AdviceMark: String, Codable, Sendable, Equatable {
    /// Measured here, and as good as it gets. A green tick.
    case good
    /// Measured here, and short of the best. A yellow "!".
    case short
    /// Others report it. Not tested here. A grey "?".
    case reported
    /// Not yet: something has to happen first. An empty circle.
    case waiting
}

/// One line of advice, ready to show.
public struct AdviceLine: Sendable, Equatable {
    public let text: String
    /// For a tile. The same as `text` when the rule has no short form.
    public let short: String
    public let place: StepPlace?
    public let mark: AdviceMark

    /// True for a green tick.
    public var isPerfect: Bool { mark == .good }

    public init(text: String, short: String, place: StepPlace?, mark: AdviceMark) {
        self.text = text
        self.short = short
        self.place = place
        self.mark = mark
    }

    public init(text: String, short: String, place: StepPlace?, isPerfect: Bool) {
        self.init(text: text, short: short, place: place, mark: isPerfect ? .good : .short)
    }
}

private func applies(_ rule: AdviceRule, _ findings: TestFindings, _ catalogue: Catalogue) -> Bool {
    let worst = findings.streamMbps ?? findings.network?.worstSecondMbps
    if let minimum = rule.minNetworkMbps, (worst ?? -1) < minimum { return false }
    if let below = rule.belowNetworkMbps, worst.map({ $0 >= below }) ?? true { return false }
    if rule.noNetworkResult, worst != nil { return false }
    if rule.noEncodeResult, findings.encode != nil { return false }
    let levels = findings.encode.map { encodeLevels($0, catalogue: catalogue) } ?? []
    if let size = rule.encodePasses, levels.first(where: { $0.name == size })?.passed != true { return false }
    if let size = rule.encodeFails, levels.first(where: { $0.name == size })?.passed != false { return false }
    if let showing = rule.virtualDisplayShowing, showing != findings.virtualDisplayShowing { return false }
    if let wired = rule.headsetOnEthernet, wired != findings.headsetOnEthernet { return false }
    if let slow = rule.strapSlow, slow != findings.strapSlow { return false }
    if let overCable = rule.virtualDisplayOverCable, overCable != findings.virtualDisplayOverCable { return false }
    if let onMac = rule.strapOnMac, onMac != findings.strapOnMac { return false }
    return true
}

private func line(_ rule: AdviceRule, _ findings: TestFindings, _ catalogue: Catalogue) -> AdviceLine {
    func fill(_ words: String) -> String {
        var words = words
        if let worst = findings.streamMbps.map({ $0.rounded() }) ?? findings.network?.worstSecondMbps {
            words = words.replacingOccurrences(of: "{value}", with: plainNumber(worst))
        }
        if let encode = findings.encode, let best = encodeLevels(encode, catalogue: catalogue).last(where: \.passed) {
            words = words.replacingOccurrences(of: "{encode}", with: best.name)
        }
        return words
    }
    return AdviceLine(text: fill(rule.text), short: fill(rule.short ?? rule.text), place: rule.place, mark: rule.mark)
}

/// How well this route suits the setup: the first fit rule that applies.
public func fitLine(for route: Route, findings: TestFindings, catalogue: Catalogue) -> AdviceLine? {
    route.fit.first { applies($0, findings, catalogue) }.map { line($0, findings, catalogue) }
}

/// The settings to choose for this setup: every rule that applies, in order.
public func bestSettings(for route: Route, findings: TestFindings, catalogue: Catalogue) -> [AdviceLine] {
    route.bestSettings.filter { applies($0, findings, catalogue) }.map { line($0, findings, catalogue) }
}

/// The route a goal would use now: the one to try, or the one found good enough.
public func goalRoute(for target: PlayTarget, facts: SetupFacts, catalogue: Catalogue) -> Route? {
    switch goalAdvice(for: target, facts: facts, catalogue: catalogue) {
    case .tryRoute(let advice, _): advice.route
    case .allSet(let advice): advice?.route
    case .buy: nil
    }
}

/// How well a goal suits the setup, for its tile on "What do you want to do?".
public func goalFit(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> AdviceLine? {
    tierRoute(for: target, facts: facts, findings: findings, catalogue: catalogue).flatMap { fitLine(for: $0, findings: findings, catalogue: catalogue) }
}

/// The way to play on the person's own tier: one found good enough, otherwise
/// the first not tried yet, otherwise the first. Playing on your own tier never
/// turns into a shopping list. What it takes to move up belongs to the next tier.
public func tierRoute(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> Route? {
    let positions = tierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
    guard let here = positions.first(where: { $0.status == .youAreHere }) else {
        return goalRoute(for: target, facts: facts, catalogue: catalogue)
    }
    let routes = here.rung.routes.compactMap(catalogue.route).filter { $0.kind != .planned }
    let trials = facts.answers.pathTrials
    return routes.first { trials[$0.id]?.tried == true && trials[$0.id]?.goodEnough == true }
        ?? routes.first { trials[$0.id]?.tried != true }
        ?? routes.first
        ?? goalRoute(for: target, facts: facts, catalogue: catalogue)
}

// MARK: - Tiers

/// One quality tier, and where the person stands against it.
public struct TierPosition: Sendable, Equatable, Identifiable {
    public let rung: LadderRung
    /// Counting from 1.
    public let number: Int
    /// Nil while it can't be known, such as a network tier before the network test.
    public let status: LadderStatus?
    public let statusLabel: String?

    public var id: String { rung.id }
}

/// How fast a stream reaches the Vision Pro, for tiers set by speed. GeForce
/// NOW comes from the internet, through the router. Measured in the Vision Pro
/// on its current link, that's the stream's own way, Wi-Fi or cable and all.
/// Until then it's the slower of the Mac's internet download, standing in, and
/// the Vision Pro's own link: on Ethernet, the internet alone; on Wi-Fi, the
/// network test stands in for its Wi-Fi. It's never this Mac's own link, which
/// the stream doesn't touch. Before the internet is measured, the network test
/// decides, as it does for the rest.
func streamSpeedMbps(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> Double? {
    let wifi = findings.network?.worstSecondMbps
    guard target == .geforceNow else { return wifi }
    if let own = facts.currentHeadsetInternet(catalogue: catalogue) { return own.downloadMbps }
    let internet = facts.visionProInternet(catalogue: catalogue)?.result.downloadMbps
    if facts.headsetOnEthernet(catalogue: catalogue) { return internet ?? wifi }
    guard let wifi else { return nil }
    return internet.map { min($0, wifi) } ?? wifi
}

/// The tiers for one way to play, lowest first, with "you are here" marked.
///
/// Tiers made of routes use the PS5 ladder's rules: owning the hardware for a
/// tier, or finding it good enough, puts the person there, otherwise the first
/// free tier not yet used up. Tiers with a network limit, such as GeForce NOW's
/// qualities, place the person by the network test's slowest second.
public func tierPositions(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> [TierPosition] {
    // Working out one platform asks this many times over with the same facts,
    // so the last answer is kept for as long as the question is the same.
    let question = TierQuestion(target: target, facts: facts, findings: findings, catalogue: catalogue)
    if let last = lastTiers.withLock({ $0 }), last.question == question { return last.tiers }
    let tiers = workOutTierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
    lastTiers.withLock { $0 = (question, tiers) }
    return tiers
}

private struct TierQuestion: Equatable, Sendable {
    let target: PlayTarget
    let facts: SetupFacts
    let findings: TestFindings
    let catalogue: Catalogue
}

private let lastTiers = Mutex<(question: TierQuestion, tiers: [TierPosition])?>(nil)

private func workOutTierPositions(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> [TierPosition] {
    let rungs = catalogue.tiers(for: target)
    let labels = catalogue.wording.ladderStatus
    func position(_ index: Int, _ rung: LadderRung, here: Int?) -> TierPosition {
        guard let here else {
            return TierPosition(rung: rung, number: index + 1, status: nil, statusLabel: nil)
        }
        let status: LadderStatus = index < here ? .done : index == here ? .youAreHere : index == here + 1 ? .next : .later
        let label: String
        switch status {
        case .done: label = labels.done
        case .youAreHere: label = labels.youAreHere
        case .next: label = labels.next
        case .later: label = labels.later
        }
        return TierPosition(rung: rung, number: index + 1, status: status, statusLabel: label)
    }

    if rungs.contains(where: { $0.minNetworkMbps != nil }) {
        guard let worst = streamSpeedMbps(for: target, facts: facts, findings: findings, catalogue: catalogue) else {
            return rungs.enumerated().map { position($0.offset, $0.element, here: nil) }
        }
        // Below the first tier, the first is next and nothing is behind.
        let here = rungs.lastIndex { ($0.minNetworkMbps ?? 0) <= worst } ?? -1
        return rungs.enumerated().map { position($0.offset, $0.element, here: here) }
    }

    let rules = GuidanceRules(facts: goalFacts(for: target, facts: facts), catalogue: catalogue, ladderSource: rungs)
    let built = rules.ladder(here: rules.ladderIndex())
    // The rules leave out tiers this build can't read, so match them back by id.
    return rungs.enumerated().compactMap { index, rung in
        guard let placed = built.first(where: { $0.rung.id == rung.id }) else { return nil }
        return TierPosition(rung: rung, number: index + 1, status: placed.status, statusLabel: placed.statusLabel)
    }
}
