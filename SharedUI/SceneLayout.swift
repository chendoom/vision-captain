// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// Sizes and rules for the picture, in its own size.
enum Spot {
    /// GeForce NOW comes over the internet; the consoles are on your home network.
    static func viaInternet(_ target: PlayTarget) -> Bool { target == .geforceNow }

    static let sources: [PlayTarget] = [.ps5, .xbox, .geforceNow]
    /// Every device's round tile; the controller's is smaller.
    static let tile: CGFloat = 68
    static let smallTile: CGFloat = 56
    /// A piece dimmed under the line with "Only what's used" on, and the most its words take across.
    static let otherTile: CGFloat = 44
    static let otherWordsWidth: CGFloat = 124
    /// The widest a piece's second line of words gets before it wraps.
    static let subtitleWidth: CGFloat = 170
    /// Where a tile's change dot sits from its centre: on its rim, up and to the right.
    static let rim = CGSize(width: 52, height: 52)
}

/// Where each piece of the picture sits: where it always has, or where it was
/// dragged to. A line's words sit at its middle, moved by however far they were
/// dragged, so they follow their line when its ends move.
struct SceneLayout {
    /// Where the devices sit until moved: the arrangement chosen on 14 Nov 2026,
    /// lined up and symmetrical about the middle. The router, the internet
    /// above it, the capture card below it and the controller share the
    /// middle; Xbox over the Mac on the left, PS5 over the Vision Pro on the
    /// right, evenly either side; GeForce NOW and multiplayer games above the
    /// internet. The Mac and the Vision Pro sit level, closer up under the
    /// consoles, with the controller in front between them.
    static let defaults: [String: CGPoint] = [
        "xbox": CGPoint(x: 197, y: 310), "router": CGPoint(x: 540, y: 310), "ps5": CGPoint(x: 883, y: 310),
        "geforceNow": CGPoint(x: 427, y: 48), "multiplayer": CGPoint(x: 653, y: 48),
        "internet": CGPoint(x: 540, y: 157), "card": CGPoint(x: 540, y: 480),
        "mac": CGPoint(x: 197, y: 612), "headset": CGPoint(x: 883, y: 612),
        // The controller, where you sit: in front, between the Mac and the Vision Pro.
        "controller": CGPoint(x: 540, y: 728),
    ]

    /// Where a line's words sit until moved: one edge or corner of them held
    /// just off the line's badge, on the side away from the other lines, so
    /// they never cover it however long they are: under a flat line, out to
    /// the side of a slanted one. This is how far that edge is from the line's
    /// middle; `wordsEdges` says which edge. A console's HDMI words mirror for
    /// one on the left.
    static let defaultOffsets: [String: CGSize] = [
        "label.macRouter": CGSize(width: -14, height: -6),
        "label.routerHeadset": CGSize(width: 14, height: -6),
        "label.macHeadset": CGSize(width: 0, height: 16),
        "label.trunk": CGSize(width: 0, height: 16),
        "label.hdmi": CGSize(width: 14, height: 8),
        "label.usb": CGSize(width: 14, height: 8),
        "label.controller": CGSize(width: 0, height: 20),
        "label.cardHeadset": CGSize(width: 12, height: -6),
    ]

    /// Which edge of a line's words its place holds.
    static let wordsEdges: [String: Alignment] = [
        "label.macRouter": .bottomTrailing,
        "label.routerHeadset": .bottomLeading,
        "label.macHeadset": .top,
        "label.trunk": .top,
        "label.hdmi": .topLeading,
        "label.usb": .topLeading,
        "label.controller": .top,
        "label.cardHeadset": .bottomLeading,
    ]

    /// The edge of a line's words its place holds, flipped left to right when mirrored.
    func edge(_ id: String, mirrored: Bool = false) -> Alignment {
        let edge = edges[id] ?? Self.wordsEdges[id] ?? .center
        guard mirrored else { return edge }
        switch edge {
        case .topLeading: return .topTrailing
        case .topTrailing: return .topLeading
        case .bottomLeading: return .bottomTrailing
        case .bottomTrailing: return .bottomLeading
        case .leading: return .trailing
        case .trailing: return .leading
        default: return edge
        }
    }

    let saved: [String: PicturePoint]
    /// The piece being dragged now, and by how much.
    let dragging: Dragging?
    /// The picture's size now, which a dragged piece stays inside.
    let bounds: CGSize
    /// In place of `wordsEdges`, by line.
    var edges: [String: Alignment] = [:]
    /// With "Only what's used" on, where "Not used for…" goes over the dimmed row.
    var othersCaption: CGPoint?
    /// Where the controller sits, beside what the open way connects it to. Nil
    /// keeps it in front, between the Mac and the Vision Pro.
    var controllerSpot: CGPoint? = nil
    /// Where the sound's node sits, by what plays it, on a way that has one.
    var soundSpot: CGPoint? = nil

    /// Beside what plays the sound: by the controller for headphones or
    /// Bluetooth on the console, otherwise in front, under the capture card,
    /// between the Mac and the Vision Pro (decided 18 Nov 2026).
    static func soundSpot(for way: SoundWay?, target: PlayTarget?) -> CGPoint {
        switch way {
        case .consoleHeadphones, .consoleBluetooth: target == .xbox ? CGPoint(x: 70, y: 170) : CGPoint(x: 1010, y: 170)
        case .tv, .fromMac, nil: CGPoint(x: 540, y: 728)
        }
    }

    /// Beside what the controller connects to, so its line stays short: level
    /// with and outside a console, or outside the Mac or the Vision Pro (decided 18 Nov 2026).
    static func controllerSpot(for to: ControllerLink.To?, target: PlayTarget?) -> CGPoint? {
        switch to {
        // Level with the console, outside it (decided 18 Nov 2026).
        case .console: target == .xbox ? CGPoint(x: 70, y: 310) : CGPoint(x: 1010, y: 310)
        case .headset: CGPoint(x: 1005, y: 712)
        case .mac: CGPoint(x: 75, y: 712)
        case nil: nil
        }
    }

    /// The whole home, with the controller beside what the open way connects it to.
    @MainActor
    static func full(_ screen: PlatformScreen, bounds: CGSize) -> SceneLayout {
        let sound = screen.focus.parts.first { $0.key == .sound }?.soundChoice
        return SceneLayout(saved: [:], dragging: nil, bounds: bounds, controllerSpot: controllerSpot(for: screen.focus.controller?.to, target: screen.focusedPlatform), soundSpot: sound.map { soundSpot(for: $0.chosen, target: screen.focusedPlatform) })
    }

    static func isLabel(_ id: String) -> Bool { id.hasPrefix("label.") }

    /// The layout as it is now: the usual one or, with "Only what's used" on, the line.
    @MainActor
    static func current(_ screen: PlatformScreen, bounds: CGSize) -> SceneLayout {
        screen.simple.map { SceneLayout(simple: $0, bounds: bounds, sound: screen.focus.parts.first { $0.key == .sound }?.soundChoice) } ?? .full(screen, bounds: bounds)
    }

    /// "Only what's used": the way's pieces in a line across the middle, at
    /// most `lineGap` apart, the controller under its piece, and the rest in a
    /// row of small tiles along the bottom. Every line's words sit above it,
    /// clear of the names and apps under the tiles.
    static let lineY: CGFloat = 300
    static let lineGap: CGFloat = 420
    /// How far the sound's way stands off the line with "Only what's used" on.
    static let soundWayHeight: CGFloat = 220
    static let controllerDrop: CGFloat = 240
    /// A tile's lower half, its name and the line under the name.
    static let roomUnderATile: CGFloat = 72
    /// How far to the side of its piece the controller sits when it can't go under.
    static let controllerBeside: CGFloat = 210
    static let othersY: CGFloat = 712
    static let othersGap: CGFloat = 132

    /// A device's centre, kept inside the picture.
    func spot(_ id: String) -> CGPoint {
        var point = saved[id].map { CGPoint(x: $0.x, y: $0.y) } ?? (id == "controller" ? controllerSpot : nil) ?? (id == "sound" ? soundSpot : nil) ?? Self.defaults[id] ?? .zero
        point.x += shift.width
        point.y += shift.height
        if let dragging, dragging.id == id {
            point.x += dragging.by.width
            point.y += dragging.by.height
        }
        return dragging?.id == id ? inside(point) : point
    }

    /// How far every piece is moved so the home sits in the middle of a picture
    /// with more room than it needs, such as in a tall or a very wide window,
    /// rather than in its top left corner (decided 18 Nov 2026).
    var shift: CGSize {
        CGSize(width: max(0, (bounds.width - HomeScene.size.width) / 2), height: max(0, (bounds.height - HomeScene.size.height) / 2))
    }

    /// How much room the pieces take, wherever they are.
    var contentSize: CGSize {
        let centres = Self.defaults.keys.map(spot)
        return CGSize(width: (centres.map(\.x).max() ?? 0) + 120, height: (centres.map(\.y).max() ?? 0) + 60)
    }

    /// How far a line's words were moved from its middle.
    /// - Parameter mirrored: the usual offset flipped left to right.
    func offset(_ id: String, mirrored: Bool = false) -> CGSize {
        let usual = Self.defaultOffsets[id].map { CGSize(width: mirrored ? -$0.width : $0.width, height: $0.height) }
        var offset = saved[id].map { CGSize(width: $0.x, height: $0.y) } ?? usual ?? .zero
        if let dragging, dragging.id == id {
            offset.width += dragging.by.width
            offset.height += dragging.by.height
        }
        return offset
    }

    /// Kept inside the picture as it is now.
    func inside(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 40), max(bounds.width - 40, 40)), y: min(max(point.y, 30), max(bounds.height - 30, 30)))
    }

    func source(_ target: PlayTarget) -> CGPoint { target == .macGames ? mac : spot(target.rawValue) }
    var multiplayer: CGPoint { spot("multiplayer") }
    var router: CGPoint { spot("router") }
    var internet: CGPoint { spot("internet") }
    var card: CGPoint { spot("card") }
    var mac: CGPoint { spot("mac") }
    var headset: CGPoint { spot("headset") }
    var controller: CGPoint { spot("controller") }
    var sound: CGPoint { spot("sound") }

    func label(_ id: String, between a: CGPoint, _ b: CGPoint, mirrored: Bool = false) -> CGPoint {
        let moved = offset(id, mirrored: mirrored)
        return CGPoint(x: (a.x + b.x) / 2 + moved.width, y: (a.y + b.y) / 2 + moved.height)
    }
    var macRouterLabel: CGPoint { label("label.macRouter", between: mac, router) }
    var routerHeadsetLabel: CGPoint { label("label.routerHeadset", between: router, headset) }
    var macHeadsetLabel: CGPoint { label("label.macHeadset", between: mac, headset) }
    func trunkLabel(_ target: PlayTarget) -> CGPoint { label("label.trunk", between: source(target), router) }
    func hdmiLabel(_ target: PlayTarget) -> CGPoint { label("label.hdmi", between: source(target), card, mirrored: source(target).x < card.x) }
    func controllerLabel(to target: CGPoint) -> CGPoint { label("label.controller", between: controller, target) }
    var usbLabel: CGPoint { label("label.usb", between: card, mac) }
    var cardHeadsetLabel: CGPoint { label("label.cardHeadset", between: card, headset) }
}

/// A piece being dragged, and by how much so far.
struct Dragging: Equatable {
    var id: String
    var by: CGSize
}
