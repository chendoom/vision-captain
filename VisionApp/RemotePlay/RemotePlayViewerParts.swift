// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import RemotePlayCenterKit
import RemotePlayKit
import SwiftUI
import VisionHDMICore

/// What the viewer shows over the picture while it plays a PS5: connecting,
/// the PS5 asking for its passcode or for typing, a withheld picture, a
/// stalled connection, and how a session ended.
struct RemotePlayOverlay: View {
    let center: RemotePlayCenter
    /// Connects again after the session ended.
    let playAgain: () -> Void
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var passcode = ""
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 16) {
            if center.playingConsole == nil {
                // Not playing: it ended, or couldn't start.
                Text(center.ending ?? center.catalogue.text(.rpStopped))
                    .font(.title2)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    // Not while one is starting, or about to by itself.
                    Button(center.catalogue.text(.rpPlayAgain), action: playAgain)
                        .buttonStyle(.borderedProminent)
                        .disabled(center.playIsOnItsWay)
                    Button(center.catalogue.text(.rpClose)) { dismissWindow(id: SceneID.captureViewer) }
                        .disabled(center.isBusy)
                }
            } else if center.state != .playing {
                ProgressView()
                Text(Self.words(for: center.step, console: center.playingConsole?.name ?? center.catalogue.text(.rpThePS5), center.catalogue))
                    .font(.title2)
            } else if center.needsPasscode {
                Text(center.message ?? center.catalogue.text(.rpPasscodeAsk))
                    .font(.title3)
                HStack {
                    SecureField(center.catalogue.text(.rpPasscodeField), text: $passcode)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numberPad)
                        .frame(width: 160)
                    Button(center.catalogue.text(.rpSend)) {
                        center.sendPasscode(passcode)
                        passcode = ""
                    }
                    .disabled(passcode.count != 4)
                }
            } else if let held = center.keyboardText {
                // The PS5's on-screen keyboard is open: type here instead.
                Text(center.catalogue.text(.rpTypeForPS5))
                    .font(.title3)
                HStack {
                    TextField(center.catalogue.text(.rpTextField), text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 420)
                        .onChange(of: typed) { center.typeKeyboard(typed) }
                        .onSubmit { center.finishKeyboard(accept: true) }
                    Button(center.catalogue.text(.rpEnter)) { center.finishKeyboard(accept: true) }
                        .buttonStyle(.borderedProminent)
                    Button(center.catalogue.text(.rpCancel)) { center.finishKeyboard(accept: false) }
                }
                .onAppear { typed = held }
            } else if center.pictureBlocked {
                Text(center.catalogue.text(.rpPictureBlocked))
                    .font(.title3)
            } else if center.connectionWaiting {
                ProgressView()
                Text(center.catalogue.text(.rpWaiting))
                    .font(.title3)
            }
        }
        .padding(28)
        .frame(maxWidth: 720)
        .background(.black.opacity(isShowing ? 0.55 : 0), in: .rect(cornerRadius: 24))
        .foregroundStyle(.white)
        .opacity(isShowing ? 1 : 0)
        .allowsHitTesting(isShowing)
    }

    private var isShowing: Bool { Self.hasWords(center) }

    /// True while there is something to say over the picture.
    @MainActor static func hasWords(_ center: RemotePlayCenter) -> Bool {
        center.playingConsole == nil || center.state != .playing || center.needsPasscode || center.keyboardText != nil
            || center.pictureBlocked || center.connectionWaiting
    }

    static func words(for step: RemotePlayConnectStep?, console: String, _ catalogue: Catalogue) -> String {
        switch step {
        case .wakingConsole: catalogue.text(.rpWaking, value: console)
        case .findingConsole: catalogue.text(.rpFinding, value: console)
        case .openingAccountSession, .openingStreamRoute: catalogue.text(.rpReaching, value: console)
        case .measuringConnection: catalogue.text(.rpMeasuring)
        case .startingStream: catalogue.text(.rpStartingPicture)
        case .pairing, .reachingConsole, .requestingSession, .openingControl, nil: catalogue.text(.rpConnecting, value: console)
        }
    }
}

/// Remote Play's rows in the viewer's menu window, a group for each of its
/// tabs. Each control is in one tab only.
enum RemotePlayMenu {
    static func words(for statistics: RemotePlayStatistics) -> String {
        var parts = [
            String(format: "%.1f Mbps", statistics.megabitsPerSecond),
            String(format: "%.1f%% lost", statistics.packetLoss * 100),
            String(format: "%.0f ms there and back", statistics.roundTripMilliseconds),
        ]
        if let size = statistics.consoleSize { parts.insert("\(size.width) × \(size.height)", at: 0) }
        return parts.joined(separator: " · ")
    }

    /// What the PS5 is doing, in a few words.
    @MainActor static func stateWords(_ center: RemotePlayCenter) -> String {
        let catalogue = center.catalogue
        guard center.playingConsole != nil else { return center.ending ?? catalogue.text(.rpNotPlaying) }
        if center.state == .playing { return catalogue.text(center.connectionWaiting ? .rpWaiting : .rpPlaying) }
        return RemotePlayOverlay.words(for: center.step, console: center.playingConsole?.name ?? catalogue.text(.rpThePS5), catalogue)
    }
}

/// Now playing: which PS5 and how it's going, the buttons the person can't
/// always reach on the controller, the volume, the microphone, and Stop.
struct RemotePlayNowPlaying: View {
    @Bindable var center: RemotePlayCenter
    /// Connects again after the session ended.
    let playAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(center.playingConsole?.name ?? center.catalogue.text(.rpPS5))
                    .font(.title3.weight(.semibold))
                Text(RemotePlayMenu.stateWords(center))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let statistics = center.statistics {
                    Text(RemotePlayMenu.words(for: statistics))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                // Always here: the controller's own PS button reaches the PS5 only when the person's Home-button setting allows.
                Button(center.catalogue.text(.rpPSButton), systemImage: "house") { center.goHome() }
                Button(center.catalogue.text(.rpCreate), systemImage: "square.and.arrow.up") { center.feed.press(.create) }
                Button(center.catalogue.text(.rpTouchpad), systemImage: "rectangle.and.hand.point.up.left") { center.feed.press(.touchpad) }
            }
            .disabled(center.state != .playing)
            HStack {
                Image(systemName: "speaker.wave.2").accessibilityHidden(true)
                Slider(value: $center.settings.volume, in: 0...1)
                    .frame(maxWidth: 320)
                    .accessibilityLabel(center.catalogue.text(.rpGameVolume))
            }
            Toggle(center.catalogue.text(.rpMicrophone), isOn: Binding(get: { center.microphoneOn }, set: { center.setMicrophone($0) }))
                .disabled(center.state != .playing)
            HStack(spacing: 10) {
                if center.playingConsole == nil {
                    Button(center.catalogue.text(.rpPlayAgain), action: playAgain)
                        .buttonStyle(.borderedProminent)
                        .disabled(center.playIsOnItsWay)
                } else {
                    Button(center.catalogue.text(.rpStop)) { center.stop(restingConsole: false) }
                    Button(center.catalogue.text(.rpStopAndRest)) { center.stop(restingConsole: true) }
                }
            }
        }
    }
}

/// Picture: what Remote Play adds to the viewer's own picture controls.
struct RemotePlayPictureRows: View {
    @Bindable var center: RemotePlayCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(center.catalogue.text(.rpSteadier), isOn: $center.settings.steadierOnWiFi)
            Text(center.catalogue.text(.rpSteadierNote))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Sound: the PS5's own sound choices.
struct RemotePlaySoundRows: View {
    @Bindable var center: RemotePlayCenter

    var body: some View {
        Toggle(center.catalogue.text(.rp3DAudio), isOn: $center.settings.audio3D)
    }
}

/// Controller: which one, what the game may do to it, and who gets its PS button.
struct RemotePlayControllerRows: View {
    @Bindable var center: RemotePlayCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(center.feed.controllerName ?? center.catalogue.text(.rpNoController))
                .font(.title3.weight(.semibold))
            Toggle(center.catalogue.text(.rpRumble), isOn: $center.settings.controllerFeedback)
            Toggle(center.catalogue.text(.rpMotion), isOn: $center.settings.controllerMotion)
            if center.psButton == .system {
                // On the system's default setting the PS button opens the Vision Pro's Home; the person can change it.
                VStack(alignment: .leading, spacing: 8) {
                    Text(center.catalogue.text(.rpPSButtonHome))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(center.catalogue.text(.rpOpenControllerSettings), systemImage: "gear") { center.openPSButtonSettings() }
                    if let fault = center.psButtonSettingsFault {
                        Text(center.catalogue.text(.rpSettingsDidNotOpen, value: fault))
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if center.psButton.reachesTheGame {
                Label(center.catalogue.text(.rpPSButtonToPS5), systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            #if DEBUG
            // For finding why rumble isn't felt: the controller's own rumble, with no PS5 in it.
            Button("Test rumble", systemImage: "waveform") { center.testRumble() }
            if let found = center.rumbleTest {
                Text(found)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #endif
        }
    }
}

/// The picture and sound to ask the PS5 for next time, shown under Let's play's steps.
struct RemotePlaySettingsView: View {
    @Bindable var center: RemotePlayCenter

    var body: some View {
        DisclosureGroup(center.catalogue.text(.rpPictureAndSound)) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(center.catalogue.text(.rpPicture), selection: $center.settings.picture) {
                    Text("1080p").tag(RemotePlaySettings.Picture.p1080)
                    Text("720p").tag(RemotePlaySettings.Picture.p720)
                    Text("540p").tag(RemotePlaySettings.Picture.p540)
                }
                Toggle(center.catalogue.text(.rpSixtyFrames), isOn: $center.settings.smoothFrames)
                Picker(center.catalogue.text(.rpDataRate), selection: $center.settings.megabits) {
                    Text(center.catalogue.text(.rpUsual)).tag(Int?.none)
                    ForEach(RemotePlaySettings.megabitChoices, id: \.self) { Text("\($0) Mbps").tag(Int?.some($0)) }
                }
                Picker(center.catalogue.text(.rpVideo), selection: $center.settings.codec) {
                    Text("HEVC").tag(RemotePlaySettings.Codec.hevc)
                    Text(center.catalogue.text(.rpHEVCWithHDR)).tag(RemotePlaySettings.Codec.hevcHDR)
                    Text("H.264").tag(RemotePlaySettings.Codec.h264)
                }
                Picker(center.catalogue.text(.rpSound), selection: $center.settings.sound) {
                    Text(center.catalogue.text(.rpStereo)).tag(RemotePlaySettings.Sound.stereo)
                    Text("5.1").tag(RemotePlaySettings.Sound.surround51)
                    Text("7.1").tag(RemotePlaySettings.Sound.surround71)
                }
                Toggle(center.catalogue.text(.rpRestOnStop), isOn: $center.settings.restsOnStop)
                Text(center.catalogue.text(.rpSettingsNote))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
        }
    }
}
