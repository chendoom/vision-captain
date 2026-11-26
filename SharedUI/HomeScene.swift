// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// A part of the picture that opens its part in the platform's panel.
enum ScenePart: Hashable {
    case mac, headset, router, card
    case macRouter, routerHeadset, macHeadset

    /// The same part as a way to improve names it.
    var picturePart: PicturePart {
        switch self {
        case .mac: .device(.mac)
        case .headset: .device(.headset)
        case .router: .device(.router)
        case .card: .device(.captureCard)
        case .macRouter: .between(.mac, .router)
        case .routerHeadset: .between(.router, .headset)
        case .macHeadset: .between(.mac, .headset)
        }
    }
}

/// The one picture of the home, as the one screen draws it, as it is now, drawn
/// as a quiet schematic (chosen 14 Nov 2026): every device in the same
/// round tile with its symbol and its name under it; thin grey lines between
/// them; only the open platform's path in colour, each of its lines with its
/// state as a badge (✓ ! ✕ ?) and its name and number beside it. Mac games'
/// multiplayer lines show lighter, as they matter only for those games. Devices
/// the open platform doesn't use fade. A way to improve pointed at in the panel
/// is spotlit: its part gets a blue ring or glow and pulses, and everything
/// else fades further. What the last change touched has a blue dot. Clicking a
/// device or a line's words opens its part in the panel. The picture always
/// fits its space: its zoom and Arrange controls were removed for 1.0.
/// "Only what's used", top right and the same in both apps, moves the open
/// way's pieces into one line, from the game to the Vision Pro, and dims the
/// rest, smaller, in a row underneath.
struct HomeScene: View {
    @Environment(PlatformScreen.self) private var screen
    /// How far the chosen part's card was dragged from where it opened.
    @State private var cardMoved: CGSize = .zero

    /// The layout's own size. It all shows, up to a largest scale: the
    /// zoom chosen on 14 Nov 2026, when the controls were hidden.
    static let size = CGSize(width: 1080, height: 790)
    private static let largestFit = 1.13
    private static let smallestFit = 0.3

    var body: some View {
        // The picture fills all the space there is, so a piece can go anywhere in it.
        GeometryReader { outer in
            // The whole layout shows, across and down.
            // Never so small that it turns over or can't be divided by, in a window shrunk to almost nothing.
            let zoom = max(min((outer.size.width - 32) / Self.size.width, (outer.size.height - 32) / Self.size.height, Self.largestFit), Self.smallestFit)
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geometry in
                    let content = SceneLayout(saved: [:], dragging: nil, bounds: .zero).contentSize
                    let size = CGSize(width: max(geometry.size.width / zoom, content.width), height: max(geometry.size.height / zoom, content.height))
                    // In a window too small for the smallest fit, it scrolls.
                    ScrollView([.horizontal, .vertical]) {
                        SceneCanvas(size: size)
                            .environment(\.pictureFade, screen.fade)
                            .frame(width: size.width, height: size.height)
                            .scaleEffect(zoom, anchor: .topLeading)
                            .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
                    }
                    // The chosen part's card, on the picture beside the part, at its own
                    // size whatever the zoom.
                    .overlay(alignment: .topLeading) {
                        if let part = screen.chosenPart {
                            let mark = anchor(for: part, at: SceneLayout.current(screen, bounds: size))
                            PartCallout(
                                part: part,
                                anchor: CGPoint(x: mark.point.x * zoom, y: mark.point.y * zoom),
                                side: side(for: mark),
                                reach: (mark.flat ? 14 : Spot.tile / 2 + 6) * zoom + 12,
                                reachBelow: 64 * zoom + 12,
                                area: geometry.size,
                                moved: $cardMoved
                            )
                            .id(part.key)
                        }
                    }
                    .onChange(of: screen.chosenPart?.key) { cardMoved = .zero }
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.panelFill))
        // In the corner the usual picture leaves clear.
        .overlay(alignment: .topTrailing) {
            SimpleSwitch()
                .padding(12)
        }
    }

    /// Where a part is on the picture, in its own size, and whether it's a
    /// flat line, whose card goes above or below it rather than beside it.
    private func anchor(for part: FocusPart, at layout: SceneLayout) -> (point: CGPoint, flat: Bool) {
        let target = screen.focusedPlatform
        func spot(_ place: HomeSpot) -> CGPoint {
            switch place {
            case .source: layout.source(target)
            case .captureCard: layout.card
            case .router: layout.router
            case .mac: layout.mac
            case .headset: layout.headset
            }
        }
        switch part.key {
        case .virtualDisplay:
            return (layout.headset, false)
        case .controller:
            return (layout.controller, false)
        case .sound:
            return (layout.sound, false)
        case .part(.device(let place)):
            return (spot(place), false)
        case .part(.link(let a, let b)):
            // GeForce NOW's way to the router goes through the internet.
            if Set([a, b]) == [.source, .router], Spot.viaInternet(target) { return (layout.internet, false) }
            let p = spot(a), q = spot(b)
            return (CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), abs(p.y - q.y) < abs(p.x - q.x) * 0.5)
        }
    }

    /// A flat line's card goes above it, or below it, clear of its words, when
    /// there's no room above; anything else's goes toward the middle of the picture.
    private func side(for mark: (point: CGPoint, flat: Bool)) -> CalloutSide {
        if mark.flat { return .aboveOrBelow }
        return mark.point.x > Self.size.width / 2 ? .left : .right
    }
}

/// "Only what's used", on the picture's corner. Switched in either app, both follow.
private struct SimpleSwitch: View {
    @Environment(PlatformScreen.self) private var screen

    var body: some View {
        let catalogue = screen.catalogue
        Toggle(isOn: Binding(get: { screen.showsOnlyWhatsUsed }, set: { screen.setShowsOnlyWhatsUsed($0) })) {
            Text(catalogue.text(.oneSimplePicture))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .fixedSize()
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        // Solid, so the picture never shows through it.
        .background(Capsule().fill(Color.nodeFill))
        .overlay(Capsule().strokeBorder(Color.hairline, lineWidth: 1))
        .help(catalogue.text(.oneSimplePictureHelp))
    }
}
