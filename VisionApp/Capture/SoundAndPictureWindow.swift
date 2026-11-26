// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// The Sound & picture window, from the button in the viewer's menu: the sync
/// test, where the sound sits, and the logs. A window of its own, to put
/// beside the picture or anywhere else, with room for more about how the
/// sound and the picture come across (decided 20 Nov 2026). They were sheets
/// over the picture, which hid what they measured.
struct SoundAndPictureView: View {
    @Environment(AppModel.self) private var app
    @State private var tab = 0

    var body: some View {
        let catalogue = app.store.catalogue
        TabView(selection: $tab) {
            Tab(catalogue.text(.syncTitle), systemImage: "waveform.path.ecg", value: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        SyncTestControls()
                        #if DEBUG
                        // Beside the graph, where a change to the buffer shows.
                        SoundLabControls()
                        #endif
                    }
                    .padding(28)
                }
            }
            Tab(catalogue.text(.soundPlaceTitle), systemImage: "speaker.wave.2", value: 1) {
                ScrollView {
                    SoundPlaceControls()
                        .padding(28)
                }
            }
            Tab(catalogue.text(.diaryTitle), systemImage: "list.bullet.rectangle", value: 2) {
                DiaryView()
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        #if DEBUG
        .task {
            guard DebugLaunch.current.soundPlace else { return }
            app.soundLab.placement = .speakers
            tab = 1
        }
        #endif
    }
}

/// Where the Mac's sound seems to come from. Each choice keeps its place in
/// the list, with a line under it saying what it does.
struct SoundPlaceControls: View {
    @Environment(AppModel.self) private var app

    private static let places: [(SoundLab.Placement, ScreenText, ScreenText)] = [
        (.window, .soundPlaceWindow, .soundPlaceWindowNote),
        (.speakers, .soundPlaceEdges, .soundPlaceEdgesNote),
        (.front, .soundPlaceFront, .soundPlaceFrontNote),
    ]

    var body: some View {
        @Bindable var app = app
        let catalogue = app.store.catalogue
        VStack(alignment: .leading, spacing: 16) {
            Text(catalogue.text(.soundPlaceHelp))
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(Self.places, id: \.0) { place, name, note in
                Button {
                    app.soundLab.placement = place
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Image(systemName: app.soundLab.placement == place ? "largecircle.fill.circle" : "circle")
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(catalogue.text(name))
                                .font(.headline)
                            Text(catalogue.text(note))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .hoverEffect()
                .accessibilityAddTraits(app.soundLab.placement == place ? .isSelected : [])
            }
            // Only while the sound comes from the picture's edges: it has no
            // meaning for the other places (decided 20 Nov 2026).
            if app.soundLab.placement == .speakers {
                VStack(alignment: .leading, spacing: 14) {
                    Text(catalogue.text(.soundSpreadHelp))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(catalogue.text(.soundSpreadFront))
                                .font(.headline)
                            SoundFrontPad(spread: $app.soundSpread, screenWord: catalogue.text(.soundSpreadScreen), done: noteMove)
                            Text(catalogue.text(.soundSpreadFrontHint))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(catalogue.text(.soundSpreadAboveView))
                                .font(.headline)
                            SoundAbovePad(spread: $app.soundSpread, screenWord: catalogue.text(.soundSpreadScreen),
                                          behindWord: catalogue.text(.soundSpreadBehind), youWord: catalogue.text(.soundSpreadYou), done: noteMove)
                            Text(catalogue.text(.soundSpreadAboveHint))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 24) {
                        Text("\(catalogue.text(.soundSpreadWidth)) \(app.soundSpread.widthWords)")
                        Text("\(catalogue.text(.soundSpreadHeight)) \(app.soundSpread.heightWords ?? catalogue.text(.soundSpreadMiddle))")
                        Text("\(catalogue.text(.soundSpreadDepth)) \(app.soundSpread.depthWords)")
                        Spacer()
                        Button(catalogue.text(.soundSpreadReset)) {
                            app.soundSpread = SoundSpread()
                            app.diary.note("Sound's two points put back at the picture's edges")
                        }
                        .disabled(app.soundSpread == SoundSpread())
                    }
                    .font(.callout.monospacedDigit())
                }
                .padding(20)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func noteMove() {
        let spread = app.soundSpread
        app.diary.note("Sound's two points moved: width \(spread.widthWords), height \(spread.heightWords ?? "middle"), depth \(spread.depthWords)")
    }
}

/// A dot for one of the sound's two points on a drawing.
private struct SoundDot: View {
    var body: some View {
        Image(systemName: "speaker.wave.2.fill")
            .font(.caption)
            .foregroundStyle(.black)
            .frame(width: 34, height: 34)
            .background(Color.white, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The picture from the front, with the sound's two points on it. Dragging
/// anywhere moves them: how far from the middle sets how wide they are, for
/// both sides alike, and how far up sets their height.
private struct SoundFrontPad: View {
    @Binding var spread: SoundSpread
    let screenWord: String
    let done: () -> Void

    /// The drawing's picture: a quarter of the pad's width each side of it is
    /// room for the points to go wider, and half its height above and below.
    private static let picture = CGSize(width: 240, height: 135)
    private static let pad = CGSize(width: 2 * picture.width + 60, height: 2 * picture.height + 60)
    private static var origin: CGPoint { CGPoint(x: (pad.width - picture.width) / 2, y: (pad.height - picture.height) / 2) }

    var body: some View {
        let points = spread.points(pictureWidth: Self.picture.width, pictureHeight: Self.picture.height)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black)
                .overlay { Text(screenWord).font(.callout).foregroundStyle(.secondary) }
                .frame(width: Self.picture.width, height: Self.picture.height)
                .offset(x: Self.origin.x, y: Self.origin.y)
            SoundDot().position(x: Self.origin.x + points.left.x, y: Self.origin.y + points.left.y)
            SoundDot().position(x: Self.origin.x + points.right.x, y: Self.origin.y + points.right.y)
        }
        .frame(width: Self.pad.width, height: Self.pad.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .hoverEffect()
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                spread.moveFront(toX: drag.location.x - Self.origin.x, y: drag.location.y - Self.origin.y,
                                 pictureWidth: Self.picture.width, pictureHeight: Self.picture.height)
            }
            .onEnded { _ in done() })
        .accessibilityElement()
        .accessibilityLabel(screenWord)
        .accessibilityValue("\(spread.widthWords), \(spread.heightWords ?? "0%")")
    }
}

/// The picture from above, as a line, with the sound's two points in front of
/// it or behind. Dragging up or down moves them behind the picture or nearer
/// the person; side to side sets how wide they are.
private struct SoundAbovePad: View {
    @Binding var spread: SoundSpread
    let screenWord: String
    let behindWord: String
    let youWord: String
    let done: () -> Void

    private static let pictureWidth: CGFloat = 150
    private static let pad = CGSize(width: 2 * pictureWidth + 60, height: 330)
    /// Points on the drawing for a metre toward the person.
    private static let metre: CGFloat = 120
    private static var left: CGFloat { (pad.width - pictureWidth) / 2 }
    private static var line: CGFloat { pad.height / 2 }

    var body: some View {
        let half = spread.width * Self.pictureWidth / 2
        let y = Self.line + spread.depth * Self.metre
        ZStack(alignment: .topLeading) {
            Text(behindWord).font(.callout).foregroundStyle(.secondary)
                .position(x: Self.pad.width / 2, y: 22)
            Text(youWord).font(.callout).foregroundStyle(.secondary)
                .position(x: Self.pad.width / 2, y: Self.pad.height - 22)
            Capsule()
                .fill(Color.black)
                .frame(width: Self.pictureWidth, height: 8)
                .position(x: Self.pad.width / 2, y: Self.line)
            Text(screenWord).font(.caption).foregroundStyle(.secondary)
                .position(x: Self.pad.width / 2, y: Self.line - 16)
            SoundDot().position(x: Self.pad.width / 2 - half, y: y)
            SoundDot().position(x: Self.pad.width / 2 + half, y: y)
        }
        .frame(width: Self.pad.width, height: Self.pad.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .hoverEffect()
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                spread.moveFromAbove(toX: drag.location.x - Self.left, nearer: (drag.location.y - Self.line) / Self.metre, pictureWidth: Self.pictureWidth)
            }
            .onEnded { _ in done() })
        .accessibilityElement()
        .accessibilityLabel(screenWord)
        .accessibilityValue(spread.depthWords)
    }
}
