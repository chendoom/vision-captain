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
    /// A test from the Logs: times the sync test video's flashes and the steps in its tone as
    /// they come, and notes the last 10 beats every 10 seconds.
    func setMeasuringSync(_ on: Bool, bench: SyncBench) {
        syncNotes?.cancel()
        syncNotes = nil
        guard isOpen || on == false else { return }
        bench.clear()
        sound.watchTone(on)
        syncBench.withLock { $0 = on ? bench : nil }
        pipe.setSyncBench(on ? bench : nil)
        diary?.note(on ? "Sync test on: play the sync test video on the console" : "Sync test off")
        guard on else { return }
        syncNotes = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                self.diary?.note(Self.syncWords(bench, mac: self.appForStop?.mac?.syncAtMac, stats: self.appForStop?.mac?.soundStats))
                // Each beat by itself, as the graph draws them: the shape shows
                // what a middle and a range hide, such as the flash landing a
                // frame late for a few beats (the "hills" of 20 Nov 2026).
                let delays = self.pipe.takeFlashDelays()
                if !delays.isEmpty { self.diary?.note("Sync flashes, ms from the card's stamp to here: " + delays.map(String.init).joined(separator: " ")) }
                let last = Array(bench.points.suffix(11))
                let beats = last.suffix(10).map { String(Int($0.arrived.rounded())) }
                if !beats.isEmpty { self.diary?.note("Sync beats, arriving, ms after the picture: " + beats.joined(separator: " ")) }
                // Which of the two moved when a reading did: how far each flash
                // and each step came from a beat after the one before it.
                if last.count > 1 {
                    let beat = SyncPattern.periodSeconds
                    let off: (Double, Double) -> String = { now, before in
                        let apart = now - before
                        return String(Int(((apart - (apart / beat).rounded() * beat) * 1_000).rounded()))
                    }
                    let flashes = zip(last.dropFirst(), last).map { off($0.at, $1.at) }
                    let steps = zip(last.dropFirst(), last).map { off($0.at + $0.arrived / 1_000, $1.at + $1.arrived / 1_000) }
                    self.diary?.note("Sync beats, ms off a beat since the one before: flashes " + flashes.joined(separator: " ") + "; steps " + steps.joined(separator: " "))
                }
            }
        }
    }

    /// The test video's tone has just ended: that's a round. The sync
    /// from its steps and the breaks in it go in the logs and the panel.
    func heardTone(_ report: ToneReport) {
        guard let app = appForStop, app.measuringSync else { return }
        // The beats of the tone that just ended.
        let played = app.syncBench.reading(last: SyncPattern.toneSeconds).played
        let round = SyncRound(id: (app.syncRounds.last?.id ?? 0) + 1, played: played, tone: report, inDatagrams: soundStream?.isInDatagrams == true)
        app.syncRounds.append(round)
        if app.syncRounds.count > 20 { app.syncRounds.removeFirst(app.syncRounds.count - 20) }
        diary?.note("Sync test, round \(round.id): played, \(played?.words ?? "no beats heard"); \(report.words); \(round.inDatagrams ? "sent without resends" : "sent the usual way"), buffer \(Self.bufferWords(lab, withoutResends: soundStream?.isInDatagrams == true)), Mac's desktop link \(app.mac?.desktopLinkUp == true ? "up" : app.mac?.desktopLinkUp == false ? "down" : "not known")")
    }

    /// The sync test's line for the diary.
    nonisolated static func syncWords(_ bench: SyncBench, mac: SyncReading?, stats: MacSoundStats? = nil) -> String {
        if bench.cantReadPicture { return "Sync test: this picture's pixel format can't be measured" }
        let reading = bench.reading(last: 10)
        guard let arrived = reading.arrived else {
            return "Sync test: no beats in the last 10 s. It needs the test video's flashes in the picture and its tone in the sound from the Mac"
        }
        var words = "Sync test: arriving here, \(arrived.words)"
        if let played = reading.played { words += "; played here, \(played.words)" }
        if let mac { words += "; at the Mac, \(mac.words)" }
        if let stats { words += "; the Mac's processor \(stats.processorPercent)% busy, \(stats.droppedPercent)% of its sound dropped" }
        return words
    }
}
