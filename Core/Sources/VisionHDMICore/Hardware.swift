// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// MARK: - Hardware that moves tiers

/// A piece of hardware that changes what a person can play: a Developer Strap
/// or a capture card on this Mac. The change log keeps the set it last saw.
public enum HardwareItem: Sendable, Equatable, Hashable {
    case strap
    /// A capture card on this Mac, by the name the Mac gives it.
    case captureCard(name: String)

    /// What's kept between launches, such as `strap` or `card:Elgato 4K X`.
    public var key: String {
        switch self {
        case .strap: "strap"
        case .captureCard(let name): "card:\(name)"
        }
    }

    init?(key: String) {
        if key == "strap" { self = .strap; return }
        guard key.hasPrefix("card:") else { return nil }
        self = .captureCard(name: String(key.dropFirst("card:".count)))
    }
}

extension SetupFacts {
    /// The hardware on this Mac that can move a tier, as keys to keep between
    /// launches. Empty until this Mac has been read. Only cards the catalogue
    /// knows count, so ticking "I have a capture card" isn't news. Cards in the
    /// Vision Pro are left out: they come and go with the headset's connection.
    public func connectedHardware(catalogue: Catalogue) -> Set<String> {
        guard let mac else { return [] }
        let cards = mac.captureDevices.filter(catalogue.isCaptureCard)
        var keys = Set(cards.map { HardwareItem.captureCard(name: $0.name).key })
        if hasStrapInUse(catalogue: catalogue) { keys.insert(HardwareItem.strap.key) }
        return keys
    }
}

// MARK: - Which link Mac Virtual Display uses

/// What a Mac's links sent between two readings of their byte counters: the
/// strap's cable, and the Wi-Fi links Mac Virtual Display uses without one.
public struct LinkTraffic: Sendable, Equatable {
    public let cableBytes: UInt64
    public let wifiBytes: UInt64

    /// Below this in a second, too little was sent to tell. Mac Virtual Display
    /// showing a still screen sent about 20 KB a second over a strap, and much
    /// more once anything moved.
    public static let leastBytesToJudge: UInt64 = 4_000

    public init(cableBytes: UInt64, wifiBytes: UInt64) {
        self.cableBytes = cableBytes
        self.wifiBytes = wifiBytes
    }

    /// From two readings of bytes sent, by link name such as `anri2`. The
    /// counters are 32 bits and wrap, so each difference wraps too. A link
    /// that's in only one reading came or went in between, so it's left out.
    public init(before: [String: UInt32], after: [String: UInt32], strap: StrapTable) {
        func sent(_ prefixes: [String]) -> UInt64 {
            after.reduce(0) { total, entry in
                guard prefixes.contains(where: entry.key.hasPrefix), let old = before[entry.key] else { return total }
                return total + UInt64(entry.value &- old)
            }
        }
        self.init(cableBytes: sent(strap.cableInterfacePrefixes), wifiBytes: sent(strap.wifiInterfacePrefixes))
    }

    /// True when the cable carried most of it, false when Wi-Fi did, nil when
    /// too little was sent to tell.
    public var isOverCable: Bool? {
        guard max(cableBytes, wifiBytes) >= Self.leastBytesToJudge else { return nil }
        return cableBytes > wifiBytes
    }
}
