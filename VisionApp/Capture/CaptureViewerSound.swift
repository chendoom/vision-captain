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
    /// Notes trouble as it happens, and every 30 s a summary with the sound
    /// tests' settings, so they can be compared from the diary afterwards.
    /// How long after Mac Virtual Display closes its own link may still be up,
    /// so a new connection may not take yet and is worth trying again.
    static let desktopLingers = Duration.seconds(75)
    /// How many times one opening of the viewer goes back to datagrams after
    /// the usual way stood in for them: see `relaySound`.
    static let datagramRetries = 2

    /// The sound came in gulps this report: several waits of over 30 ms between
    /// pieces in 5 s, where a healthy stream has none.
    nonisolated static func cameInGulps(_ report: SoundReport) -> Bool {
        report.longGaps >= 8
    }

    /// A sound connection sometimes brings its sound in gulps, two or three a
    /// second, for as long as it's open, and a new one opened a moment later
    /// is clean (two sessions on 20 Nov 2026: the first connection of
    /// each came in gulps; a new one cured it with Mac Virtual Display closed
    /// and didn't with it open). Why isn't known yet. So after a report of
    /// gulps the connection is opened again, up to three times one after the
    /// other; after that less often, and every other time the output too.
    /// Each restart and what it did is noted, which also says what was at fault.
    func judge(_ report: SoundReport) {
        // While Mac Virtual Display shows the Mac's desktop, the sound comes
        // in gulps about twice a second whatever connection carries it: three
        // new ones in a row changed nothing (measured 20 Nov 2026). The waits
        // reach 100 ms and no further, as if the Vision Pro's radio went
        // between the desktop's link and the home network. So nothing is
        // restarted while it shows; it's said once.
        //
        // Once it closes, the connection is started again at once, and again
        // while it's still in gulps. The Mac's recording of 20 Nov 2026 showed
        // why: with the desktop open a third or more of the sound's bytes were
        // sent twice, and the connection stayed in that state for over a
        // minute after the Mac's desktop link had gone, until the sound paused
        // for a moment, when it came good at once. Waiting, as this did for a
        // while, only kept it bad. The Mac's link lasts about half a minute
        // after the desktop closes, so the first tries may not take.
        // The Mac's own link for the desktop is what does it, and it has been
        // found up with the desktop's window closed: either counts.
        let desktop = appForStop?.mac?.visionVirtualDisplayActive == true || appForStop?.mac?.desktopLinkUp == true
        // Sent without resends there is no connection to go bad: gulps are
        // only the radio's, and a restart is a gap for nothing.
        let inDatagrams = soundStream?.isInDatagrams == true
        // A restart is a gap in the sound itself, so the more that have failed,
        // the surer it waits to be and the longer it leaves between them.
        // For a minute after the desktop closed, every report of gulps is worth a try.
        let justClosed = appForStop?.desktopClosedAt.map { $0.duration(to: .now) < Self.desktopLingers } ?? false
        let verdict = soundRestarts.take(
            gulping: Self.cameInGulps(report), longGaps: report.longGaps, desktop: desktop, inDatagrams: inDatagrams,
            allowed: startsSoundAgain, playing: soundFromMac, justClosed: justClosed, now: ContinuousClock.now)
        verdict.notes.forEach { diary?.note($0) }
        // The connection alone three times; then the output too, every other time.
        switch verdict.restart {
        case .connectionAndOutput:
            restartSoundOutput()
        case .connection:
            reopeningStream = true
            soundStream?.close()
        case nil:
            break
        }
    }

    /// What closing and opening the viewer does for the sound, without closing it.
    func restartSoundOutput() {
        guard let app = appForStop else { return }
        soundTask?.cancel()
        soundTask = nil
        soundStream?.close()
        soundStream = nil
        sound.stop()
        soundFromMac = false
        silence = SilenceWatch()
        soundIsSilent = false
        applySoundLab(lab, note: false)
        relaySound(from: app)
    }

    func heard(_ report: SoundReport) {
        outputDelay.withLock { $0 = sound.outputLatency }
        judge(report)
        if radioAway.take(longestGapMilliseconds: report.longestGapMilliseconds, longGaps: report.longGaps) {
            soundBreakingUp = radioAway.isAway
            diary?.note(radioAway.isAway
                ? "The sound is breaking up as when the Vision Pro's radio is busy elsewhere: waits of up to \(report.longestGapMilliseconds) ms, \(report.longGaps) over 30 ms in 5 s"
                : "The sound has settled again")
        }
        let heardBefore = silence.reportsToFirstSound != nil
        if silence.take(receivedFrames: report.receivedFrames, peak: report.peak) {
            soundIsSilent = silence.isSilent
            diary?.note(silence.isSilent
                ? "The Mac is sending silence: sound arrives, none of it louder than \(SilenceWatch.quietLevel) of 32768. Its capture device may not be able to read the console's signal"
                : "The Mac's sound is no longer silent, after about \(silence.endedSilentReports * RelayedSound.reportSeconds) s of silence")
        }
        // How long the stick sent silence before the game's sound, each opening.
        if !heardBefore, let reports = silence.reportsToFirstSound, reports > 1 {
            diary?.note("The game's sound from the Mac came about \((reports - 1) * RelayedSound.reportSeconds) s after its sound began arriving, silent until then")
        }
        if report.dryRuns > 0 || report.droppedFrames > 0 {
            diary?.note(Self.soundTroubleWords(dryRuns: report.dryRuns, droppedFrames: report.droppedFrames) + "; holding \(report.holdingMilliseconds) ms")
        }
        reportStatus?(Self.statusWords(report))
        summary.receivedFrames += report.receivedFrames
        summary.dryRuns += report.dryRuns
        summary.droppedFrames += report.droppedFrames
        summary.caughtUpFrames += report.caughtUpFrames
        summary.bridgedFrames += report.bridgedFrames
        summary.engineReads += report.engineReads
        summary.engineLargestAsk = max(summary.engineLargestAsk, report.engineLargestAsk)
        summary.arrivals += report.arrivals
        summary.longestGapMilliseconds = max(summary.longestGapMilliseconds, report.longestGapMilliseconds)
        summary.longGaps += report.longGaps
        summary.arrivalPriority = report.arrivalPriority
        summary.holdingMilliseconds = report.holdingMilliseconds
        if report.waitingLowMilliseconds >= 0 {
            summary.waitingLowMilliseconds = summary.waitingLowMilliseconds < 0 ? report.waitingLowMilliseconds : min(summary.waitingLowMilliseconds, report.waitingLowMilliseconds)
            summary.waitingHighMilliseconds = max(summary.waitingHighMilliseconds, report.waitingHighMilliseconds)
        }
        summaryReports += 1
        guard summaryReports * RelayedSound.reportSeconds >= 30 else { return }
        if summary.receivedFrames > 0 {
            let seconds = summaryReports * RelayedSound.reportSeconds
            diary?.note("Sound in the last \(seconds) s (buffer \(Self.bufferWords(lab, withoutResends: soundStream?.isInDatagrams == true)), placement \(lab.placement.rawValue)): ran dry \(summary.dryRuns) times, \(String(format: "%.2f", Double(summary.droppedFrames) / SoundStreamFormat.sampleRate)) s skipped, holding \(summary.holdingMilliseconds) ms, \(Self.waitingWords(low: summary.waitingLowMilliseconds, high: summary.waitingHighMilliseconds))\(Self.caughtUpWords(summary.caughtUpFrames, bridged: summary.bridgedFrames))\(Self.askWords(reads: summary.engineReads, largest: summary.engineLargestAsk, seconds: seconds))\(Self.arrivalWords(pieces: summary.arrivals, longest: summary.longestGapMilliseconds, long: summary.longGaps, seconds: seconds))\(stateWords(priority: summary.arrivalPriority))\(datagramWords())")
        }
        summary = SoundReport(receivedFrames: 0, dryRuns: 0, droppedFrames: 0, holdingMilliseconds: 0)
        summaryReports = 0
    }

    /// A test: the sound comes in datagrams from now on, or the usual way
    /// again. The stream is opened afresh the new way.
    func soundWayChanged() {
        guard soundStream != nil else { return }
        reopeningStream = true
        soundStream?.close()
    }

    /// A test: the sound connection sends a little every 20 ms, so the Vision
    /// Pro's Wi-Fi stays awake for the sound.
    func setKeepLinkAwake(_ on: Bool) {
        keepsLinkAwake = on
        soundStream?.keepLinkAwake(on)
        diary?.note("Sound test: keeping the link awake \(on ? "on" : "off")")
    }

    /// A test from the Logs: the sound fades out and in around a gap.
    func setSoftGaps(_ on: Bool) {
        sound.setSoftGaps(on)
        diary?.note("Sound test: soft gaps \(on ? "on" : "off")")
    }

    /// A test from the Logs: late sound played through a little fast, not skipped.
    func setGentleCatchUp(_ on: Bool) {
        sound.setGentleCatchUp(on)
        diary?.note("Sound test: gentle catch-up \(on ? "on" : "off")")
    }

    /// A test from the Logs: the Mac captures in smaller pieces. The app model tells the Mac.
    func noteSmallMacPieces(_ on: Bool) {
        diary?.note("Sound test: smaller pieces from the Mac \(on ? "on" : "off")")
    }

    /// Sets the buffer the sound tests chose, as it is for the way the sound
    /// comes now: Short holds less without resends.
    func applyBuffer() {
        let playing = lab.playing(withoutResends: soundStream?.isInDatagrams == true)
        sound.setBuffer(playing.buffer, manualMilliseconds: playing.milliseconds)
    }

    /// Plays the sound the way the Logs' sound tests say: the buffer, and where
    /// it comes from. Noted in the diary, so results can be told apart.
    func applySoundLab(_ lab: SoundLab, note: Bool) {
        self.lab = lab
        applyBuffer()
        if lab.placement == .speakers {
            startSpeakers()
        } else {
            stopSpeakers()
            sound.place(lab.placement, scene: windowSceneID)
        }
        if note { diary?.note("Sound test: buffer \(Self.bufferWords(lab, withoutResends: soundStream?.isInDatagrams == true)), placement \(lab.placement.rawValue)") }
    }

    /// The picture's two sound sources, made by the view. They play only when
    /// the sound tests choose the speakers.
    func speakersReady(left: Entity, right: Entity) {
        speakerEntities = (left, right)
        if lab.placement == .speakers { startSpeakers() }
    }

    /// Plays the Mac's sound from two sources at the picture's left and right
    /// edges, like a TV's speakers (decided 19 Nov 2026). Without them, or if
    /// visionOS won't make them, the engine plays it.
    func startSpeakers() {
        guard let speakerEntities else { return }
        if speakers.isEmpty {
            do {
                let configuration = AudioGeneratorConfiguration(layoutTag: kAudioChannelLayoutTag_Mono)
                speakers = [
                    try speakerEntities.left.playAudio(configuration: configuration, sound.speakerRender(channel: 0)),
                    try speakerEntities.right.playAudio(configuration: configuration, sound.speakerRender(channel: 1)),
                ]
            } catch {
                diary?.note("visionOS didn't make the picture's speakers, so the sound plays as before: \(error.localizedDescription)")
                return
            }
        } else {
            speakers.forEach { $0.play() }
        }
        sound.useSpeakers()
        diary?.note("Sound from the Mac plays from two speakers at the picture's edges")
    }

    func stopSpeakers() {
        guard !speakers.isEmpty else { return }
        speakers.forEach { $0.stop() }
        sound.useEngine()
    }

    /// The viewer's window, once it's on screen: the window placement uses it.
    func windowScene(_ identifier: String) {
        windowSceneID = identifier
        guard lab.placement != .speakers else { return }
        let placed = sound.place(lab.placement, scene: identifier)
        if lab.placement == .window {
            diary?.note(placed ? "Sound placed at the viewer's window" : "visionOS didn't let the sound be placed at the viewer's window")
        }
    }

    /// The sound picker under the picture. Away from the Vision Pro closes the
    /// Mac's stream at once; back asks for it within a second. The Mac plays it
    /// itself while it's set to the Mac and the viewer is open.
    func setSoundOutput(_ output: CaptureSoundOutput, app: AppModel) {
        guard app.soundOutput != output else { return }
        app.soundOutput = output
        diary?.note("Sound set to play: \(output.rawValue)")
        if output != .visionPro {
            soundStream?.close()
            soundStream = nil
        }
        app.setSoundOnMac(output == .mac && isOpen)
    }

    /// Asks the Mac for the card's sound while the viewer is open, the Mac has a
    /// capture device's sound to send and the sound switch is on, and again a
    /// few seconds after it stops.
    func relaySound(from app: AppModel) {
        guard soundTask == nil else { return }
        sound.onRevived = { [weak self] in
            Task { @MainActor [weak self] in
                self?.diary?.note("The sound output had stopped, as when the Vision Pro is taken off: started again")
            }
        }
        sound.onTone = { [weak self] report in
            Task { @MainActor [weak self] in self?.heardTone(report) }
        }
        sound.onReviveRefused = { [weak self] in
            Task { @MainActor [weak self] in
                self?.diary?.note("The sound output was asked to start again more than \(RestartLimit().most) times in \(Int(RestartLimit().seconds)) s: leaving it for now")
            }
        }
        try? sound.start()
        sound.watchTone(appForStop?.measuringSync == true)
        diary?.note("Sound output: \(sound.outputWords)")
        let sound = sound
        let run = runs.number
        let syncBench = syncBench
        // Asked here and at each report, not for every piece of sound: the
        // question goes to visionOS's sound service and can be slow, and the
        // thread that asks is the one the sound arrives on.
        let outputDelay = outputDelay
        outputDelay.withLock { $0 = sound.outputLatency }
        let markHeard: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.runs.isCurrent(run) else { return }
                self.soundFromMac = true
            }
        }
        soundTask = Task { [weak self] in
            // Tries in a row that brought no sound, such as with no microphone
            // access for Vision Captain on the Mac.
            var quietTries = 0
            // The datagram way brought no sound last time: the next try goes the usual way.
            var datagramsFailed = false
            // Times the usual way, standing in for datagrams, was closed once
            // its sound came, to try datagrams again.
            var datagramRetries = 0
            while !Task.isCancelled {
                // Nothing to ask for, or the switch is off: look again shortly,
                // so turning it on or plugging in a stick starts the sound soon.
                guard app.macHasCaptureSound, app.soundOutput == .visionPro else {
                    if !app.macHasCaptureSound, self?.notedNoMacSound == false {
                        self?.notedNoMacSound = true
                        self?.diary?.note("No sound from the Mac: it isn't connected, has no capture device with sound, or its Vision Captain is too old to send it")
                    }
                    quietTries = 0
                    // The microphone warning is for sound coming here; the Mac says it for its own.
                    if self?.soundWaitsForMicrophone == true { self?.soundWaitsForMicrophone = false }
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                self?.notedNoMacSound = false
                // While the Mac may not use the microphone nothing can come, and
                // a stream that brings nothing sends the next the slower way,
                // which then stays for as long as it plays: on 28 Nov 2026 macOS
                // asked on the Mac for over a minute, and the sound came the
                // slower way after it and broke up every 30 to 50 s. So wait.
                if app.macNeedsMicrophone {
                    if self?.soundWaitsForMicrophone == false {
                        self?.soundWaitsForMicrophone = true
                        self?.diary?.note("The Mac may not use the microphone, so it can't read the capture device's sound: waiting for Allow on the Mac")
                    }
                    quietTries = 0
                    datagramsFailed = false
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if self?.soundWaitsForMicrophone == true {
                    self?.soundWaitsForMicrophone = false
                    self?.diary?.note("The Mac may use the microphone now")
                }
                let ended = AsyncStream<Void>.makeStream()
                let heard = OnceFlag(markHeard)
                let onBytes: @Sendable (Data) -> Void = { pcm in
                        if let bench = syncBench.withLock({ $0 }) {
                            // A frame plays once those waiting ahead of it have.
                            let now = SyncBench.now
                            let waiting = sound.waitingFrames
                            let latency = outputDelay.withLock { $0 }
                            bench.heard(pcm) { frame in
                                (now, now + Double(waiting + frame) / SoundStreamFormat.sampleRate + latency)
                            }
                        }
                        sound.write(pcm)
                        heard.fire()
                }
                let onEnd: @Sendable () -> Void = { ended.continuation.finish() }
                // In datagrams when the test asks for it and the Mac can; the
                // usual way otherwise, or when the datagrams brought nothing last time.
                var stream: SoundStreamReceiver?
                if app.soundWithoutResends, !datagramsFailed {
                    stream = await app.openSoundDatagrams(onBytes: onBytes, onEnd: onEnd)
                    if stream == nil { self?.diary?.note("The Mac's Vision Captain can't send the sound without resends: using the usual way") }
                }
                let standsIn = app.soundWithoutResends && datagramsFailed
                datagramsFailed = false
                if stream == nil { stream = await app.openSoundStream(onBytes: onBytes, onEnd: onEnd) }
                // The viewer closed while the stream was opening: nothing else would close it.
                if Task.isCancelled {
                    stream?.close()
                    return
                }
                if let stream {
                    if !stream.isInDatagrams, self?.notedVoicePort != stream.isOnVoicePort {
                        self?.notedVoicePort = stream.isOnVoicePort
                        self?.diary?.note(stream.isOnVoicePort
                            ? "Sound stream opened on the Mac's sound port, where it's marked as voice"
                            : "Sound stream opened on the Mac's main port, not marked as voice: the Mac gave no sound port, or it gave no sound there")
                    }
                    self?.soundStream = stream
                    self?.applyBuffer()
                    if self?.keepsLinkAwake == true { stream.keepLinkAwake(true) }
                    if stream.isInDatagrams != self?.notedDatagrams {
                        self?.notedDatagrams = stream.isInDatagrams
                        self?.diary?.note(stream.isInDatagrams
                            ? "Sound now comes without resends: each piece sent once, in a datagram"
                            : "Sound comes the usual way, on a connection that resends")
                    }
                    // Standing in for datagrams that brought nothing: once its
                    // sound comes the Mac is plainly sending, so datagrams get
                    // another go. The nothing may have been the Mac, slow to
                    // start, rather than the network. A few times, then it stays.
                    let retried = OSAllocatedUnfairLock(initialState: false)
                    let retry: Task<Void, Never>? = standsIn && !stream.isInDatagrams && datagramRetries < Self.datagramRetries
                        ? Task { @MainActor [weak self] in
                            while !Task.isCancelled, !heard.hasFired {
                                try? await Task.sleep(for: .milliseconds(500))
                            }
                            try? await Task.sleep(for: .seconds(2))
                            guard !Task.isCancelled, let self, self.soundStream === stream else { return }
                            retried.withLock { $0 = true }
                            self.diary?.note("Sound from the Mac comes the usual way, standing in for datagrams that brought nothing: trying datagrams again now it's sending")
                            self.reopeningStream = true
                            stream.close()
                        }
                        : nil
                    for await _ in ended.stream {}
                    retry?.cancel()
                    if retried.withLock({ $0 }) { datagramRetries += 1 }
                    // This task was replaced, as when the sound's output is
                    // started again. What follows belongs to the task that took
                    // over: left to run, it could mark the new stream's sound
                    // as not playing, and restarts would stop being judged.
                    if Task.isCancelled { return }
                    // This stream's own sound, not `soundFromMac`, which lasts
                    // over a reopening. Not the datagrams' fault while the Mac
                    // couldn't read its capture device at all.
                    if stream.isInDatagrams, !heard.hasFired, !app.macNeedsMicrophone { datagramsFailed = true }
                    // Datagrams that stopped coming leave the Mac sending: tell it to stop.
                    stream.close()
                }
                // Closed to be opened again at once: no waiting, and it didn't stop.
                if self?.reopeningStream == true {
                    self?.reopeningStream = false
                    continue
                }
                quietTries = self?.soundFromMac == true ? 0 : quietTries + 1
                if quietTries == 5 {
                    self?.diary?.note("No sound from the Mac yet: Vision Captain on the Mac may not have microphone access")
                }
                self?.soundFromMac = false
                // Soon at first, for sound that's about to start; then less
                // often, since each try is a new connection on both devices.
                try? await Task.sleep(for: .seconds(quietTries <= 5 ? 3 : 10))
            }
        }
    }
}
