// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

extension SceneLayout {
    /// True when "Only what's used" also shows the sound's way by the Mac: the
    /// Mac relays it, and the picture's own line goes by the card and not the Mac.
    static func soundHasItsOwnWay(_ simple: SimplePicture, sound: SoundChoice?) -> Bool {
        sound?.chosen == .fromMac && simple.row.contains(.card) && simple.row.contains(.headset)
            && !simple.row.contains(.mac) && !simple.row.contains(.router)
    }

    @MainActor
    init(simple: SimplePicture, bounds: CGSize, sound: SoundChoice? = nil) {
        let middle = HomeScene.size.width / 2
        var points: [String: PicturePoint] = [:]
        func height(_ piece: PicturePiece) -> CGFloat { Self.defaults[piece.rawValue]?.y ?? Self.lineY }
        // One straight line, in the order the game travels: its first and last
        // pieces keep their heights in the whole picture, and those between sit
        // on the line joining them (decided 18 Nov 2026).
        let step = simple.row.count > 1 ? min(Self.lineGap, 860 / CGFloat(simple.row.count - 1)) : 0
        let top = simple.row.first.map(height) ?? Self.lineY
        let bottom = simple.row.last.map(height) ?? Self.lineY
        for (index, piece) in simple.row.enumerated() {
            let along = simple.row.count > 1 ? CGFloat(index) / CGFloat(simple.row.count - 1) : 0
            points[piece.rawValue] = PicturePoint(x: middle + (CGFloat(index) - CGFloat(simple.row.count - 1) / 2) * step, y: top + (bottom - top) * along)
        }
        // The controller straight under its piece, as far down as in the whole picture.
        if let under = simple.controllerUnder, let above = points[under.rawValue], let home = Self.defaults[under.rawValue] {
            let to: ControllerLink.To = switch under {
            case .mac: .mac
            case .headset: .headset
            default: .console
            }
            if let spot = Self.controllerSpot(for: to, target: under == .xbox ? .xbox : .ps5) {
                // Straight under, it needs more room than beside, for its line's words.
                let drop = max(spot.y - home.y, 150)
                if above.y + drop + Self.roomUnderATile <= HomeScene.size.height {
                    points[PicturePiece.controller.rawValue] = PicturePoint(x: above.x, y: above.y + drop)
                } else {
                    // A piece that keeps its place low in the picture, as the Vision Pro
                    // does at the end of the line, has no room under it: the tile and
                    // its name would run off the bottom. So beside it, as in the whole
                    // picture, on the side toward the middle, where there's room.
                    let inward: CGFloat = above.x > middle ? -1 : 1
                    points[PicturePiece.controller.rawValue] = PicturePoint(x: above.x + inward * Self.controllerBeside, y: above.y + (spot.y - home.y))
                }
            }
        }
        // The sound under what plays it: the card's HDMI out, the controller, or
        // the Vision Pro for the Mac's relay or until it's chosen.
        if let sound {
            let anchor: PicturePiece = switch sound.chosen {
            case .tv: .card
            case .consoleHeadphones, .consoleBluetooth: points[PicturePiece.controller.rawValue] != nil ? .controller : (simple.row.first ?? .headset)
            case .fromMac, nil: .headset
            }
            if let above = points[anchor.rawValue] {
                if above.y + 150 + Self.roomUnderATile <= HomeScene.size.height {
                    points["sound"] = PicturePoint(x: above.x, y: above.y + 150)
                } else {
                    // No room under a piece that sits low, as the Vision Pro does: its
                    // words would run off the bottom. So beside it, toward the middle.
                    let inward: CGFloat = above.x > middle ? -1 : 1
                    points["sound"] = PicturePoint(x: above.x + inward * Self.controllerBeside, y: above.y + 40)
                }
            }
        }
        // The sound's own way when the Mac relays it: the Mac and the router in
        // a rectangle over the line, from the card to the Vision Pro.
        if Self.soundHasItsOwnWay(simple, sound: sound), let card = points[PicturePiece.card.rawValue], let headset = points[PicturePiece.headset.rawValue] {
            // A rectangle on the card's line to the Vision Pro: the Mac square
            // out from the card, the router square out from the Vision Pro, on
            // the upper side (decided 20 Nov 2026).
            let along = CGSize(width: headset.x - card.x, height: headset.y - card.y)
            let length = max(hypot(along.width, along.height), 1)
            let out = Self.soundWayHeight
            // Square to the line, toward the top of the picture.
            let rise = CGSize(width: along.height / length * out, height: -along.width / length * out)
            points[PicturePiece.mac.rawValue] = PicturePoint(x: card.x + rise.width, y: card.y + rise.height)
            points[PicturePiece.router.rawValue] = PicturePoint(x: headset.x + rise.width, y: headset.y + rise.height)
        }
        // The rest in a row of small tiles wherever it clears everything the
        // way uses: the top or the bottom, in the middle or to one side.
        let used = points.values.map { CGPoint(x: $0.x, y: $0.y) }
        let rest = simple.others.filter { points[$0.rawValue] == nil }
        let count = rest.count
        let othersStep = count > 1 ? min(Self.othersGap, 940 / CGFloat(count - 1)) : 0
        let width = othersStep * CGFloat(max(count - 1, 0))
        func tiles(y: CGFloat, centre: CGFloat) -> [CGPoint] {
            (0..<count).map { CGPoint(x: centre + (CGFloat($0) - CGFloat(count - 1) / 2) * othersStep, y: y) }
        }
        func clear(_ placed: [CGPoint]) -> Bool {
            placed.allSatisfy { tile in used.allSatisfy { abs($0.x - tile.x) > 110 || abs($0.y - tile.y) > 130 } }
        }
        let left = 90 + width / 2
        let right = HomeScene.size.width - 90 - width / 2
        let choices: [(y: CGFloat, centre: CGFloat)] = [(95, middle), (770, middle), (95, right), (95, left), (770, right), (770, left)]
        let chosen = choices.first { clear(tiles(y: $0.y, centre: $0.centre)) } ?? choices[1]
        for (piece, point) in zip(rest, tiles(y: chosen.y, centre: chosen.centre)) {
            points[piece.rawValue] = PicturePoint(x: point.x, y: point.y)
        }
        let othersY = chosen.y
        let othersCentre = chosen.centre
        var edges: [String: Alignment] = [:]
        // The controller's words stay where the whole picture has them.
        for id in Self.wordsEdges.keys where id != "label.controller" {
            points[id] = PicturePoint(x: 0, y: -18)
            edges[id] = .bottom
        }
        self.init(saved: points, dragging: nil, bounds: bounds, edges: edges, othersCaption: rest.isEmpty ? nil : CGPoint(x: othersCentre, y: othersY - 50))
    }
}
