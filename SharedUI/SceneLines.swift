// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// How a line shows: on the open path in its state's colour, lighter where it
/// matters only for some games, and otherwise a quiet hairline.
enum LineRole { case path, optional, off }

/// One line of the picture, its role and its state.
struct SceneLine: Identifiable {
    let id: String
    let from: CGPoint
    let to: CGPoint
    let role: LineRole
    let grade: ComponentGrade
    /// Its state as a badge at its middle, on the path and where it matters.
    var badge = true
    /// Faded behind a spotlight.
    var dimmed = false
    /// Carries the sound, not the picture: dashed, with a speaker at its middle.
    var sound = false
    /// What carries the sound on this leg, said beside its speaker.
    var soundWords: String?

    /// On the way, a link this app can't check is orange, for "say what you
    /// have", so it never looks like the grey of what isn't used (decided 18 Nov 2026).
    var color: Color {
        switch role {
        case .path: grade == .unknown ? .orange : GradeIcon.color(grade)
        case .optional: (grade == .unknown ? Color.orange : GradeIcon.color(grade)).opacity(0.55)
        case .off: .hairline.opacity(0.6)
        }
    }

    var width: CGFloat {
        switch role {
        case .path: 3.5
        case .optional: 2
        case .off: 1.5
        }
    }

    var middle: CGPoint { CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2) }
}

struct Line: View {
    let from: CGPoint
    let to: CGPoint
    let color: Color
    var width: CGFloat = 1.5
    var dotted = false
    /// Long dashes, for a line carrying the sound.
    var dashed = false

    var body: some View {
        Segment(from: from, to: to)
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [10, 8] : dotted ? [0.5, 6] : []))
            .accessibilityHidden(true)
    }
}

/// A straight line that follows its ends as they move, such as when "Only
/// what's used" lines the pieces up.
private struct Segment: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
    }
}

/// A lit line's blue glow, under its line.
struct Glow: View {
    let from: CGPoint
    let to: CGPoint
    var color: Color = .spotlight
    var width: CGFloat = 12

    var body: some View {
        Segment(from: from, to: to)
            .stroke(color.opacity(0.4), style: StrokeStyle(lineWidth: width, lineCap: .round))
            .accessibilityHidden(true)
    }
}
