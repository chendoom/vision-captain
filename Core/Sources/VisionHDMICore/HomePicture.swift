// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// One picture of the home, used everywhere: the Mac, the router and the Vision
// Pro where the setup status draws them, with whatever a way adds at spots that
// never move. A console or NVIDIA's servers sit top left, where a game comes
// from when it isn't the Mac, and a capture card sits between that and the Mac.
// A way's path is outlined on it, and the rest stays, faded, so the
// picture is always the one people have already seen.

/// Where a device sits in the one picture of the home.
public enum HomeSpot: Codable, Sendable, Equatable, Hashable, CaseIterable {
    /// Top left: a console or NVIDIA's servers.
    case source
    /// Left, halfway down, between the console and the Mac.
    case captureCard
    case router, mac, headset

    public init(_ kind: TierDiagram.NodeKind) {
        switch kind {
        case .ps5, .xbox, .cloud: self = .source
        case .captureCard: self = .captureCard
        case .router: self = .router
        case .mac: self = .mac
        case .headset: self = .headset
        }
    }

    /// The Mac, the router and the Vision Pro are always in the picture, used or not.
    public var isAlwaysShown: Bool {
        switch self {
        case .router, .mac, .headset: true
        case .source, .captureCard: false
        }
    }
}

/// A way's path through the one picture of the home.
public struct WayPath: Sendable, Equatable {
    public struct Device: Sendable, Equatable, Identifiable {
        public let spot: HomeSpot
        public let node: DiagramPicture.Node
        public var id: HomeSpot { spot }
    }

    /// One link, from the device nearer the game to the one nearer the headset.
    public struct Leg: Sendable, Equatable, Identifiable {
        /// Counting from 1, in the order the game travels.
        public let number: Int
        public let from: HomeSpot
        public let to: HomeSpot
        public let link: DiagramPicture.Link
        public var id: Int { number }
    }

    public let devices: [Device]
    public let legs: [Leg]

    public func device(at spot: HomeSpot) -> Device? {
        devices.first { $0.spot == spot }
    }

    /// True when a leg joins these two spots, either way round.
    public func joins(_ a: HomeSpot, _ b: HomeSpot) -> Bool {
        legs.contains { ($0.from == a && $0.to == b) || ($0.from == b && $0.to == a) }
    }
}

/// A tier's chain placed on the picture. Nil when two of its devices would need
/// the same spot, such as a console and NVIDIA's servers, which it can't show.
public func wayPath(_ picture: DiagramPicture) -> WayPath? {
    let spots = picture.nodes.map { HomeSpot($0.kind) }
    guard Set(spots).count == spots.count, picture.links.count == spots.count - 1 else { return nil }
    let devices = zip(spots, picture.nodes).map { WayPath.Device(spot: $0, node: $1) }
    let legs = picture.links.enumerated().map { index, link in
        WayPath.Leg(number: index + 1, from: spots[index], to: spots[index + 1], link: link)
    }
    return WayPath(devices: devices, legs: legs)
}

/// The tier a way is drawn for: yours when this way is yours, otherwise the
/// first that uses it. GeForce NOW's qualities share one way, so its picture is
/// judged against the quality you're on.
public func wayTier(route: String, target: PlayTarget, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> LadderRung? {
    let tiers = tierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
        .filter { $0.rung.routes.contains(route) }
    return (tiers.first { $0.status == .youAreHere } ?? tiers.first)?.rung
}

// MARK: - Only what's used

/// A piece of the one picture of the home, by the name the picture places it with.
public enum PicturePiece: String, CaseIterable, Sendable, Hashable {
    case ps5, xbox, geforceNow, multiplayer, internet, card, router, mac, headset, controller
}

/// The picture with only what a way uses ("Only what's used", decided
/// 18 Nov 2026): the way's pieces in one line, in the order the game travels,
/// with the controller under the piece it connects to, and everything else
/// dimmed in a row underneath. The same way, the same lines; only the pieces move.
public struct SimplePicture: Sendable, Equatable {
    /// Left to right, from where the game comes from to the Vision Pro.
    public let row: [PicturePiece]
    /// The piece the controller sits under, when the way connects it to one in the row.
    public let controllerUnder: PicturePiece?
    /// What the way doesn't use, in the picture's usual order.
    public let others: [PicturePiece]
}

/// A way's pieces in a line.
///
/// GeForce NOW comes in over the internet, so the internet sits between its
/// servers and the router. Mac games for someone who plays multiplayer games
/// add what only those games use before the Mac: the other players, the
/// internet and the router, so the line reads from the other players to the
/// Vision Pro.
/// - Parameters:
///   - multiplayer: Mac games or a console are open and the person plays multiplayer games.
///   - controller: where the way connects the game controller, if it says.
///   - hidden: pieces not in the picture at all, such as a console that's coming soon.
public func simplePicture(_ path: WayPath, target: PlayTarget, multiplayer: Bool, controller: ControllerLink.To?, hidden: Set<PicturePiece> = []) -> SimplePicture {
    var row: [PicturePiece] = []
    for device in path.devices {
        switch device.spot {
        case .source:
            switch target {
            case .ps5: row.append(.ps5)
            case .xbox: row.append(.xbox)
            case .geforceNow: row += [.geforceNow, .internet]
            case .macGames: break
            }
        case .captureCard: row.append(.card)
        case .router: row.append(.router)
        case .mac: row.append(.mac)
        case .headset: row.append(.headset)
        }
    }
    // Multiplayer games add the other players, the internet and the router
    // before where the game runs: the Mac, or a console (18 Nov 2026).
    if multiplayer, let first = row.first, [.mac, .ps5, .xbox].contains(first), !row.contains(.router) {
        row = [.multiplayer, .internet, .router] + row
    }
    let under: PicturePiece? = switch controller {
    case .headset: .headset
    case .mac: .mac
    case .console: row.first.flatMap { [.ps5, .xbox].contains($0) ? $0 : nil }
    case nil: nil
    }
    let controllerUnder = under.flatMap { row.contains($0) ? $0 : nil }
    let placed = Set(row + (controllerUnder == nil ? [] : [.controller]))
    return SimplePicture(row: row, controllerUnder: controllerUnder, others: PicturePiece.allCases.filter { !placed.contains($0) && !hidden.contains($0) })
}
