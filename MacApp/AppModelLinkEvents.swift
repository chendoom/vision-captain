// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

extension AppModel {
    // MARK: Link events

    func handle(_ event: LinkEvent) {
        switch event {
        case .stateChanged(let state):
            linkState = state
            Task { await refreshPeers() }
            #if DEBUG
            DebugLaunch.log("link state: \(DebugLaunch.describe(state))")
            #endif
        case .pairingWindowChanged(let window):
            pairingWindowChanged(window)
            syncPairing()
        case .pairingFinished(let failure):
            if pairingPhase != nil {
                pairingPhase = failure.map(PairingPhase.failed) ?? .paired
            }
            if pairingPhase == .paired { givePairedConnectionItsChance() }
            Task { await refreshPeers() }
            #if DEBUG
            DebugLaunch.log("pairing finished: \(failure?.rawValue ?? "ok")")
            #endif
        case .macsFound:
            break
        case .peerFactsChanged(let peer, let peerFacts):
            if let headset = peerFacts.headset {
                peerHeadsets[peer.id] = headset
                keepForLater(headset)
            }
            testResults = testResults.merging(peerFacts.testResults)
            endHeadsetTestIfDone()
            Task { await refreshPeers() }
            // A Vision Pro app from before the two told each other their versions
            // drops what it doesn't know, so its copy can't take those away here.
            let fromOlderApp = peerFacts.headset?.appVersion == nil
            adoptAnswers(from: peerFacts.answers, fromOlderApp: fromOlderApp)
            // What the Vision Pro shows, when it changed there last.
            let newest = screenState.newest(peerFacts.screen, fromOlderApp: fromOlderApp)
            if newest != screenState { screenState = newest }
            save()
            shareFacts()
            #if DEBUG
            DebugLaunch.log("peer facts: \(peerFacts.headset?.modelIdentifier ?? "no headset")")
            runDebugNetworkTestIfAsked()
            #endif
        case .testResultsReceived(let results):
            testResults = testResults.merging(results)
            endHeadsetTestIfDone()
            save()
            shareFacts()
            scheduleChangeLog()
        case .networkTestStarted:
            networkTestBegan()
            #if DEBUG
            DebugLaunch.log("network test started")
            #endif
        case .networkTestFinished(let result):
            // Kept as the newest and as this connection's own.
            let key = networkConnectionKey(allFacts, catalogue: store.catalogue)
            var updated = testResults
            updated.recordNetwork(result, on: key)
            testResults = updated
            if let key {
                networkResultConnection = NetworkResultConnection(measuredOn: result.measuredOn, macKey: key)
            }
            networkTestEnded(.idle)
            save()
            shareFacts()
            scheduleChangeLog()
            #if DEBUG
            DebugLaunch.log("network test finished")
            if debug.runNetworkTest { DebugLaunch.finish(printing: result) }
            #endif
        case .networkTestFailed(let failure):
            networkTestEnded(.failed(failure))
            #if DEBUG
            if debug.runNetworkTest { DebugLaunch.fail("network test failed: \(failure.rawValue)") }
            #endif
        case .headsetRequestChanged, .remotePlayHandover:
            // Only a headset is asked for things, or handed Remote Play.
            break
        }
    }

    private func pairingWindowChanged(_ window: PairingWindow?) {
        if let window {
            if case .showingCode = pairingPhase { pairingPhase = .showingCode(window) }
            #if DEBUG
            // `--auto-pair` runs with nobody there to press.
            if debug.autoPairCode != nil, window.code != nil, let link {
                DebugLaunch.log("pairing code shown; saying it matches")
                Task { await link.confirmPairingCode() }
            }
            #endif
            return
        }
        // Pairing and refusals close the window too, and report by their own event.
        // Only running out of time closes it with nothing to follow.
        if case .showingCode(let old) = pairingPhase, Date().addingTimeInterval(1) >= old.expiresAt {
            pairingPhase = .expired
        }
    }

    func refreshPeers() async {
        guard let link else { return }
        connectedPeers = await link.connectedPeers
        pairedHeadsets = await link.pairedHeadsets
        peerHeadsets = peerHeadsets.filter { id, _ in connectedPeers.contains { $0.id == id } }
        // Remember what each connected headset is, for the list in Settings.
        for peer in connectedPeers {
            guard let id = peer.pairingID, let headset = peerHeadsets[peer.id] else { continue }
            let name = store.catalogue.headsetName(for: headset)
            if pairedHeadsetNames[id] != name {
                pairedHeadsetNames[id] = name
                UserDefaults.standard.set(pairedHeadsetNames, forKey: "pairedHeadsetNames")
            }
        }
        syncSoundHere()
    }

    /// Keeps a connected Vision Pro's facts for when it isn't. While the strap is
    /// cabled to this Mac, the Vision Pro's "wired" is that cable, so the copy
    /// mustn't say Ethernet because of it, or it would once the cable is
    /// unplugged. Done again after each look at this Mac, since the strap shows
    /// up here seconds after the Vision Pro says it's wired.
    func keepForLater(_ headset: HeadsetFacts) {
        var kept = headset
        if SetupFacts(mac: mac).strapLink(catalogue: store.catalogue) != nil {
            kept.networkInterfaceTypes.removeAll { $0 == "wired" }
        }
        if kept != lastHeadset { lastHeadset = kept }
    }
}
