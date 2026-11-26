// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// The Vision Pro app shows the same platform screen as the Mac: a tab for each
/// platform you play, the picture of the home and the open platform's panel,
/// saying whether you can play it now. While the Mac app isn't connected, a bar
/// across the top finds it and takes its code, and what needs the Mac waits for
/// it. A test, started here or asked for by the Mac, takes over the window.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            Group {
                switch screen {
                case .platforms: PlatformsView()
                case .sharpness: SharpnessTestPrompt()
                case .smoothness: SmoothnessTestView()
                #if DEBUG
                case .remotePlay: RemotePlayTrialView()
                #endif
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The Mac's PlayStation sign-in is only used here on a yes.
            .alert(model.catalogue.text(.handoverAskTitle), isPresented: Binding(get: { model.asksAboutHandover }, set: { _ in })) {
                Button(model.catalogue.text(.handoverUse)) { model.answerHandover(use: true) }
                Button(model.catalogue.text(.handoverNotNow), role: .cancel) { model.answerHandover(use: false) }
            } message: {
                Text(model.catalogue.text(.handoverAskText))
            }
            #if DEBUG
            .task {
                if Self.keepsCaptureViewerOpen { openWindow(id: SceneID.captureViewer) }
                // `--viewer-alone`: only the viewer, so a screenshot isn't of this window in front of it.
                if DebugLaunch.current.viewerAlone {
                    try? await Task.sleep(for: .seconds(2))
                    dismissWindow(id: SceneID.main)
                }
            }
            #endif
            // The capture viewer never opens by itself: Let's play is its one way
            // in, so the picture can be looked at first, such as to close Mac
            // Virtual Display (decided 20 Nov 2026; before that, plugging a card
            // in opened it). Taking the card out still closes it.
            .onChange(of: model.hasCaptureCard) { _, plugged in
                // Not while the viewer is playing the PS5 over Remote Play, which needs no card.
                if !plugged, !Self.keepsCaptureViewerOpen, RemotePlayCenter.shared.playingConsole == nil {
                    dismissWindow(id: SceneID.captureViewer)
                }
            }
            .toolbar {
                if model.localTest != nil, screen != .platforms {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            model.stopHeadsetTest()
                        } label: {
                            Label(model.catalogue.text(.headsetBackToPlatforms), systemImage: "chevron.backward")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                HeadsetSettingsView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.reconnectIfNeeded() }
        }
        .onChange(of: screen) { old, _ in
            // The test is over, or the Mac went away, so the sharpness chart has no reason to stay.
            if old == .sharpness {
                Task { await dismissImmersiveSpace() }
            }
        }
    }

    /// `--screen capture-viewer` keeps the viewer open with no card. Never in a Release build.
    private static var keepsCaptureViewerOpen: Bool {
        #if DEBUG
        DebugLaunch.current.screen == "capture-viewer"
        #else
        false
        #endif
    }

    private var screen: HeadsetScreen {
        #if DEBUG
        if let forced = HeadsetScreen(debugName: DebugLaunch.current.screen) { return forced }
        #endif
        // The Mac asks only while connected; a test started here needs no Mac.
        switch model.isConnected ? model.headsetRequest : .none {
        case .sharpnessTest: return .sharpness
        case .smoothnessTest: return .smoothness
        case .internetTest, .none: break
        }
        switch model.localTest {
        case .sharpness: return .sharpness
        case .smoothness: return .smoothness
        case .network, .encode, .internet, .headsetInternet, nil: return .platforms
        }
    }
}

enum HeadsetScreen: Hashable {
    case platforms, sharpness, smoothness
    #if DEBUG
    /// The trial of Remote Play, until it has its place in the app.
    case remotePlay
    #endif

    #if DEBUG
    /// `--screen`, for screenshots and test runs.
    init?(debugName: String?) {
        switch debugName {
        case "remote-play": self = .remotePlay
        case "sharpness", "sharpness-run": self = .sharpness
        case "smoothness", "smoothness-run": self = .smoothness
        default: return nil
        }
    }
    #endif
}

/// The platform screen, under the bar that connects to the Mac while it isn't.
private struct PlatformsView: View {
    @Environment(AppModel.self) private var model
    @Environment(PlatformScreen.self) private var screen
    /// Connect was tapped on the line that says the Mac isn't needed.
    @State private var wantsMac = false

    var body: some View {
        VStack(spacing: 0) {
            // A band of its own only when there's something to do for the Mac
            // (decided 19 Nov 2026).
            if !model.isConnected, macNeedsAction, wantsMac || usesMac {
                PairingFlowView(compact: true, managesSearch: false)
                    .frame(maxWidth: .infinity)
                    .background(.thinMaterial)
                Divider()
            }
            PlatformTabs()
            Divider()
            HStack(alignment: .top, spacing: 0) {
                FocusPanel()
                    .frame(width: 420)
                Divider()
                HomeScene()
                    .padding(20)
            }
        }
        // Otherwise one line in the window's top bar, beside Settings, so it
        // takes no room of its own.
        .toolbar {
            if !model.isConnected, !(macNeedsAction && (wantsMac || usesMac)) {
                ToolbarItem(placement: .principal) {
                    MacLine(needed: wantsMac || usesMac) { wantsMac = true }
                }
            }
        }
        // The search for the Mac runs while it isn't connected, whatever shows,
        // so it still connects by itself.
        .background {
            if !model.isConnected {
                Color.clear
                    .task { await model.beginPairing() }
                    .onDisappear { Task { await model.endPairing() } }
            }
        }
        .onChange(of: model.isConnected) { _, connected in
            if connected { wantsMac = false }
        }
    }

    /// False for a way played with the Vision Pro alone, such as a card on the
    /// strap. True for such a way too when its sound comes from the Mac and
    /// the Mac's app isn't open: the bar said "not needed" while there was no
    /// sound (found in play, 21 Nov 2026).
    private var usesMac: Bool {
        screen.focus.usesMac(model.catalogue) || screen.focus.parts.contains { $0.rows.contains { $0.id == "sound.macAway" } }
    }

    /// The person has something to do: pair with the code, choose between Macs
    /// offering it, or allow the local network.
    private var macNeedsAction: Bool {
        if case .failed(let failure) = model.linkState, [.keyRejected, .localNetworkDenied].contains(failure) { return true }
        return !model.hasPairing || !model.foundMacs.isEmpty
    }
}

/// The Mac's line in the window's top bar while it isn't connected: connecting
/// by itself for a way that needs the Mac, or not needed, with Connect.
private struct MacLine: View {
    @Environment(AppModel.self) private var model
    let needed: Bool
    let connect: () -> Void

    var body: some View {
        let catalogue = model.catalogue
        HStack(spacing: 10) {
            Image(systemName: "laptopcomputer")
                .accessibilityHidden(true)
            if needed {
                Text(catalogue.text(.headsetReconnecting))
                ProgressView()
                    .controlSize(.small)
                Text(catalogue.text(.headsetOpenMacThere))
                    .foregroundStyle(.secondary)
            } else {
                Text(catalogue.text(.headsetMacNotNeeded))
                    .foregroundStyle(.secondary)
                Button(catalogue.text(.headsetConnectMac), action: connect)
                    .controlSize(.small)
            }
        }
        .font(.callout)
        .lineLimit(1)
    }
}

/// The words at the top of the connect bar: the Mac is where to look.
struct FollowMacHeader: View {
    let symbol: String
    let title: String
    var tint: Color = .secondary
    /// In the bar above the platforms: one line, smaller.
    var compact = false

    var body: some View {
        if compact {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.weight(.semibold))
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 56))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.largeTitle.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
        }
    }
}
