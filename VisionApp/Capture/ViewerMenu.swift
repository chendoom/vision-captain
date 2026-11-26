// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// The viewer's menu, in a window of its own that stays until it's closed.
/// It opens from the mark on the picture's right side. Five tabs, with each
/// control in one of them only: what is playing now, the picture, the sound,
/// the controller, and the checks (the tabs were decided 26 Nov 2026).
///
/// It serves whatever the viewer is showing: a capture card, or a PS5 the
/// app plays itself, which is the only one with a Controller tab, since a
/// capture card's controller is the console's own.
struct ViewerMenuView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case nowPlaying, picture, sound, controller, checks
        var id: String { rawValue }

        var title: String {
            switch self {
            case .nowPlaying: "Now playing"
            case .picture: "Picture"
            case .sound: "Sound"
            case .controller: "Controller"
            case .checks: "Checks"
            }
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var tab = Tab.nowPlaying

    var body: some View {
        let catalogue = app.store.catalogue
        VStack(alignment: .leading, spacing: 20) {
            if let model = app.viewer {
                let tabs = Tab.allCases.filter { $0 != .controller || model.isRemotePlay }
                Picker("Menu", selection: $tab) {
                    ForEach(tabs) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch tab {
                        case .nowPlaying: nowPlaying(model, catalogue)
                        case .picture: picture(model, catalogue)
                        case .sound: sound(model, catalogue)
                        case .controller: controller(model)
                        case .checks: checks(model, catalogue)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            } else {
                // The viewer closed while this was open.
                Text("Nothing is playing.")
                    .font(.title3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { dismissWindow(id: SceneID.viewerMenu) }
            }
        }
        .padding(28)
        .frame(width: 620, height: 640, alignment: .top)
        // Looking at the menu must not take the controller away from the game.
        .handlesGameControllerEvents(matching: .gamepad)
        .onChange(of: app.viewer?.isRemotePlay) { if app.viewer?.isRemotePlay != true, tab == .controller { tab = .nowPlaying } }
        #if DEBUG
        .onAppear { if let name = DebugLaunch.current.menuTab, let wanted = Tab(rawValue: name) { tab = wanted } }
        #endif
    }

    // MARK: Now playing

    @ViewBuilder
    private func nowPlaying(_ model: CaptureViewerModel, _ catalogue: Catalogue) -> some View {
        let warnings = model.warnings(catalogue)
        if let center = model.remotePlay {
            RemotePlayNowPlaying(center: center) { model.playRemote() }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(cardName(model, catalogue))
                    .font(.title3.weight(.semibold))
                if let size = model.size {
                    Text(size.words)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // What is going wrong now, if anything: the first, and how many more are under Checks.
        if let first = warnings.first {
            Divider()
            WarningRow(warning: first)
            if warnings.count > 1 {
                Button(catalogue.text(.captureViewerMoreWarnings, value: "\(warnings.count - 1)")) { tab = .checks }
                    .font(.callout)
            }
        }
    }

    private func cardName(_ model: CaptureViewerModel, _ catalogue: Catalogue) -> String {
        switch model.state {
        case .showing(let card): card
        case .starting: catalogue.text(.captureViewerStarting)
        case .noAccess: catalogue.text(.captureViewerNoAccess)
        case .noCard: catalogue.text(.captureViewerNoCard)
        }
    }

    // MARK: Picture

    @ViewBuilder
    private func picture(_ model: CaptureViewerModel, _ catalogue: Catalogue) -> some View {
        if case .showing = model.state {
            if model.sizes.count > 1 {
                Picker(catalogue.text(.captureViewerPicture), selection: Binding(
                    get: { model.size?.id ?? "" },
                    set: { id in
                        guard let size = model.sizes.first(where: { $0.id == id }) else { return }
                        Task { await model.choose(size) }
                    }
                )) {
                    ForEach(model.sizes) { size in
                        Text(size.words).tag(size.id)
                            .selectionDisabled(model.smooth && size.height > CaptureViewerModel.smoothMostHeight)
                    }
                }
                .pickerStyle(.segmented)
            }
            // Off by default; its caption says what it costs (decided 19 Nov 2026).
            Toggle(isOn: Binding(get: { model.smooth }, set: { on in Task { await model.setSmooth(on) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(catalogue.text(.captureViewerSmooth))
                    Text(catalogue.text(.captureViewerSmoothNote))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if model.screen != nil {
                Divider()
                // Each slider is always there, greyed while its switch is off, so nothing moves (decided 19 Nov 2026).
                Toggle(catalogue.text(.captureViewerCurved), isOn: Binding(get: { model.curved }, set: { model.setCurved($0) }))
                MenuSlider(
                    value: Binding(get: { model.curve }, set: { model.curve = $0 }),
                    range: Double(PictureScreen.gentlestCurve)...Double(PictureScreen.mostCurve),
                    on: model.curved, name: catalogue.text(.captureViewerCurve), setting: "\(model.curveDegrees)°",
                    done: { model.noteCurve() })
                if model.canShow3D {
                    Toggle(catalogue.text(.captureViewer3D), isOn: Binding(get: { model.threeD }, set: { on in Task { await model.setThreeD(on) } }))
                    MenuSlider(
                        value: Binding(get: { model.strength }, set: { model.strength = $0 }),
                        range: 0.1...1,
                        on: model.threeD, name: catalogue.text(.captureViewer3DStrength), setting: "\(model.strengthPercent)%",
                        done: { model.noteStrength() })
                }
            }
            if let center = model.remotePlay {
                Divider()
                RemotePlayPictureRows(center: center)
            }
        } else {
            Text(cardName(model, catalogue))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Sound

    @ViewBuilder
    private func sound(_ model: CaptureViewerModel, _ catalogue: Catalogue) -> some View {
        if let center = model.remotePlay {
            RemotePlaySoundRows(center: center)
            Text("The game's volume is under Now playing.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if app.macHasCaptureSound {
            // Only while the Mac has a capture device's sound to send; it can
            // come before the card is on the strap (decided 19 Nov 2026).
            HStack(spacing: 10) {
                Image(systemName: soundSymbol(model))
                    .accessibilityHidden(true)
                Picker(catalogue.text(.captureViewerSound), selection: Binding(
                    get: { app.soundOutput },
                    set: { model.setSoundOutput($0, app: app) }
                )) {
                    Text(catalogue.text(.captureViewerSoundVisionPro)).tag(CaptureSoundOutput.visionPro)
                    Text(catalogue.text(.captureViewerSoundMac)).tag(CaptureSoundOutput.mac)
                    Text(catalogue.text(.captureViewerSoundOff)).tag(CaptureSoundOutput.off)
                }
                .pickerStyle(.segmented)
            }
        } else {
            Text("The sound comes from your console's own output: headphones in the controller, or your Mac with a capture device for sound.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Where the sound is going: playing here, on the Mac, or off.
    private func soundSymbol(_ model: CaptureViewerModel) -> String {
        switch app.soundOutput {
        case .visionPro: model.soundFromMac ? "speaker.wave.2.fill" : "speaker"
        case .mac: "laptopcomputer"
        case .off: "speaker.slash"
        }
    }

    // MARK: Controller

    @ViewBuilder
    private func controller(_ model: CaptureViewerModel) -> some View {
        if let center = model.remotePlay {
            RemotePlayControllerRows(center: center)
        }
    }

    // MARK: Checks

    @ViewBuilder
    private func checks(_ model: CaptureViewerModel, _ catalogue: Catalogue) -> some View {
        let warnings = model.warnings(catalogue)
        if warnings.isEmpty {
            Label("Nothing is going wrong right now", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        } else {
            ForEach(warnings) { WarningRow(warning: $0) }
        }
        Divider()
        // The sync test, where the sound sits and the logs: a window of its
        // own, to put anywhere (decided 20 Nov 2026).
        Button(catalogue.text(.soundPictureTitle), systemImage: "waveform.path.ecg") {
            openWindow(id: SceneID.soundAndPicture)
        }
    }
}

/// One warning: its mark, what it is, and what it means. Yellow or red with
/// a mark and words, never the colour alone.
private struct WarningRow: View {
    let warning: ViewerWarning

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: warning.isRed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(warning.isRed ? Color.red : Color.yellow)
                .accessibilityLabel(warning.isRed ? "Red" : "Yellow")
            VStack(alignment: .leading, spacing: 2) {
                Text(warning.title)
                    .font(.callout.weight(.semibold))
                if let detail = warning.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A slider for a picture control that has its own switch, with its setting
/// beside it. `done` is told when a drag ends, for the logs.
private struct MenuSlider: View {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let on: Bool
    let name: String
    /// The setting as shown beside the slider, such as 40° or 50%.
    let setting: String
    let done: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .foregroundStyle(.secondary)
            Slider(value: value, in: range, onEditingChanged: { editing in if !editing { done() } })
                .accessibilityLabel(name)
                .accessibilityValue(setting)
            Text(setting)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .disabled(!on)
    }
}
