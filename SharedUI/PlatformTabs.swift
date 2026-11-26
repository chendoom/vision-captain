// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

// MARK: - Platforms

/// A tab for each platform you play, in one order. One is always open, so the
/// screen is always about one platform; its verdict is in the panel. A platform
/// coming soon, such as PS5, comes after the rest, greyed with "Coming soon",
/// and doesn't open. Platforms you don't play
/// are added on the picture. Beside the tabs, "Best with my hardware" says what
/// green means: off, the best anyone can get; on, the best with what you have.
/// While Mac is open, the "Multiplayer" switch follows it, so the one
/// that's always there never moves.
struct PlatformTabs: View {
    @Environment(PlatformScreen.self) private var screen

    var body: some View {
        let catalogue = screen.catalogue
        HStack(spacing: 6) {
            ForEach(platformTabs(screen.source.answers, comingSoon: catalogue.comingSoon), id: \.self) { target in
                let isOpen = screen.focusedPlatform == target
                if catalogue.comingSoon.contains(target) {
                    // Shown, not offered yet.
                    HStack(spacing: 8) {
                        Label(catalogue.wording.label(for: target), systemImage: target.symbol)
                        Text(catalogue.text(.oneComingSoon))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.2)))
                    }
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.panelFill.opacity(0.6)))
                    .help(catalogue.text(.oneComingSoonHelp, value: catalogue.wording.label(for: target)))
                } else {
                Button {
                    screen.choose(target)
                } label: {
                    Label(catalogue.wording.label(for: target), systemImage: target.symbol)
                        .font(.title3.weight(isOpen ? .semibold : .regular))
                        .foregroundStyle(isOpen ? Color.white : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(isOpen ? Color.accentColor : Color.panelFill))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                }
            }
            Divider()
                .frame(height: 22)
                .padding(.horizontal, 10)
            // How you'll play the open platform, beside its tab (decided 19 Nov 2026).
            let ways = screen.focus.ways
            if !ways.isEmpty {
                WaysPicker(target: screen.focusedPlatform, ways: ways)
                Divider()
                    .frame(height: 22)
                    .padding(.horizontal, 10)
            }
            Toggle(isOn: Binding(get: { screen.source.answers.judgesByOwnHardware }, set: { screen.setJudgesByOwnHardware($0) })) {
                Text(catalogue.text(.oneOwnHardware))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .fixedSize()
            .help(catalogue.text(.oneOwnHardwareHelp))
            if screen.focusedPlatform.hasMultiplayer {
                Divider()
                    .frame(height: 22)
                    .padding(.horizontal, 10)
                Toggle(isOn: Binding(get: { screen.source.answers.playsMultiplayer }, set: { screen.setPlaysMultiplayer($0) })) {
                    Text(catalogue.text(.focusPlaysMultiplayer))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

extension PlayTarget {
    var symbol: String {
        switch self {
        case .ps5: "playstation.logo"
        case .xbox: "xbox.logo"
        case .macGames: "laptopcomputer"
        case .geforceNow: "cloud"
        }
    }
}

/// The blue dot on what the last change touched, the same as the test
/// history's. It pulses a few times when the change is new.
struct ChangeDot: View {
    let change: SetupChange
    @State private var ring = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: 11, height: 11)
            .overlay(Circle().strokeBorder(Color.nodeFill, lineWidth: 2))
            .background(
                Circle()
                    .stroke(Color.accentColor, lineWidth: 3)
                    .scaleEffect(ring ? 2.6 : 1)
                    .opacity(ring ? 0 : 0.9)
            )
            .id(change.id)
            .onAppear {
                guard !reduceMotion, Date().timeIntervalSince(change.date) < 6 else { return }
                withAnimation(.easeOut(duration: 1.1).repeatCount(3, autoreverses: false)) { ring = true }
            }
            .accessibilityLabel("Changed")
    }
}
