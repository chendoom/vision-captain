// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// Which side of its part a card opens on.
enum CalloutSide { case left, right, aboveOrBelow }

/// A part's card on the picture: its name, grade and details, with a blue line
/// from its place on the picture, so it's always clear which part it's about,
/// wherever it's dragged. Drag it by its heading to move it; × or Escape closes
/// it, as does choosing the part again.
struct PartCallout: View {
    @Environment(PlatformScreen.self) private var screen
    let part: FocusPart
    /// Where the part is, in the picture as shown.
    let anchor: CGPoint
    let side: CalloutSide
    /// How far from the part the card opens: clear of a tile or a badge.
    let reach: CGFloat
    /// How far below a flat line its card opens: clear of the line's words.
    let reachBelow: CGFloat
    /// The picture's space, which the card stays inside.
    let area: CGSize
    @Binding var moved: CGSize
    @State private var drag: CGSize = .zero
    @State private var cardHeight: CGFloat = 240
    @State private var detailsHeight: CGFloat = 200

    static let width: CGFloat = 340

    var body: some View {
        let origin = place()
        let card = CGRect(origin: origin, size: CGSize(width: Self.width, height: cardHeight))
        ZStack(alignment: .topLeading) {
            if !card.insetBy(dx: -4, dy: -4).contains(anchor) {
                Connector(from: anchor, to: card.closestPoint(to: anchor))
            }
            content
                .frame(width: Self.width)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                .offset(x: origin.x, y: origin.y)
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    private var content: some View {
        let catalogue = screen.catalogue
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                PartBadge(badge: part.badge)
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.title)
                        .font(.headline)
                        .lineLimit(2)
                    if let note = part.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                GradeIcon(grade: part.grade)
                    .font(.title3)
                Button {
                    screen.choosePart(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(catalogue.text(.onePartCardClose))
                .accessibilityLabel(catalogue.text(.onePartCardClose))
            }
            .contentShape(.rect)
            // The heading drags the card.
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { drag = $0.translation }
                    .onEnded { value in
                        moved.width += value.translation.width
                        moved.height += value.translation.height
                        drag = .zero
                    }
            )
            .help(catalogue.text(.onePartCardMove))
            Divider()
            ScrollView {
                PartDetails(part: part)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailsHeight = $0 }
            }
            .frame(height: min(detailsHeight, max(area.height - 110, 120)))
        }
        .padding(14)
        #if os(visionOS)
        .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        #else
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.nodeFill))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        #endif
    }

    /// Where the card's top left goes: on its side of the part, moved by however
    /// far it was dragged, and kept inside the picture.
    private func place() -> CGPoint {
        let width = Self.width, height = cardHeight
        var x: CGFloat, y: CGFloat
        switch side {
        case .left: (x, y) = (anchor.x - reach - width, anchor.y - 60)
        case .right: (x, y) = (anchor.x + reach, anchor.y - 60)
        case .aboveOrBelow:
            let above = anchor.y - reach - height
            (x, y) = (anchor.x - width / 2, above >= 8 ? above : anchor.y + reachBelow)
        }
        x += moved.width + drag.width
        y += moved.height + drag.height
        return CGPoint(x: min(max(x, 8), max(area.width - width - 8, 8)), y: min(max(y, 8), max(area.height - height - 8, 8)))
    }
}

/// The blue line from a part to its card, with a dot on the part.
private struct Connector: View {
    let from: CGPoint
    let to: CGPoint

    var body: some View {
        ZStack {
            Path { path in
                path.move(to: from)
                path.addLine(to: to)
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            Circle()
                .fill(Color.accentColor)
                .frame(width: 9, height: 9)
                .position(from)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension CGRect {
    /// The point of the rectangle nearest to a point outside it.
    func closestPoint(to point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
    }
}
