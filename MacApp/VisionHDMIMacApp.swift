// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI

@main
struct VisionHDMIMacApp: App {
    @State private var model: AppModel
    @State private var screen: PlatformScreen

    init() {
        #if DEBUG
        DebugLaunch.prepareOutput()
        DebugLaunch.current.runDumpsIfAsked()
        #endif
        let model = AppModel()
        _model = State(initialValue: model)
        #if DEBUG
        let debug = DebugLaunch.current
        // `--guide platform:<id>:<n>` keeps way n lit.
        let guideParts = debug.guide?.split(separator: ":") ?? []
        let keptIndex = guideParts.first == "platform" && guideParts.count > 2 ? Int(guideParts[2]) : nil
        let screen = PlatformScreen(source: model, opensAll: debug.openAll, keptIndex: keptIndex, scrollsToEnd: debug.scrollBottom, opensPlay: debug.letsPlay, opensTest: debug.letsTest)
        if debug.multiplayer { model.answers.playsMultiplayer = true }
        if let way = debug.soundWay { model.answers.soundWay = way }
        if debug.ownHardware { model.answers.judgesByOwnHardware = true }
        _screen = State(initialValue: screen)
        #else
        _screen = State(initialValue: PlatformScreen(source: model))
        #endif
    }

    var body: some Scene {
        Window("Vision Captain", id: "main") {
            #if DEBUG
            if DebugLaunch.current.remotePlay {
                // The trial of Remote Play, in place of the app's own screen.
                RemotePlayTrialView()
            } else if DebugLaunch.current.settings {
                SettingsView()
                    .environment(model)
                    .task { model.showSamplePairedHeadsets() }
            } else {
                RootView()
                    .environment(model)
                    .environment(screen)
                    .environment(\.remotePlayHandover) { [model] in await model.sendRemotePlayToHeadset() }
                    .task { await model.start() }
                    .task { await DebugLaunch.current.sizeWindowIfAsked() }
            }
            #else
            RootView()
                .environment(model)
                .environment(screen)
                .environment(\.remotePlayHandover) { [model] in await model.sendRemotePlayToHeadset() }
                .task { await model.start() }
            #endif
        }
        .defaultSize(width: 1380, height: 820)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
