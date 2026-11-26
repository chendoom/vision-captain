// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// A PS5 controller seen from above, drawn here rather than photographed, with
/// what the first pairing step names marked in blue: the Create button just
/// left of the touch pad, the PS button between the sticks, and the light bar
/// down both sides of the touch pad, flashing as it does when ready to pair.
/// With Reduce Motion the light bar stays lit.
struct ControllerPicture: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The drawing's own size; it scales to fit.
    private static let size = CGSize(width: 320, height: 210)

    var body: some View {
        let catalogue = screen.catalogue
        // The light bar fades slowly, so thirty redraws a second look the same
        // as one for every frame of the display.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let flash = reduceMotion ? 1 : 0.35 + 0.65 * abs(sin(timeline.date.timeIntervalSinceReferenceDate * 5))
            Canvas { context, size in
                let scale = min(size.width / Self.size.width, size.height / Self.size.height)
                context.translateBy(x: (size.width - Self.size.width * scale) / 2, y: (size.height - Self.size.height * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                Self.draw(in: &context, flash: flash, words: (
                    create: catalogue.text(.controllerPartCreate),
                    ps: catalogue.text(.controllerPartPS),
                    lightBar: catalogue.text(.controllerPartLightBar)
                ))
            }
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .frame(maxWidth: 300)
        .accessibilityElement()
        .accessibilityLabel(catalogue.text(.controllerPictureLabel))
    }

    private static func draw(in context: inout GraphicsContext, flash: Double, words: (create: String, ps: String, lightBar: String)) {
        let accent = Color.accentColor
        let edge = Color(white: 0.5)

        // The body: a wide middle and two grips.
        var body = Path()
        body.move(to: CGPoint(x: 95, y: 52))
        body.addLine(to: CGPoint(x: 225, y: 52))
        body.addCurve(to: CGPoint(x: 300, y: 132), control1: CGPoint(x: 265, y: 52), control2: CGPoint(x: 292, y: 82))
        body.addCurve(to: CGPoint(x: 265, y: 200), control1: CGPoint(x: 308, y: 182), control2: CGPoint(x: 290, y: 207))
        body.addCurve(to: CGPoint(x: 215, y: 157), control1: CGPoint(x: 245, y: 194), control2: CGPoint(x: 232, y: 172))
        body.addLine(to: CGPoint(x: 105, y: 157))
        body.addCurve(to: CGPoint(x: 55, y: 200), control1: CGPoint(x: 88, y: 172), control2: CGPoint(x: 75, y: 194))
        body.addCurve(to: CGPoint(x: 20, y: 132), control1: CGPoint(x: 30, y: 207), control2: CGPoint(x: 12, y: 182))
        body.addCurve(to: CGPoint(x: 95, y: 52), control1: CGPoint(x: 28, y: 82), control2: CGPoint(x: 55, y: 52))
        body.closeSubpath()
        context.fill(body, with: .color(Color(white: 0.93)))
        context.stroke(body, with: .color(edge), lineWidth: 1.2)

        // The touch pad, with the light bar down each side.
        let pad = Path(roundedRect: CGRect(x: 114, y: 56, width: 92, height: 50), cornerRadius: 8)
        context.fill(pad, with: .color(Color(white: 0.98)))
        context.stroke(pad, with: .color(edge), lineWidth: 1)
        for x in [109.0, 207.0] {
            let bar = Path(roundedRect: CGRect(x: x, y: 60, width: 4, height: 42), cornerRadius: 2)
            context.fill(bar, with: .color(accent.opacity(flash)))
        }

        // The D-pad on the left, four buttons on the right, two sticks.
        let dark = Color(white: 0.22)
        for (dx, dy) in [(0.0, -11.0), (0.0, 11.0), (-11.0, 0.0), (11.0, 0.0)] {
            context.fill(Path(roundedRect: CGRect(x: 62 + dx - 5, y: 96 + dy - 5, width: 10, height: 10), cornerRadius: 2), with: .color(dark))
        }
        for (dx, dy) in [(0.0, -12.0), (0.0, 12.0), (-12.0, 0.0), (12.0, 0.0)] {
            context.fill(Path(ellipseIn: CGRect(x: 258 + dx - 5, y: 96 + dy - 5, width: 10, height: 10)), with: .color(dark))
        }
        for x in [122.0, 198.0] {
            context.fill(Path(ellipseIn: CGRect(x: x - 15, y: 117, width: 30, height: 30)), with: .color(Color(white: 0.15)))
            context.fill(Path(ellipseIn: CGRect(x: x - 9, y: 123, width: 18, height: 18)), with: .color(Color(white: 0.3)))
        }
        // Options, on the right of the touch pad.
        context.fill(Path(roundedRect: CGRect(x: 219, y: 58, width: 6, height: 15), cornerRadius: 3), with: .color(dark))

        // Create, just left of the touch pad, marked.
        let create = CGPoint(x: 98, y: 65)
        context.fill(Path(roundedRect: CGRect(x: create.x - 3, y: create.y - 7.5, width: 6, height: 15), cornerRadius: 3), with: .color(dark))
        mark(&context, at: create, label: words.create, labelAt: CGPoint(x: 42, y: 22), accent: accent)

        // The PS button, between the sticks, marked.
        let ps = CGPoint(x: 160, y: 136)
        context.fill(Path(ellipseIn: CGRect(x: ps.x - 7, y: ps.y - 7, width: 14, height: 14)), with: .color(dark))
        mark(&context, at: ps, label: words.ps, labelAt: CGPoint(x: 160, y: 186), accent: accent)

        // The light bar, named from above.
        var leader = Path()
        leader.move(to: CGPoint(x: 211, y: 64))
        leader.addLine(to: CGPoint(x: 262, y: 26))
        context.stroke(leader, with: .color(accent), lineWidth: 1.5)
        context.draw(Text(words.lightBar).font(.subheadline.weight(.semibold)).foregroundStyle(accent), at: CGPoint(x: 272, y: 16))
    }

    /// A blue ring round a button, a line to its name, and the name.
    private static func mark(_ context: inout GraphicsContext, at point: CGPoint, label: String, labelAt: CGPoint, accent: Color) {
        context.stroke(Path(ellipseIn: CGRect(x: point.x - 13, y: point.y - 13, width: 26, height: 26)), with: .color(accent), lineWidth: 2.5)
        let dx = labelAt.x - point.x, dy = labelAt.y - point.y
        let length = max(hypot(dx, dy), 1)
        var leader = Path()
        leader.move(to: CGPoint(x: point.x + dx / length * 13, y: point.y + dy / length * 13))
        leader.addLine(to: CGPoint(x: labelAt.x - dx / length * 10, y: labelAt.y - dy / length * 10))
        context.stroke(leader, with: .color(accent), lineWidth: 1.5)
        context.draw(Text(label).font(.subheadline.weight(.bold)).foregroundStyle(accent), at: labelAt)
    }
}
