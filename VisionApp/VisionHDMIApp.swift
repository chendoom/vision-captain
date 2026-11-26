// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

enum SceneID {
    static let main = "main"
    static let sharpness = "sharpness"
    static let captureViewer = "capture-viewer"
    static let soundAndPicture = "sound-and-picture"
    static let viewerMenu = "viewer-menu"
}

@main
struct VisionHDMIApp: App {
    /// The capture viewer's picture when it first opens. Smaller for a
    /// `--sample-playing` screenshot, so the menu beside it is in the shot.
    private static var viewerWidth: CGFloat {
        #if DEBUG
        if DebugLaunch.current.samplePlaying { return 1_150 }
        #endif
        return 1_600
    }

    @State private var model: AppModel
    @State private var screen: PlatformScreen
    @State private var sharpnessImmersion: any ImmersionStyle = .mixed

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        #if DEBUG
        _screen = State(initialValue: PlatformScreen(source: model, opensPlay: DebugLaunch.current.letsPlay))
        #else
        _screen = State(initialValue: PlatformScreen(source: model))
        #endif
    }

    var body: some Scene {
        Window("Vision Captain", id: SceneID.main) {
            RootView()
                .environment(model)
                .environment(screen)
                .task { await model.start() }
        }
        .defaultSize(width: 1380, height: 980)

        Window(model.store.catalogue.text(.captureViewerTitle), id: SceneID.captureViewer) {
            CaptureViewerView()
                .environment(model)
                .environment(screen)
        }
        // The window keeps to the picture and its frame, so the black border
        // stays the same width all round as it's resized.
        .defaultSize(width: Self.viewerWidth + 2 * CaptureViewerView.frame, height: Self.viewerWidth * 9 / 16 + 2 * CaptureViewerView.frame)
        .windowResizability(.contentSize)
        // No glass of its own: the view draws the black frame, and leaves it
        // out behind a curved screen, which sits back from the window.
        .windowStyle(.plain)
        // Never opened by visionOS itself, at launch or put back from last time:
        // the app opens on its main window, where the picture says what to
        // sort out first, such as closing Mac Virtual Display, and the viewer
        // opens from Let's play (decided 20 Nov 2026).
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        Window(model.store.catalogue.text(.soundPictureTitle), id: SceneID.soundAndPicture) {
            SoundAndPictureView()
                .environment(model)
        }
        .defaultSize(width: 1040, height: 1000)
        // Opened only from the viewer's menu, never by visionOS itself.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        // The viewer's controls, in a window of their own that stays until
        // it's closed: the menu on the picture vanished whenever it wasn't
        // looked at (found in play, 26 Nov 2026).
        Window(model.store.catalogue.text(.captureViewerMenu), id: SceneID.viewerMenu) {
            ViewerMenuView()
                .environment(model)
        }
        .defaultSize(width: 620, height: 640)
        .windowResizability(.contentSize)
        // Opened only from the mark on the viewer's picture, never by visionOS itself.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        ImmersiveSpace(id: SceneID.sharpness) {
            SharpnessSpaceView()
                .environment(model)
        }
        .immersionStyle(selection: $sharpnessImmersion, in: .mixed)
    }
}
