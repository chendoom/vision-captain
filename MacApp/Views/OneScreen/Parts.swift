// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AppKit
import SwiftUI
import VisionHDMICore

// Small parts the one screen shares: where to look, marks, help that opens in
// place, the connection badge, and how a link or a device is drawn.

/// Where to do this step. Its words say it, so the colour is only a help.
struct PlaceBadge: View {
    @Environment(AppModel.self) private var model
    let place: StepPlace
    var consoleName: String?
    /// Smaller, for a badge on each line of a list.
    var compact = false

    private var words: String {
        let catalogue = model.store.catalogue
        switch place {
        case .mac: return catalogue.text(.placeMac)
        case .headset: return catalogue.text(.placeHeadset)
        case .both: return catalogue.text(.placeBoth)
        case .console: return catalogue.text(.placeConsole, value: consoleName ?? "console")
        }
    }

    private var symbol: String {
        switch place {
        case .mac: "laptopcomputer"
        case .headset: "visionpro"
        case .both: "arrow.left.arrow.right"
        case .console: "gamecontroller"
        }
    }

    private var color: Color {
        switch place {
        case .mac: Palette.mac
        case .headset: Palette.headset
        case .both: Palette.both
        case .console: Palette.console
        }
    }

    var body: some View {
        Label(words, systemImage: symbol)
            .font(compact ? .callout.weight(.semibold) : .title3.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 4 : 7)
            .background(Capsule().fill(color.opacity(0.13)))
            .overlay(Capsule().strokeBorder(color.opacity(0.35)))
    }
}

/// Colours that keep 4.5:1 for their words on their own tinted capsule, in light
/// and dark. The system's blue, purple, teal and orange don't.
enum Palette {
    static let mac = dynamic(light: 0x0058C4, dark: 0x64AAFF)
    static let headset = dynamic(light: 0x7B2FB0, dark: 0xDA9BF7)
    static let both = dynamic(light: 0x0B6F7D, dark: 0x40C8E0)
    static let console = dynamic(light: 0xA35200, dark: 0xFFB340)
    /// For small words in the app's blue, such as "Yours".
    static let label = dynamic(light: 0x0058C4, dark: 0x5AA5FF)

    /// The colour of a place to look.
    static func color(_ place: StepPlace) -> Color {
        switch place {
        case .mac: mac
        case .headset: headset
        case .both: both
        case .console: console
        }
    }

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return rgb(isDark ? dark : light)
        })
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// How sure a line of advice is: a green tick for measured and good, a yellow
/// "!" for measured and short, a grey "?" for reported by others, and an empty
/// circle for not yet. The shape says it as well as the colour.
/// One line under a step's words that opens in place, such as "No Connect
/// button?". The line stays where it is and only its chevron turns, so the
/// buttons below move down rather than the line moving away.
struct HelpDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @State private var isOpen = Self.startsOpen

    /// Closed, except in a debug launch with `--open-all`.
    private static var startsOpen: Bool {
        #if DEBUG
        DebugLaunch.current.openAll
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                isOpen.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.title3.weight(.semibold))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .padding(.leading, 24)
            }
        }
    }
}

/// A step's own help text, opened in place.
struct StepHelp: View {
    let title: String
    let text: String

    var body: some View {
        HelpDisclosure(title: title) {
            Wrapped(text).font(.title3)
        }
    }
}

extension View {
    /// The main button on the next step.
    func mainStepButton() -> some View {
        buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

/// The connection in a few words: the one place it's said. The full advice is in
/// its help, because after a few seconds without the headset both apps go back
/// to connecting anyway.
/// Says so, on a line under the Vision Pro's status, for as long as this Mac sends a
/// capture device's sound to the Vision Pro or plays it here. It has no button:
/// the choice is in the Vision Pro's capture viewer, its one place (decided 19 Nov
/// 2026). It says why macOS shows its microphone light.
struct SoundSendingBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let catalogue = model.store.catalogue
        switch model.soundSending {
        case .idle:
            EmptyView()
        case .sending:
            line(symbol: "speaker.wave.2.fill", words: catalogue.text(.soundSendingNow), help: catalogue.text(.soundSendingHelp))
        case .playingHere:
            line(symbol: "laptopcomputer", words: catalogue.text(.soundPlayingHere), help: catalogue.text(.soundPlayingHereHelp))
        case .waitingForMicrophone:
            line(symbol: "mic.fill", words: catalogue.text(.soundWaitingForMicrophone), help: catalogue.text(.soundWaitingForMicrophoneHelp))
        }
    }

    private func line(symbol: String, words: String, help: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(words)
                .lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.orange.opacity(0.14)))
        .help(help)
        .padding(.bottom, 8)
    }
}

struct ConnectionBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let connected = model.appearsConnected
        let found = model.headsetApp != .notSeen && !connected
        let color: Color = connected ? .green : found ? .accentColor : .orange
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            Text(words(connected: connected, found: found))
                .lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.14)))
        .help(connected ? model.connectionLine : model.store.catalogue.text(.homeNotConnected))
    }

    private func words(connected: Bool, found: Bool) -> String {
        if model.isConnected { return model.connectionLine }
        if connected { return model.store.catalogue.text(.oneBadgeConnected) }
        if let problem = model.linkProblem { return problem }
        return model.store.catalogue.text(found ? .oneBadgeFound : .oneBadgeNotConnected)
    }
}
