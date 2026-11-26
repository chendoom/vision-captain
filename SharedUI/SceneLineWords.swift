// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// What joins two devices, in a few words beside its line's badge: its leg's
/// number, its name and one short value. Lit by a way to improve, a blue
/// border, the fix's reason in full, and a pulse.
struct LineWords: View {
    @Environment(\.pictureFade) private var fade
    let title: String
    let detail: String?
    /// Shown only while lit; otherwise the panel says it.
    let warning: String?
    var isChanged = false
    var changed: SetupChange?
    var isFaded = false
    var isSpotlit = false
    /// What the line carries, where sound and video take different ways: the
    /// title is then those words, each in its colour, and `detail` what carries it.
    var carries: Carries?

    enum Carries { case sound, video, both }

    @Environment(PlatformScreen.self) private var screen

    /// "Sound", "Video" or "Video & Sound", coloured.
    private var carriesTitle: Text? {
        guard let carries else { return nil }
        let catalogue = screen.catalogue
        let sound = Text(catalogue.text(.legSound)).foregroundStyle(Color.soundWord)
        let video = Text(catalogue.text(.legVideo)).foregroundStyle(Color.videoWord)
        switch carries {
        case .sound: return sound
        case .video: return video
        case .both: return Text("\(video) \(Text(catalogue.text(.legAnd)).foregroundStyle(.secondary)) \(sound)")
        }
    }

    var body: some View {
        content
            // Faded, the words dim but the box stays solid, so no line shows through it.
            .opacity(isFaded ? fade : 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.nodeFill))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSpotlit ? Color.spotlight : Color.hairline.opacity(isFaded ? fade : 1), lineWidth: isSpotlit ? 3 : 1)
            )
            .modifier(SpotlightPulse(isOn: isSpotlit))
            .overlay(alignment: .topTrailing) {
                if isChanged, let changed {
                    ChangeDot(change: changed).offset(x: 5, y: -5)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 7) {
            // A split way's two rows are centred on each other (decided 20 Nov 2026).
            VStack(alignment: carries == nil ? .leading : .center, spacing: 1) {
                (carriesTitle ?? Text(title))
                    .font(.callout.weight(carries == nil ? .semibold : .bold))
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if isSpotlit, let warning {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        MarkIcon(mark: .short)
                        Text(warning)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.top, 2)
                }
            }
        }
    }
}

/// A line's state as a shape on its middle: ✓, !, ✕ or ?, as the panel shows it.
struct LineBadge: View {
    let grade: ComponentGrade
    /// On a line carrying the sound: a speaker in its grade's colour, not a tick.
    var isSound = false

    var body: some View {
        if isSound {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(grade == .couldBeBetter ? Color.black : Color.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(grade == .unknown ? Color.orange : GradeIcon.color(grade)))
                .background(Circle().fill(Color.panelFill).padding(-1))
        } else {
            tick
        }
    }

    private var tick: some View {
        Image(systemName: GradeIcon.symbol(grade))
            .symbolRenderingMode(.palette)
            .foregroundStyle(grade == .couldBeBetter ? Color.black : Color.white, grade == .unknown ? Color.orange : GradeIcon.color(grade))
            .font(.system(size: 20, weight: .semibold))
            // The picture's colour behind, so the line stops at the badge.
            .background(Circle().fill(Color.panelFill).padding(1))
            .accessibilityLabel(GradeIcon.words(grade))
    }
}

/// A short label keeps its own width; a lit one wraps its reason at this width.
struct LabelWidth: ViewModifier {
    let width: CGFloat?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let width {
            content.frame(width: width)
        } else {
            content.fixedSize()
        }
    }
}
