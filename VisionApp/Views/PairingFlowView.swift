// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import UIKit
import VisionHDMICore

/// Whenever the headset isn't connected, this bar above the platforms looks for
/// the Mac and pairs with it: both show one code, and the person says on each
/// that they match. A headset paired before reconnects by itself with its saved
/// key, so it doesn't pair again at once, even though the Mac offers to. It
/// does only when that can't work: the Mac turned the key down, or nothing
/// connected in a few seconds, as when the Mac lost its pairing.
/// While this page shows, the Vision Pro tells Macs nearby that the app is
/// open here, and whether it holds a saved pairing. A Mac opens pairing only
/// then, after the same few seconds for a saved pairing, so the two can't wait
/// on each other.
/// The Mac app says every step around it.
struct PairingFlowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    @State private var searchIsSlow = false
    /// Set once a saved pairing has had its chance to reconnect.
    @State private var reconnectHadItsChance = false
    @State private var chosen: DiscoveredMac?
    @State private var isPairing = false
    @State private var failure: LinkFailure?
    /// In the bar above the platforms, smaller than a page of its own.
    var compact = false
    /// False when the view around it starts and stops the search for the Mac,
    /// as `MacBar` does so the search carries on behind its quiet line.
    var managesSearch = true

    /// How long a saved pairing gets before pairing again. A reconnect
    /// usually takes a second or two.
    private static let reconnectSeconds = 10.0

    private var catalogue: Catalogue { model.catalogue }

    var body: some View {
        VStack(spacing: compact ? 10 : 28) {
            if let chosen {
                compareCode(with: chosen)
            } else if asksForCode, model.foundMacs.count > 1 {
                chooseMac
            } else {
                searching
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: compact ? 760 : 600)
        .padding(compact ? 18 : 40)
        .task {
            #if DEBUG
            if let sample = DebugLaunch.current.pairingSample {
                chosen = .sample(name: "MacBook Air")
                if sample == "stopped" { failure = .pairingStopped } else { model.showSamplePairing(matched: sample == "matched") }
                return
            }
            #endif
            // The search starts at once. The Mac's step has already said to allow
            // the Local Network prompt that this brings up.
            if managesSearch { await model.beginPairing() }
            try? await Task.sleep(for: .seconds(Self.reconnectSeconds))
            reconnectHadItsChance = true
            chooseTheOnlyMac()
            try? await Task.sleep(for: .seconds(5))
            searchIsSlow = true
        }
        .onDisappear {
            if managesSearch { Task { await model.endPairing() } }
        }
        .onChange(of: model.foundMacs) { _, macs in
            // The Mac stops offering to pair the moment it works, so ignore that.
            guard !isPairing else { return }
            if let current = chosen, !macs.contains(current), failure == nil {
                chosen = nil
            }
            chooseTheOnlyMac()
        }
        .onChange(of: model.linkState) { _, _ in
            chooseTheOnlyMac()
        }
    }

    /// True once pairing is the way on: never paired, the saved key was turned
    /// down, or it had its chance to reconnect and didn't.
    private var asksForCode: Bool {
        if case .failed(.keyRejected) = model.linkState { return true }
        return !model.hasPairing || reconnectHadItsChance
    }

    private func chooseTheOnlyMac() {
        guard asksForCode, chosen == nil, !isPairing, model.foundMacs.count == 1 else { return }
        choose(model.foundMacs[0])
    }

    private func choose(_ mac: DiscoveredMac) {
        chosen = mac
        pair(with: mac)
    }

    // MARK: Searching

    @ViewBuilder
    private var searching: some View {
        if case .failed(.localNetworkDenied) = model.linkState {
            FollowMacHeader(symbol: "wifi.exclamationmark", title: catalogue.text(.headsetLooking), tint: .orange, compact: compact)
            Text(LinkFailure.localNetworkDenied.message(in: catalogue))
                .font(.title3)
            Button(catalogue.text(.openSettings)) {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            }
        } else if model.hasPairing {
            FollowMacHeader(symbol: "laptopcomputer", title: catalogue.text(.headsetReconnecting), compact: compact)
            ProgressView()
            Text(catalogue.text(.headsetReconnectHelp))
                .font(.title3)
            if case .failed(let failure) = model.linkState {
                Text(failure.message(in: catalogue))
                    .foregroundStyle(.secondary)
            } else if searchIsSlow {
                Text(catalogue.text(.pairingStillLookingForMac))
                    .foregroundStyle(.secondary)
            }
        } else {
            FollowMacHeader(symbol: "laptopcomputer", title: catalogue.text(.headsetLooking), compact: compact)
            ProgressView()
            Text(catalogue.text(.headsetLookingForMac))
                .font(.title3)
            Text(catalogue.text(searchIsSlow ? .pairingStillLookingForMac : .pairingHeadsetStepPrompt))
                .foregroundStyle(.secondary)
            if let failure {
                Text(failure.message(in: catalogue))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var chooseMac: some View {
        FollowMacHeader(symbol: "laptopcomputer", title: "Which Mac?", compact: compact)
        Text(catalogue.text(.headsetChooseMac))
            .font(.title3)
            .foregroundStyle(.secondary)
        VStack(spacing: 12) {
            ForEach(model.foundMacs) { mac in
                Button(mac.name) { choose(mac) }
                    .controlSize(.large)
            }
        }
    }

    // MARK: Comparing the code

    /// The code to compare with the Mac's, and the two answers. Pairing starts
    /// as soon as a Mac is chosen: the code comes from both devices, so there
    /// is nothing to show until they have met.
    @ViewBuilder
    private func compareCode(with mac: DiscoveredMac) -> some View {
        if let code = model.pairingCode {
            FollowMacHeader(symbol: "number", title: catalogue.text(.headsetCompareCode), compact: compact)
            Text(mac.name)
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(code.prefix(3) + " " + code.suffix(3))
                .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
            if model.pairingMatched {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(catalogue.text(.headsetMatchOnMacToo))
                }
                .font(.title3)
            } else {
                Text(catalogue.text(.headsetCompareHelp))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                HStack(spacing: 20) {
                    Button(catalogue.text(.pairDifferent)) { model.answerPairing(codesMatch: false) }
                        .buttonStyle(.bordered)
                    // On glass a prominent button is no different from a plain one without a colour.
                    Button(catalogue.text(.pairMatch)) { model.answerPairing(codesMatch: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                }
                .controlSize(.large)
                #if DEBUG
                .task {
                    // `--type-code` presses "They match", as a person would.
                    if DebugLaunch.current.typeCode != nil { model.answerPairing(codesMatch: true) }
                }
                #endif
            }
        } else if let failure {
            FollowMacHeader(symbol: "laptopcomputer", title: mac.name, compact: compact)
            Text(failure.message(in: catalogue))
                .font(.title3)
                .foregroundStyle(.orange)
            Button(catalogue.text(.pairAgain)) { pair(with: mac) }
                .controlSize(.large)
        } else {
            FollowMacHeader(symbol: "laptopcomputer", title: mac.name, compact: compact)
            ProgressView()
        }
    }

    private func pair(with mac: DiscoveredMac) {
        guard !isPairing else { return }
        isPairing = true
        failure = nil
        Task {
            let result = await model.pair(with: mac)
            isPairing = false
            guard let result else { return }
            // The failure stays, with Pair again, until the person asks: trying
            // again by itself would put a new code on the Mac over and over.
            failure = model.foundMacs.contains(mac) ? result : .pairingNotOpen
        }
    }
}
