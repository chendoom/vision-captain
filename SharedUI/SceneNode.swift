// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

// MARK: - Drawing

enum NodeStyle {
    case normal
    /// Something you could add: dotted, quiet.
    case ghost
    /// Expected but not there yet, such as the Vision Pro app not open.
    case waiting
    /// There, and about to connect.
    case pending
}

/// A device: its symbol in a round tile, its name under it, or beside it for
/// the internet. On the open path its rim is blue; lit, a thick blue ring
/// that pulses. Faded, its symbol and words dim but the tile stays solid, so no
/// line shows through it. The words sit outside the tile's frame, so the
/// device's place is its tile's centre.
struct SceneNode: View {
    @Environment(\.pictureFade) private var fade
    let symbol: String
    let title: String
    let subtitle: String?
    var diameter: CGFloat = Spot.tile
    let style: NodeStyle
    let outlined: Bool
    let faded: Bool
    var spotlit = false
    /// Its words to the right rather than under it.
    var wordsBeside = false
    /// Dimmed under the line of "Only what's used": a smaller tile, its words
    /// smaller and cut to the room between its neighbours.
    var compact = false

    private var size: CGFloat { compact ? Spot.otherTile : diameter }

    var body: some View {
        ZStack {
            // What isn't used takes the picture's own colour, like what could be
            // added, so no unused piece stands out as a solid disc (decided 18 Nov 2026).
            Circle().fill(style == .ghost || faded ? Color.panelFill : Color.nodeFill)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38))
                .foregroundStyle(style == .ghost ? Color.secondary : Color.primary)
                .opacity(faded ? fade : 1)
                .accessibilityHidden(true)
        }
        .frame(width: size, height: size)
        .overlay(rim)
        .overlay {
            if spotlit {
                Circle().strokeBorder(Color.spotlight, lineWidth: 4)
            }
        }
        .overlay(alignment: wordsBeside ? .leading : .top) {
            Group {
                if compact {
                    words.frame(width: Spot.otherWordsWidth)
                } else {
                    words.fixedSize()
                }
            }
            .offset(x: wordsBeside ? size + 8 : 0, y: wordsBeside ? 0 : size + 4)
        }
        .modifier(SpotlightPulse(isOn: spotlit))
        .contentShape(Circle())
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: wordsBeside ? .leading : .center, spacing: 1) {
            HStack(spacing: 5) {
                Text(title)
                    .font((compact ? Font.caption : .subheadline).weight(outlined ? .semibold : .medium))
            }
            if let subtitle {
                // A long name, such as "DualSense Edge Wireless Controller", wraps
                // onto a second line rather than running off the picture's edge.
                Text(subtitle)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(subtitleColor)
                    .lineLimit(compact ? 1 : 2)
                    .frame(maxWidth: compact ? nil : Spot.subtitleWidth)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(wordsBeside ? .leading : .center)
        .lineLimit(1)
        .foregroundStyle(style == .ghost ? Color.secondary : Color.primary)
        .opacity(faded ? fade : 1)
        .modifier(Halo())
    }

    private var subtitleColor: Color {
        switch style {
        case .ghost: .accentColor
        case .waiting: .orange
        case .normal, .pending: .secondary
        }
    }

    @ViewBuilder
    private var rim: some View {
        if outlined {
            Circle().strokeBorder(Color.accentColor.opacity(faded ? fade : 1), lineWidth: 2.5)
        } else {
            switch style {
            case .normal: Circle().strokeBorder(Color.hairline.opacity(faded ? 0.5 : 1), lineWidth: 1)
            case .ghost: Circle().strokeBorder(Color.secondary.opacity(faded ? 0.3 : 0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            case .waiting: Circle().strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            case .pending: Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
    }
}

/// Holds one edge or corner of a piece at its place rather than its middle,
/// so words beside a badge grow away from it.
struct Anchored: ViewModifier {
    let edge: Alignment

    func body(content: Content) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .overlay(alignment: edge) { content.fixedSize() }
    }
}

/// The picture's own colour close behind some words, so a line passing under
/// them stops short of them.
struct Halo: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.panelFill))
    }
}

/// Two quick pulses when a part is lit, so the eye finds it. None with Reduce Motion.
struct SpotlightPulse: ViewModifier {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulses = 0

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: pulses) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1.07, duration: 0.16)
                    CubicKeyframe(1.0, duration: 0.18)
                    CubicKeyframe(1.07, duration: 0.16)
                    CubicKeyframe(1.0, duration: 0.18)
                }
            }
            .onChange(of: isOn, initial: true) { _, on in
                if on, !reduceMotion { pulses += 1 }
            }
    }
}

/// The app a way uses on a device, such as Portal on the Vision Pro.
struct AppTag: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "app")
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            // Solid behind, so no line shows through; a light blue wash and a thin blue edge.
            .background(Capsule().fill(Color.nodeFill))
            .background(Capsule().fill(Color.accentColor.opacity(0.22)).compositingGroup())
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("App: \(name)")
    }
}
