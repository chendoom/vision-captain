// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// What changed in the setup, and what it did to each platform. The one screen
// shows the last change on one line, with the earlier ones under History, and
// marks the parts of the picture it touched.
//
// It works by comparing two snapshots of what the screen shows, so any change
// that moves a platform is caught, whatever caused it: hardware, a setting, a
// test, or new guidance.

/// One platform as the one screen shows it: its tier and its mark.
public struct PlatformState: Codable, Sendable, Equatable {
    /// Counting from 1. Nil when below the first tier, or not known yet.
    public var tier: Int?
    public var count: Int
    public var mark: AdviceMark?

    public init(tier: Int?, count: Int, mark: AdviceMark?) {
        self.tier = tier
        self.count = count
        self.mark = mark
    }
}

/// What the one screen shows, reduced to what a change can be told from.
public struct SetupSnapshot: Codable, Sendable, Equatable {
    /// `HardwareItem` keys: the strap and known capture cards on this Mac.
    public var hardware: Set<String> = []
    /// The Mac to router link's title, such as "Ethernet, 2.5 Gbps".
    public var macRouter: String?
    /// The strap's link title. Nil with no strap.
    public var macHeadset: String?
    public var virtualDisplay = false
    public var played: [PlayTarget] = []
    public var networkMeasuredOn: Date?
    public var networkWorstMbps: Double?
    public var encodeMeasuredOn: Date?
    /// The largest picture size this Mac sent in time, such as "4K".
    public var encodeBest: String?
    /// By `PlayTarget` raw value, for the platforms played.
    public var platforms: [String: PlatformState] = [:]

    public init() {}
}

public func makeSnapshot(facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String?) -> SetupSnapshot {
    let picture = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: testedOn)
    var snapshot = SetupSnapshot()
    snapshot.hardware = facts.connectedHardware(catalogue: catalogue)
    snapshot.macRouter = picture.macToRouter.title
    snapshot.macHeadset = picture.macToHeadset.isMissing ? nil : picture.macToHeadset.title
    snapshot.virtualDisplay = findings.virtualDisplayShowing
    snapshot.played = playedPlatforms(facts.answers)
    snapshot.networkMeasuredOn = facts.testResults.network?.measuredOn
    snapshot.networkWorstMbps = facts.testResults.network?.worstSecondMbps
    snapshot.encodeMeasuredOn = facts.testResults.encode?.measuredOn
    snapshot.encodeBest = facts.testResults.encode.flatMap { encodeLevels($0, catalogue: catalogue).last(where: \.passed)?.name }
    for target in snapshot.played {
        let tiers = tierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
        let here = tiers.first { $0.status == .youAreHere }
        let verdict = platformFocus(for: target, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn).verdict
        snapshot.platforms[target.rawValue] = PlatformState(tier: here?.number, count: tiers.count, mark: verdictMark(verdict.grade))
    }
    return snapshot
}

/// A verdict as the mark a platform's state keeps: green good, yellow short,
/// red waiting, grey not known.
private func verdictMark(_ grade: ComponentGrade) -> AdviceMark? {
    switch grade {
    case .good: .good
    case .couldBeBetter: .short
    case .holdingBack: .waiting
    case .unknown, .info: nil
    }
}

/// A part of the picture a change touched, so it can be marked there.
public enum ChangedPart: String, Codable, Sendable, Hashable, CaseIterable {
    case macRouter, routerHeadset, macHeadset, captureCard, sources, mac, headset
}

/// One platform's tier or mark before and after a change.
public struct PlatformMove: Codable, Sendable, Equatable {
    public let target: PlayTarget
    public let before: PlatformState?
    public let after: PlatformState?

    /// Better: a higher tier, or the same tier with a better mark, or newly played.
    public var isBetter: Bool {
        guard let after else { return false }
        guard let before else { return true }
        if before.tier != after.tier { return (after.tier ?? 0) > (before.tier ?? 0) }
        return Self.rank(after.mark) > Self.rank(before.mark)
    }

    /// True when the tier changed. Otherwise only the mark did.
    public var tierChanged: Bool { before?.tier != after?.tier }

    private static func rank(_ mark: AdviceMark?) -> Int {
        switch mark {
        case .good: 3
        case .short: 2
        case .reported: 1
        case .waiting, nil: 0
        }
    }
}

/// One change, newest first in the log.
public struct SetupChange: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let words: String
    public let parts: Set<ChangedPart>
    public let moves: [PlatformMove]

    public init(id: UUID = UUID(), date: Date, words: String, parts: Set<ChangedPart>, moves: [PlatformMove]) {
        self.id = id
        self.date = date
        self.words = words
        self.parts = parts
        self.moves = moves
    }
}

/// What changed between two snapshots, in words, with what it did to each
/// platform. Nil when nothing the screen shows changed.
public func describeChange(from old: SetupSnapshot, to new: SetupSnapshot, date: Date, catalogue: Catalogue) -> SetupChange? {
    var phrases: [String] = []
    var parts: Set<ChangedPart> = []

    func cardName(_ key: String) -> String? {
        guard case .captureCard(let name)? = HardwareItem(key: key) else { return nil }
        return name
    }
    for key in new.hardware.subtracting(old.hardware).sorted() {
        if key == HardwareItem.strap.key {
            phrases.append(catalogue.text(.chgStrapIn))
            parts.insert(.macHeadset)
        } else if let name = cardName(key) {
            phrases.append(catalogue.text(.chgCardIn, value: name))
            parts.insert(.captureCard)
        }
    }
    for key in old.hardware.subtracting(new.hardware).sorted() {
        if key == HardwareItem.strap.key {
            phrases.append(catalogue.text(.chgStrapOut))
            parts.insert(.macHeadset)
        } else if let name = cardName(key) {
            phrases.append(catalogue.text(.chgCardOut, value: name))
            parts.insert(.captureCard)
        }
    }
    // The strap stayed, but its link changed, such as a faster cable.
    let strap = HardwareItem.strap.key
    if old.hardware.contains(strap), new.hardware.contains(strap), old.macHeadset != new.macHeadset, let title = new.macHeadset {
        phrases.append(catalogue.text(.chgStrapLink, value: title))
        parts.insert(.macHeadset)
    }
    if old.macRouter != new.macRouter, let title = new.macRouter {
        phrases.append(catalogue.text(.chgMacLink, value: title))
        parts.insert(.macRouter)
    }
    if old.virtualDisplay != new.virtualDisplay {
        phrases.append(catalogue.text(new.virtualDisplay ? .chgVirtualDisplayOn : .chgVirtualDisplayOff))
        parts.insert(.headset)
    }
    for target in new.played where !old.played.contains(target) {
        phrases.append(catalogue.text(.chgAdded, value: catalogue.wording.label(for: target)))
        parts.insert(.sources)
    }
    for target in old.played where !new.played.contains(target) {
        phrases.append(catalogue.text(.chgRemoved, value: catalogue.wording.label(for: target)))
        parts.insert(.sources)
    }
    if let measured = new.networkMeasuredOn, measured != old.networkMeasuredOn, let worst = new.networkWorstMbps {
        phrases.append(catalogue.text(.chgNetworkTest, value: plainNumber(worst)))
        parts.insert(.routerHeadset)
    }
    if let measured = new.encodeMeasuredOn, measured != old.encodeMeasuredOn {
        phrases.append(new.encodeBest.map { catalogue.text(.chgEncodeTest, value: $0) } ?? catalogue.text(.chgEncodeTestFailed))
        parts.insert(.mac)
    }

    let moves = platformOrder.compactMap { target -> PlatformMove? in
        let before = old.platforms[target.rawValue]
        let after = new.platforms[target.rawValue]
        // Adding or removing a platform is said in words. Its card says the rest.
        guard let before, let after, before != after else { return nil }
        guard before.tier != after.tier || before.mark != after.mark else { return nil }
        // Grey is not known, such as a test gone out of date: neither better nor worse.
        if before.tier == after.tier, before.mark == nil || after.mark == nil { return nil }
        return PlatformMove(target: target, before: before, after: after)
    }
    guard !phrases.isEmpty || !moves.isEmpty else { return nil }
    if phrases.isEmpty { phrases.append(catalogue.text(.chgTiers)) }
    return SetupChange(date: date, words: phrases.joined(separator: ". "), parts: parts, moves: moves)
}

/// Words for one move: "Mac games got better", or "got worse".
public func moveWords(_ move: PlatformMove, catalogue: Catalogue) -> String {
    catalogue.text(move.isBetter ? .chgBetter : .chgWorse, value: catalogue.wording.label(for: move.target))
}

/// The changes, newest first, with the snapshot they were last compared against.
public struct ChangeLog: Codable, Sendable, Equatable {
    public static let limit = 30

    public private(set) var entries: [SetupChange] = []
    public private(set) var last: SetupSnapshot?

    public init() {}

    /// Compares with the last snapshot and keeps any change. The first snapshot
    /// is only remembered, because there's nothing to compare it with.
    /// - Returns: true when something was kept, so the log should be saved.
    @discardableResult
    public mutating func update(with snapshot: SetupSnapshot, date: Date, catalogue: Catalogue) -> Bool {
        guard let last else {
            self.last = snapshot
            return true
        }
        guard snapshot != last else { return false }
        self.last = snapshot
        if let change = describeChange(from: last, to: snapshot, date: date, catalogue: catalogue) {
            entries.insert(change, at: 0)
            if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        }
        return true
    }

    public var latest: SetupChange? { entries.first }
}
