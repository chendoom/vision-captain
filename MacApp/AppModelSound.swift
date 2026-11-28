// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import Foundation
import VisionHDMICore

extension AppModel {
    /// macOS is asking whether this app may use the microphone, or the answer
    /// was no, so no capture device's sound can be read for the headset.
    var soundNeedsMicrophone: Bool {
        if soundSending == .waitingForMicrophone { return true }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        return status == .denied || status == .restricted
    }

    // MARK: Sound

    /// This Mac's capture devices, whose sound the headset's capture viewer can play.
    var soundCardNames: [String] {
        mac?.soundCardNames(catalogue: store.catalogue) ?? []
    }

    /// Plays the capture device's sound through this Mac while the connected
    /// Vision Pro's viewer has its sound set to the Mac, and stops when it
    /// doesn't or goes away.
    /// The connected Vision Pro's facts, the newest if there are several.
    var liveHeadset: HeadsetFacts? {
        connectedPeers.last.flatMap { peerHeadsets[$0.id] }
    }

    func syncSoundHere() {
        let live = liveHeadset
        soundRelay.setSmallPieces(live?.soundInSmallPieces == true)
        measureSync(live?.measuringSync == true)
        let wanted = live?.soundOnMac == true
        if wanted, soundSending != .playingHere {
            soundRelay.playHere(cardNames: soundCardNames)
        } else if !wanted, soundSending == .playingHere {
            soundRelay.stop()
        }
    }

    /// The Vision Pro's sync test: while it's on, what this Mac measures at its
    /// capture device goes to the Vision Pro every 5 seconds.
    private func measureSync(_ on: Bool) {
        soundRelay.setMeasuringSync(on)
        guard on != (syncTask != nil) else { return }
        syncTask?.cancel()
        syncTask = nil
        syncAtMac = nil
        soundStats = nil
        desktopLinkUp = nil
        guard on else {
            shareFacts()
            return
        }
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                self.syncAtMac = self.soundRelay.syncReading
                self.desktopLinkUp = DesktopLink.isUp()
                if let busy = self.processorLoad.percentSinceLastLook() {
                    self.soundStats = MacSoundStats(processorPercent: busy, droppedPercent: self.soundRelay.droppedPercent)
                }
                self.shareFacts()
            }
        }
    }
}
