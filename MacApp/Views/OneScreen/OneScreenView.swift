// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AppKit
import SwiftUI
import VisionHDMICore

/// The Mac app's one screen: a tab for each platform you play, with the
/// Vision Pro's status at the end of the row; the screen is always about one
/// platform: on the left the verdict and the parts, and on the right the
/// picture of the home with its path lit, where a part's details open. While getting
/// connected, the status is the one thing to do next, and opens its instructions.
struct OneScreenView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PlatformTabs()
                HeaderStatus()
                    .padding(.trailing, 20)
            }
            // On a line of its own, under the Vision Pro's status: the row above
            // is full at the window's smallest width, and tabs squeezed by one
            // more thing break up.
            SoundSendingBadge()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 20)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                FocusPanel()
                    .frame(width: 380)
                Divider()
                HomeScene()
                    .padding(20)
            }
        }
        .navigationTitle("Vision Captain")
    }
}

// MARK: - The next step

/// The Vision Pro's status, in one place at the end of the tabs: connected,
/// or while getting connected, the one thing to do next, as a pill in the
/// colour of where to look. It shows the code itself; clicking it opens the
/// step's instructions, help and button.
private struct HeaderStatus: View {
    @Environment(AppModel.self) private var model
    @State private var showsStep = false

    var body: some View {
        if let step = model.screenStep {
            let words = oneScreenStepWords(step, catalogue: model.store.catalogue)
            Button {
                showsStep.toggle()
            } label: {
                HStack(spacing: 8) {
                    PlaceBadge(place: words.place, compact: true)
                    Text(words.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if case .compareCodes = step, case .showingCode(let window) = model.pairingPhase, let code = window.code {
                        Text(code.prefix(3) + " " + code.suffix(3))
                            .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.leading, 4)
                .padding(.trailing, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(Palette.color(words.place).opacity(0.14)))
                .overlay(Capsule().strokeBorder(Palette.color(words.place).opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsStep, arrowEdge: .bottom) {
                NextStepCard(step: step)
                    .frame(width: 380)
            }
            #if DEBUG
            .task {
                // `--show-step`: once the window has settled, as a click would find it.
                guard DebugLaunch.current.showStep else { return }
                try? await Task.sleep(for: .seconds(2))
                showsStep = true
            }
            #endif
        } else {
            ConnectionBadge()
                // The step went, so its instructions close with it, rather
                // than opening unasked the next time there's a step.
                .onAppear { showsStep = false }
        }
    }
}

/// One instruction in one place, saying where to look, until both apps are
/// connected and the Wi-Fi is tested. The code shows here, and only once
/// Vision HDMI is open in the Vision Pro.
private struct NextStepCard: View {
    @Environment(AppModel.self) private var model
    let step: OneScreenStep

    private var catalogue: Catalogue { model.store.catalogue }

    var body: some View {
        let words = oneScreenStepWords(step, catalogue: catalogue)
        VStack(alignment: .leading, spacing: 8) {
            PlaceBadge(place: words.place, compact: true)
            Text(words.title)
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Wrapped(words.text)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let help = words.help {
                StepHelp(title: words.helpTitle ?? catalogue.text(.stepHelpTitle), text: help)
                    .padding(.top, 2)
            }
            action(step)
                .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08))
    }

    @ViewBuilder
    private func action(_ step: OneScreenStep) -> some View {
        switch step {
        case .compareCodes:
            CodeBox()
        case .testNetwork:
            NetworkTestButton(prominent: true)
        case .reconnecting:
            ProgressView()
                .controlSize(.large)
        case .fixLink(.localNetworkDenied):
            Button(catalogue.text(.openSettings)) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.large)
        case .fixLink, .openHeadsetApp:
            EmptyView()
        }
    }
}

/// The code to compare with the Vision Pro's, its two answers and its
/// countdown, and what to do when pairing was stopped.
private struct CodeBox: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let catalogue = model.store.catalogue
        switch model.pairingPhase {
        case .showingCode(let window):
            if let code = window.code {
                VStack(alignment: .leading, spacing: 6) {
                    Text(code.prefix(3) + " " + code.suffix(3))
                        .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                        .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                    Text(catalogue.text(window.matchedInHeadset ? .onePairMatchedInHeadset : .onePairAsk))
                        .font(.callout)
                    HStack(spacing: 8) {
                        Button(catalogue.text(.pairDifferent)) { model.codesDiffer() }
                        Button(catalogue.text(.pairMatch)) { model.codesMatch() }
                            .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.large)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(catalogue.text(.onePairWaiting))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 8) {
                WarningLine(text: failure.message(in: catalogue))
                Button(catalogue.text(.pairAgain)) { model.openPairingCode() }
                    .disabled(!model.canPair)
            }
        case .paired:
            ProgressView().controlSize(.large)
        case .intro, .opening, .expired, nil:
            ProgressView().controlSize(.large)
        }
    }
}

/// Runs the network test, or says it's running and what went wrong last time.
struct NetworkTestButton: View {
    @Environment(AppModel.self) private var model
    var prominent = false

    var body: some View {
        let catalogue = model.store.catalogue
        VStack(alignment: .leading, spacing: 6) {
            if model.isNetworkTestRunning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(catalogue.text(.oneTesting))
                }
            } else if prominent {
                Button(catalogue.text(.oneTestNow)) { model.runNetworkTest() }
                    .mainStepButton()
                    .disabled(!model.isConnected)
            } else {
                Button(catalogue.text(.oneTestNow)) { model.runNetworkTest() }
                    .disabled(!model.isConnected)
            }
            if case .failed(let failure) = model.networkTest {
                Text(failure.message(in: catalogue))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
