// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import GameController
import RemotePlayKit
import AVFoundation
import os
import RealityKit
import Spatial
import SwiftUI
import UIKit
import VisionHDMICore

/// The capture viewer's window.
struct CaptureViewerView: View {
    /// The black frame around the picture. 28 was too thick.
    static let frame: CGFloat = 14
    /// The black frame's rounded corners, flat or curved. Smaller than a
    /// window's own, so the rounding leaves black between it and the picture's
    /// corners: at a window's 46 it came within half a point of them (found in
    /// play, 26 Nov 2026). 24 leaves about 7 points, half the frame.
    static let corner: CGFloat = 24

    @Environment(AppModel.self) private var app
    @Environment(PlatformScreen.self) private var screen
    @State private var model = CaptureViewerModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase
    /// Waits to see why the window went out of sight: see `wentOutOfSight`.
    @State private var outOfSight: Task<Void, Never>?
    /// The picture's width on screen, for how far a curved screen's edges come forward.
    @State private var pictureWidth: CGFloat = 1_600

    var body: some View {
        let catalogue = app.store.catalogue
        ZStack {
            // Nothing black behind a curved screen: it's drawn smaller than
            // the window, and the black would show round it.
            Color.black.opacity(model.curved ? 0 : 1)
            if model.drawsOwnScreen, let screen = model.screen {
                PictureScreenView(screen: screen, frame: Self.frame, corner: Self.corner)
            } else {
                // Its window scene stays known for the sound when Curved or
                // 3D draws the picture instead.
                CaptureLayerView(layer: model.layer) { model.windowScene($0) }
            }
            // Silent sources until the sound is set to come from the picture's edges.
            PictureSpeakers(model: model)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        // Words over the picture float in front of the window, as the mark
        // at its side does. Drawn inside the window they were not seen: a PS5
        // that refused to play showed only a black picture (found in play, 26 Nov
        // 2026, and the same in the simulator).
        // There only while it has something to say, so at other times nothing
        // lies between the person's eyes and the picture.
        .ornament(
            visibility: message(catalogue) != nil || model.remotePlay.map(RemotePlayOverlay.hasWords) == true ? .visible : .hidden,
            attachmentAnchor: .scene(.center), contentAlignment: .center
        ) {
            VStack(spacing: 16) {
                if let message = message(catalogue) {
                    Text(message)
                        .font(.title2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(40)
                        .frame(maxWidth: 700)
                }
                if let center = model.remotePlay {
                    RemotePlayOverlay(center: center) { model.playRemote() }
                }
            }
        }
        // The whole of the picture's place counts as looked at, even where a
        // curved screen leaves it clear: the controller goes to the window
        // the person looks at.
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pictureWidth = $0 }
        // An even black frame all round, so the window's rounded corners only
        // ever cut black, never the picture (decided 18 Nov 2026).
        .padding(Self.frame)
        .background(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).fill(Color.black).opacity(model.curved ? 0 : 1))
        // Beside the window's right edge, clear of the picture: a mark that
        // opens the viewer's menu in a window of its own, which stays until
        // it's closed. The menu used to come up here while it was looked at
        // and vanish when it wasn't (until 26 Nov 2026). The mark stays in
        // this one place, and names what is going wrong now, if anything is.
        .ornament(attachmentAnchor: .scene(menuAnchor), contentAlignment: .leading) {
            Button { openWindow(id: SceneID.viewerMenu) } label: { menuMark(catalogue) }
                .buttonStyle(MarkButtonStyle())
                .padding(.leading, 16)
                // Beside a curved screen the mark sits at the screen's own
                // edge, turned as it is (decided 21 Nov 2026).
                .modifier(BesideCurve(place: Self.menuPlace(curved: model.curved, curve: model.curve, pictureWidth: pictureWidth)))
                .animation(.default, value: model.curved)
                .animation(.default, value: model.curve)
        }
        #if DEBUG
        .task {
            guard DebugLaunch.current.syncSample else { return }
            // Made-up beats, to see the graph in the simulator. With
            // `--sample-playing` they are as a clean run measured on 22 Nov
            // 2026: the sound arriving about 12 ms before the picture and
            // played about 20 ms after it, and four rounds with no breaks.
            let clean = DebugLaunch.current.samplePlaying
            for beat in 0..<60 {
                let at = Double(beat)
                let late = clean ? -0.012 + 0.002 * sin(at / 3) : 0.05 + 0.01 * sin(at / 4) + (beat == 30 ? 0.06 : 0)
                let wait = clean ? 0.032 + 0.003 * sin(at / 5) : 0.09
                app.syncBench.saw(SyncPanel.sampleFrame(bright: false), at: at - 0.5)
                app.syncBench.saw(SyncPanel.sampleFrame(bright: true), at: at)
                app.syncBench.heardSample(arrivedAt: at + late, playsAt: at + late + wait)
            }
            if clean {
                for (index, middle) in [20, 18, 21, 19].enumerated() {
                    app.syncRounds.append(SyncRound(id: index + 1, played: SyncReading(middle: middle, low: middle - 9, high: middle + 14, beats: 30), tone: ToneReport(seconds: 30, breaks: 0, breakMilliseconds: 0, longestBreakMilliseconds: 0, jumps: 0), inDatagrams: true))
                }
            }
            app.measuringSync = true
            openWindow(id: SceneID.soundAndPicture)
        }
        #endif
        // The whole controller goes to the game while this window is looked
        // at; without this visionOS keeps part of it for moving round its own
        // interface.
        .handlesGameControllerEvents(matching: .gamepad)
        .task {
            #if DEBUG
            // For screenshots in the simulator, where nothing taps the mark.
            if DebugLaunch.current.barShown { openWindow(id: SceneID.viewerMenu) }
            #endif
            await open()
        }
        .onDisappear { close() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                wentOutOfSight()
            } else if phase == .active {
                outOfSight?.cancel()
                outOfSight = nil
                // Opened again after its window was closed: start afresh, with
                // whatever Let's play asked for this time.
                if !model.isRunning { Task { await open() } }
            }
        }
        .onChange(of: app.soundLab) { model.applySoundLab(app.soundLab, note: true) }
        .onChange(of: app.softGaps) { model.setSoftGaps(app.softGaps) }
        .onChange(of: app.gentleCatchUp) { model.setGentleCatchUp(app.gentleCatchUp) }
        .onChange(of: app.keepLinkAwake) { model.setKeepLinkAwake(app.keepLinkAwake) }
        .onChange(of: app.soundWithoutResends) { model.soundWayChanged() }
        .onChange(of: app.soundStartsAgain) {
            model.startsSoundAgain = app.soundStartsAgain
            app.diary.note("Sound test: starting again when it comes in gulps \(app.soundStartsAgain ? "on" : "off")")
        }
        .onChange(of: app.smallMacPieces) { model.noteSmallMacPieces(app.smallMacPieces) }
        .onChange(of: app.measuringSync) { model.setMeasuringSync(app.measuringSync, bench: app.syncBench) }
        .onChange(of: app.steadyDepth) { model.setSteadyDepth(app.steadyDepth) }
    }

    private func open() async {
        app.viewer = model
        await model.start(app: app)
    }

    /// Stops everything the viewer runs: the game, if it plays a PS5 itself,
    /// and the card's picture and sound.
    private func close() {
        outOfSight?.cancel()
        outOfSight = nil
        guard model.isRunning else { return }
        model.stop()
        if app.viewer === model { app.viewer = nil }
        dismissWindow(id: SceneID.viewerMenu)
    }

    /// Closing the viewer's window stops the game by itself (decided 26 Nov
    /// 2026): visionOS only puts a closed window out of sight, so nothing
    /// stopped and the PS5 stayed in use. Out of sight is also what happens
    /// when the Vision Pro is taken off, with the whole app; then nothing is
    /// stopped at first, and after two minutes only the PS5 is left, so the
    /// viewer is as it was when the person comes back.
    private func wentOutOfSight() {
        outOfSight?.cancel()
        outOfSight = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, scenePhase == .background else { return }
            if UIApplication.shared.applicationState == .active {
                close()
                return
            }
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, scenePhase == .background else { return }
            model.leaveRemotePlay()
        }
    }

    /// Where on the window the menu hangs: its right side, or beside a curved
    /// screen, in from there at the screen's own edge. Moving the menu itself
    /// inward cut off the part that left its own bounds.
    private var menuAnchor: UnitPoint {
        let place = Self.menuPlace(curved: model.curved, curve: model.curve, pictureWidth: pictureWidth)
        guard place.inward > 0, pictureWidth > 0 else { return .trailing }
        return UnitPoint(x: (Self.frame + pictureWidth - place.inward) / (pictureWidth + 2 * Self.frame), y: 0.5)
    }

    /// Where the menu sits beside a curved screen: how far in from the
    /// window's side, how far toward you, and how far turned, in radians,
    /// all as the screen's own edge is. Nothing for a flat screen. `curve` is
    /// how much of a circle the screen spans, in radians; `pictureWidth` is
    /// the picture's place in the window, which a curved screen is drawn
    /// smaller than.
    static func menuPlace(curved: Bool, curve: Double, pictureWidth: CGFloat) -> (inward: CGFloat, forward: CGFloat, turn: Double) {
        guard curved, curve > 0 else { return (0, 0, 0) }
        let radius = pictureWidth * CGFloat(PictureScreen.curvedSize(angle: Float(curve))) / curve
        return (pictureWidth / 2 - radius * sin(curve / 2), radius * (1 - cos(curve / 2)), curve / 2)
    }

    /// The mark that opens the menu: a circle, or with something going wrong
    /// now, an oval that names the first and counts the rest. Yellow or red
    /// as the app's other warnings are, with a mark and words, never the
    /// colour alone. The menu's window lists them all (decided 21 Nov 2026).
    private func menuMark(_ catalogue: Catalogue) -> some View {
        let warnings = model.warnings(catalogue)
        return Group {
            if let first = warnings.first {
                let more = warnings.count > 1 ? " " + catalogue.text(.captureViewerMoreWarnings, value: "\(warnings.count - 1)") : ""
                Label(first.title + more, systemImage: first.isRed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(first.isRed ? Color.white : Color.black)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(first.isRed ? Color.red : Color.yellow, in: Capsule())
                    // The look-at highlight in the mark's own shape. A plain
                    // button's own glow was a different size from the capsule
                    // and the circle (found in play, 26 Nov 2026), so the
                    // button has none, and this one is cut to the mark.
                    .contentShape(.hoverEffect, Capsule())
                    .contentShape(.interaction, Capsule())
                    .hoverEffect(.highlight)
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .glassBackgroundEffect(in: .circle)
                    .contentShape(.hoverEffect, Circle())
                    .contentShape(.interaction, Circle())
                    .hoverEffect(.highlight)
                    .accessibilityLabel(catalogue.text(.captureViewerMenu))
            }
        }
    }

    private func message(_ catalogue: Catalogue) -> String? {
        switch model.state {
        case .starting: catalogue.text(.captureViewerStarting)
        case .noAccess: catalogue.text(.captureViewerNoAccess)
        case .noCard: catalogue.text(.captureViewerNoCard)
        case .showing: nil
        }
    }
}

/// Two sound sources at the picture's left and right edges, kept there as the
/// window is resized, so the Mac's sound comes from the picture.
private struct PictureSpeakers: View {
    let model: CaptureViewerModel
    @Environment(AppModel.self) private var app

    var body: some View {
        GeometryReader3D { proxy in
            RealityView { content in
                let left = Entity()
                left.name = "speaker-left"
                let right = Entity()
                right.name = "speaker-right"
                for speaker in [left, right] {
                    // As loud wherever they are put: left to fall away with
                    // distance, as RealityKit has it, the sound was plainly
                    // quieter than from the window (by ear, 20 Nov 2026).
                    speaker.components.set(SpatialAudioComponent(distanceAttenuation: .rolloff(factor: 0)))
                    content.add(speaker)
                }
                Self.place(left, right, size: proxy.size, spread: app.soundSpread, in: content)
                model.speakersReady(left: left, right: right)
            } update: { content in
                guard let left = content.entities.first(where: { $0.name == "speaker-left" }),
                      let right = content.entities.first(where: { $0.name == "speaker-right" }) else { return }
                Self.place(left, right, size: proxy.size, spread: app.soundSpread, in: content)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Halfway down each side edge of the picture, on the window's surface,
    /// unless they've been moved by hand: see `SoundSpread`.
    private static func place(_ left: Entity, _ right: Entity, size: Size3D, spread: SoundSpread, in content: RealityViewContent) {
        let points = spread.points(pictureWidth: size.width, pictureHeight: size.height)
        // Towards the person is the window's own z, in metres once in the scene.
        let nearer = SIMD3<Float>(0, 0, Float(spread.depth))
        left.setPosition(content.convert(Point3D(x: points.left.x, y: points.left.y, z: 0), from: .local, to: .scene) + nearer, relativeTo: nil)
        right.setPosition(content.convert(Point3D(x: points.right.x, y: points.right.y, z: 0), from: .local, to: .scene) + nearer, relativeTo: nil)
    }
}

/// Hosts the display layer, sized to the view, and says which window scene
/// it's in, so the sound can come from that window.
private struct CaptureLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    let onScene: (String) -> Void

    func makeUIView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.layer.addSublayer(layer)
        view.backgroundColor = .black
        view.onScene = onScene
        return view
    }

    func updateUIView(_ view: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        var onScene: ((String) -> Void)?
        private var lastScene: String?

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.forEach { $0.frame = bounds }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene?.session.persistentIdentifier, scene != lastScene else { return }
            lastScene = scene
            onScene?(scene)
        }
    }
}

/// Places the menu beside a curved screen's edge: see `CaptureViewerView.menuPlace`.
private struct BesideCurve: ViewModifier {
    let place: (inward: CGFloat, forward: CGFloat, turn: Double)

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.radians(-place.turn), axis: (x: 0, y: 1, z: 0), anchor: .leading)
            .offset(z: place.forward)
    }
}

/// The viewer's side mark as a button with no look-at glow of its own: the
/// mark draws one in its own shape. Dims a little while pressed.
private struct MarkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
