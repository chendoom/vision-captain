// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import GameController
import RemotePlayKit
import AVFoundation
import os
import RealityKit
import Spatial
import SwiftUI
import UIKit
import VisionHDMICore

extension CaptureViewerModel {
    /// Such as "Last 5 s: ran dry 2 times, 0.10 s skipped, holding 140 ms".
    nonisolated static func statusWords(_ report: SoundReport) -> String {
        guard report.receivedFrames > 0 else { return "Last \(RelayedSound.reportSeconds) s: no sound from the Mac" }
        return "Last \(RelayedSound.reportSeconds) s: ran dry \(report.dryRuns) times, \(String(format: "%.2f", Double(report.droppedFrames) / SoundStreamFormat.sampleRate)) s skipped, holding \(report.holdingMilliseconds) ms, \(waitingWords(low: report.waitingLowMilliseconds, high: report.waitingHighMilliseconds))\(caughtUpWords(report.caughtUpFrames, bridged: report.bridgedFrames))"
    }

    /// Such as "70 to 150 ms waiting": the lag the buffer added.
    nonisolated static func waitingWords(low: Int, high: Int) -> String {
        low < 0 ? "nothing played" : "\(low) to \(high) ms waiting"
    }

    /// Such as ", 0.04 s caught up", or nothing when none was.
    nonisolated static func caughtUpWords(_ frames: Int, bridged: Int = 0) -> String {
        (bridged > 0 ? ", \(bridged * 1_000 / Int(SoundStreamFormat.sampleRate)) ms gained by playing slow over a wait" : "")
            + (frames > 0 ? ", \(String(format: "%.2f", Double(frames) / SoundStreamFormat.sampleRate)) s caught up" : "")
    }

    /// The buffer's name for the logs, with the manual one's size.
    /// How visionOS took the sound from the buffer, for the summary line.
    nonisolated static func askWords(reads: Int, largest: Int, seconds: Int) -> String {
        guard reads > 0, seconds > 0 else { return "" }
        return String(format: "; visionOS took it %d times a second, up to %.1f ms at once", reads / seconds, Double(largest) * 1_000 / SoundStreamFormat.sampleRate)
    }

    /// What the app and the Vision Pro were doing, for the summary line: the
    /// sound comes well in one viewer session and in gulps in another, with
    /// nothing in the network to say why (20 Nov 2026), so each summary says
    /// what might differ.
    func stateWords(priority: Int) -> String {
        let app = switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "in the background"
        @unknown default: "unknown"
        }
        let scenes = UIApplication.shared.connectedScenes.map { scene in
            switch scene.activationState {
            case .foregroundActive: "active"
            case .foregroundInactive: "inactive"
            case .background: "background"
            case .unattached: "unattached"
            @unknown default: "unknown"
            }
        }.joined(separator: " ")
        let heat = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "cool"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        let picture = [smooth ? "smooth" : nil, curved ? "curved" : nil, threeD ? "3D" : nil].compactMap { $0 }.joined(separator: " ")
        let link = switch appForStop?.mac?.desktopLinkUp {
        case true?: "up"
        case false?: "down"
        case nil: "not known"
        }
        return "; Mac's desktop link \(link), desktop \(appForStop?.mac?.visionVirtualDisplayActive == true ? "showing" : "not showing"); app \(app), windows \(scenes), heat \(heat)\(ProcessInfo.processInfo.isLowPowerModeEnabled ? ", low power" : ""), picture \(picture.isEmpty ? "plain" : picture), sound's thread priority \(priority), by \(soundStream?.pathWords ?? "no stream")"
    }

    /// In datagrams: what was lost and what came too late since the last summary.
    func datagramWords() -> String {
        guard let counts = soundStream?.takeDatagramCounts() else { return "" }
        let rate = Int(SoundStreamFormat.sampleRate)
        return "; without resends: \(counts.pieces) pieces, \(counts.lostFrames * 1_000 / rate) ms of sound lost, \(counts.recoveredFrames * 1_000 / rate) ms saved by later pieces, \(counts.latePieces) pieces too late" + arrivalWords()
    }

    /// Whose the long waits between arriving pieces were: the Mac's or the way's.
    func arrivalWords() -> String {
        guard let arrivals = soundStream?.takeDatagramArrivals() else { return "" }
        let sending = "; the Mac sent \(arrivals.sentTogether) pieces back to back, and went at most \(arrivals.longestBetweenSends) ms between two"
        guard let longest = arrivals.longest else { return sending }
        return sending + "; waits over 30 ms as pieces arrived: \(arrivals.long), \(arrivals.fromMac) of them late leaving the Mac; the longest \(longest.milliseconds) ms: its sound reached the Mac's app \(longest.stickLate) ms late, the app sent it \(longest.appLate) ms late, \(longest.wayLate) ms more on the way, \(longest.missing) pieces missing before it"
    }

    /// How the sound came from the network, for the summary line.
    nonisolated static func arrivalWords(pieces: Int, longest: Int, long: Int, seconds: Int) -> String {
        guard pieces > 0, seconds > 0 else { return "" }
        return "; it came in \(pieces / seconds) pieces a second, \(long) waits between pieces over 30 ms, the longest \(longest) ms"
    }

    nonisolated static func bufferWords(_ lab: SoundLab, withoutResends: Bool = false) -> String {
        if lab.buffer == .manual { return "manual \(lab.manualMilliseconds ?? SoundLab.manualStart) ms" }
        let playing = lab.playing(withoutResends: withoutResends)
        return playing.buffer == lab.buffer ? lab.buffer.rawValue : "\(lab.buffer.rawValue), \(playing.milliseconds) ms without resends"
    }

    /// Such as "Sound from the Mac in the last 5 s: ran dry 2 times; 0.10 s of late sound skipped".
    nonisolated static func soundTroubleWords(dryRuns: Int, droppedFrames: Int) -> String {
        var parts: [String] = []
        if dryRuns > 0 { parts.append("ran dry \(dryRuns == 1 ? "once" : "\(dryRuns) times")") }
        if droppedFrames > 0 {
            parts.append(String(format: "%.2f s of late sound skipped", Double(droppedFrames) / SoundStreamFormat.sampleRate))
        }
        return "Sound from the Mac in the last \(RelayedSound.reportSeconds) s: " + parts.joined(separator: "; ")
    }
}
