// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

extension AppModel {
    // MARK: Paired headsets

    /// A paired headset's name for the list: its model, never a person's name for it.
    func name(of headset: PairedHeadset) -> String {
        pairedHeadsetNames[headset.id] ?? "Vision Pro"
    }

    /// Forgets one headset. The others stay paired and connected.
    func forget(_ headset: PairedHeadset) async {
        guard let link else { return }
        forgetFailed = (try? await link.forgetHeadset(headset.id)) == nil
        guard !forgetFailed else { return }
        pairedHeadsetNames[headset.id] = nil
        UserDefaults.standard.set(pairedHeadsetNames, forKey: "pairedHeadsetNames")
        linkState = await link.state
        await refreshPeers()
    }

    // MARK: The Vision Pro app

    func startPresence() {
        let presence = presence
        Task { [weak self] in
            for await change in presence.changes {
                self?.presenceChanged(change)
            }
        }
        Task { await presence.start() }
    }

    private func presenceChanged(_ change: HeadsetPresenceSearch.Change) {
        #if DEBUG
        DebugLaunch.log("Vision Pro search: \(change)")
        // `--guide code` shows a Vision Pro as seen, whatever the network says.
        if debugSeen != nil { return }
        #endif
        switch change {
        case .seen(let headsets):
            presenceDenied = false
            seenHeadsets = headsets
        case .localNetworkDenied:
            presenceDenied = true
            seenHeadsets = []
        }
        // A Vision Pro with a saved pairing gets a few seconds to reconnect by itself.
        if seenHeadsets.contains(where: \.hasKey), !isConnected {
            guard reconnectChance == nil, !reconnectHadItsChance else { return }
            reconnectChance = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.reconnectHadItsChance = true
            }
        } else if seenHeadsets.isEmpty {
            reconnectChance?.cancel()
            reconnectChance = nil
            reconnectHadItsChance = false
        }
    }

    var headsetApp: LinkSituation.HeadsetApp {
        if appearsConnected { return .connected }
        guard !seenHeadsets.isEmpty else { return .notSeen }
        return .seen(hasKey: seenHeadsets.contains(where: \.hasKey))
    }

    /// Connected, or shown as connected for a screenshot.
    var appearsConnected: Bool {
        #if DEBUG
        if debugConnected { return true }
        #endif
        return isConnected
    }

    var linkSituation: LinkSituation {
        var failure: LinkFailure?
        if case .failed(let linkFailure) = linkState { failure = linkFailure }
        if case .failed(let pairingFailure) = pairingPhase { failure = pairingFailure }
        if presenceDenied { failure = .localNetworkDenied }
        return LinkSituation(headsetApp: headsetApp, macIsPaired: hasPairedHeadset, reconnectHadItsChance: reconnectHadItsChance, failure: failure)
    }

    /// Nil once connected and tested: from then on each card holds its next steps.
    var screenStep: OneScreenStep? {
        oneScreenStep(link: linkSituation, facts: facts, findings: findings, catalogue: store.catalogue)
    }

    /// Opens a pairing window when pairing is the next step, and closes it
    /// when it isn't. An expired window is replaced, so pairing is always open.
    func syncPairing() {
        #if DEBUG
        if debug.usesLink { return }
        if let sample = debug.pairingSample {
            let end = Date().addingTimeInterval(110)
            pairingPhase = switch sample {
            case "code": .showingCode(PairingWindow(code: "482913", expiresAt: end))
            case "matched": .showingCode(PairingWindow(code: "482913", matchedInHeadset: true, expiresAt: end))
            case "stopped": .failed(.pairingStopped)
            default: .showingCode(PairingWindow(code: nil, expiresAt: end))
            }
            return
        }
        #endif
        let wantsCode = !isConnected && screenStep == .compareCodes
        switch pairingPhase {
        case nil, .expired:
            if wantsCode, canPair { openPairingCode() }
        case .showingCode, .opening:
            if !wantsCode { closePairing() }
        case .paired, .failed, .intro:
            if isConnected { pairingPhase = nil }
        }
    }

    /// The Mac handed over the key, which doesn't prove the Vision Pro kept it.
    /// If the two aren't connected soon after, pairing starts over, so a code
    /// shows again rather than a spinner with no way on.
    func givePairedConnectionItsChance() {
        // One at a time, so an earlier pairing's wait can't end a later one.
        pairedChance?.cancel()
        pairedChance = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.pairingPhase == .paired, !self.isConnected else { return }
            self.pairingPhase = nil
            self.syncPairing()
        }
    }

    // MARK: Pairing

    func beginPairing() {
        // Anyone already paired has been through the Local Network prompt.
        if hasPairedHeadset {
            openPairingCode()
        } else {
            pairingPhase = .intro
        }
    }

    func openPairingCode() {
        guard let link else { return }
        pairingPhase = .opening
        Task {
            do {
                let window = try await link.openPairingWindow()
                if pairingPhase == .opening { pairingPhase = .showingCode(window) }
            } catch {
                // The event for a Local Network refusal says more than this error does.
                if pairingPhase == .opening {
                    pairingPhase = .failed(error as? LinkFailure ?? .couldNotStartPairing)
                }
            }
        }
    }

    func closePairing() {
        pairingPhase = nil
        guard let link else { return }
        Task { await link.closePairingWindow() }
    }

    /// The person says the code here is the one in their Vision Pro. Only this
    /// lets the Mac hand over its key: see `HostLink.confirmPairingCode()`.
    func codesMatch() {
        guard let link, case .showingCode(let window) = pairingPhase, window.code != nil else { return }
        Task { await link.confirmPairingCode() }
    }

    /// The person says the codes differ, so something else answered. Nothing
    /// is paired, and the step says so until they pair again.
    func codesDiffer() {
        guard let link, case .showingCode = pairingPhase else { return }
        pairingPhase = .failed(.pairingStopped)
        Task { await link.closePairingWindow() }
    }

    func forgetHeadsets() async {
        guard let link else { return }
        forgetFailed = (try? await link.forgetPairing()) == nil
        guard !forgetFailed else { return }
        pairedHeadsetNames = [:]
        UserDefaults.standard.removeObject(forKey: "pairedHeadsetNames")
        linkState = await link.state
        lastHeadset = nil
        peerHeadsets = [:]
        await refreshPeers()
        save()
    }
}
