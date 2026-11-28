// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import os
import VisionHDMICore

/// What the sound did over the last `RelayedSound.reportSeconds`.
struct SoundReport: Sendable {
    var receivedFrames: Int
    var dryRuns: Int
    var droppedFrames: Int
    /// The buffer's start size then, in milliseconds.
    var holdingMilliseconds: Int
    /// The least and most sound waiting at a read, in milliseconds: the lag the
    /// buffer added. -1 when nothing played.
    var waitingLowMilliseconds = -1
    var waitingHighMilliseconds = -1
    /// Frames played through fast by the gentle catch-up, instead of skipped.
    var caughtUpFrames = 0
    /// Frames gained by playing a little slow over a wait for the next piece.
    var bridgedFrames = 0
    /// How the engine took the sound: its reads, and the most frames in one.
    var engineReads = 0
    var engineLargestAsk = 0
    /// How the sound came from the network: its pieces, the longest wait
    /// between two in milliseconds, and the waits over 30 ms.
    var arrivals = 0
    var longestGapMilliseconds = 0
    var longGaps = 0
    /// The priority of the thread the last piece came on, as the system numbers it.
    var arrivalPriority = 0
    /// The loudest sample that arrived, of 32,768: next to nothing means the Mac is sending silence.
    var peak = 0
}

/// Plays the capture card's sound as the Mac relays it, through its own audio
/// engine or the viewer's two speakers. The buffer stays short by default, so
/// the sound keeps close to the picture: see `SoundLab.Buffer`.
///
/// A stall on the network can leave more waiting than that for good, since
/// sound comes in as fast as it plays. So when the least waiting over two
/// seconds stays above twice the start size, the extra is dropped.
final class RelayedSound: @unchecked Sendable {
    static let reportSeconds = 5

    private let engine = AVAudioEngine()
    /// Room for the steady buffer at its largest, with its drop margin.
    private let ring: SampleRing = {
        let ring = SampleRing(capacityFrames: 120_000)
        // A wait a little longer than the buffer is played over, not heard.
        ring.setBridging(true)
        return ring
    }()
    private var source: AVAudioSourceNode?
    /// The viewer window's scene, for the window placement.
    private var sceneIdentifier: String?
    private var placement = SoundLab.Placement.window
    /// True while the viewer's two speakers play the sound, so the engine doesn't.
    private var bySpeakers = false
    private var isStarted = false
    private var reporter: Task<Void, Never>?
    /// When the last piece came, and the waits between pieces since the last report.
    private let arrivals = OSAllocatedUnfairLock(initialState: (last: 0.0, count: 0, longest: 0.0, long: 0, priority: 0, peak: 0))

    /// Told every `reportSeconds` what the sound did. Set before `start`.
    var onReport: (@Sendable (SoundReport) -> Void)?
    /// Told when the two speakers stop sharing render cycles. Set before `start`.
    var onSpeakersOutOfStep: (@Sendable () -> Void)?
    /// Told, each report while the speakers play, the frames a second they took
    /// and the most asked for at once. Set before `start`.
    var onSpeakerRate: (@Sendable (_ framesPerSecond: Int, _ largestAsk: Int) -> Void)?
    /// Told when the output had stopped taking sound and was started again.
    /// Set before `start`.
    var onRevived: (@Sendable () -> Void)?
    /// Told each time the test video's steady tone has just ended, with what
    /// it sounded like as played. Set before `start`.
    var onTone: (@Sendable (ToneReport) -> Void)?
    /// The watcher on what's played, and what it last found. Fed where the
    /// sound is played, so nothing in it allocates.
    private let tone = OSAllocatedUnfairLock(initialState: (on: false, watch: ToneWatch(), finished: 0, latest: ToneReport?.none))

    /// Listens to the played sound for the test video's steady tone, or stops.
    func watchTone(_ on: Bool) {
        tone.withLock { state in
            state.on = on
            state.watch = ToneWatch()
        }
    }

    /// True while the steady tone is being heard.
    var isHearingTone: Bool { tone.withLock { $0.on && $0.watch.isHearingTone } }

    /// What the output plays to: its channels and rate, as visionOS gives them.
    var outputFormat: SoundFormatFact {
        let session = AVAudioSession.sharedInstance()
        return SoundFormatFact(channels: session.outputNumberOfChannels, sampleRate: session.sampleRate, bits: 0)
    }
    private var watchers: [NSObjectProtocol] = []
    /// Keeps the restarts below from running without end. Main thread only.
    private var restarts = RestartLimit()
    private var saidRefused = false
    /// Told when a restart was refused for coming too soon after others: once
    /// for each run of them. Set before `start`.
    var onReviveRefused: (@Sendable () -> Void)?

    func setBuffer(_ buffer: SoundLab.Buffer, manualMilliseconds: Int) {
        ring.setBuffer(buffer, manualMilliseconds: manualMilliseconds)
    }

    /// What visionOS says its output adds, for the logs: the delay to the
    /// speakers and the size of each render.
    var outputWords: String {
        let session = AVAudioSession.sharedInstance()
        return String(format: "visionOS reports %.0f ms to the speakers, rendering %.1f ms at a time", session.outputLatency * 1_000, session.ioBufferDuration * 1_000)
    }

    /// For the sync test: the frames waiting to play, and the seconds visionOS
    /// says its output adds after that.
    var waitingFrames: Int { ring.waitingFrames }
    var outputLatency: Double { AVAudioSession.sharedInstance().outputLatency }

    /// Late sound is played through a little fast, rather than skipped.
    func setGentleCatchUp(_ on: Bool) {
        ring.setGentleCatchUp(on)
    }

    /// The sound fades out and in around a gap, rather than cutting.
    func setSoftGaps(_ on: Bool) {
        ring.setSoftGaps(on)
    }

    /// Where visionOS puts the engine's sound. False if it refused.
    @discardableResult
    func place(_ placement: SoundLab.Placement, scene: String?) -> Bool {
        self.placement = placement
        sceneIdentifier = scene
        return applyPlacement()
    }

    @discardableResult
    private func applyPlacement() -> Bool {
        let experience: AVAudioSession.HeadTrackedSpatialExperience
        switch placement {
        case .window:
            experience = .headTracked(soundStageSize: .small, anchoringStrategy: sceneIdentifier.map { .scene(identifier: $0) } ?? .automatic)
        case .front:
            experience = .headTracked(soundStageSize: .small, anchoringStrategy: .front)
        case .automatic, .speakers:
            experience = .headTracked(soundStageSize: .automatic, anchoringStrategy: .automatic)
        }
        do {
            try AVAudioSession.sharedInstance().setIntendedSpatialExperience(experience)
            return true
        } catch {
            return false
        }
    }

    /// The render block for one of the picture's speakers: channel 0 left, 1 right.
    func speakerRender(channel: Int) -> AVAudioSourceNodeRenderBlock {
        let ring = ring
        let tone = tone
        return { isSilence, timestamp, frameCount, outputData in
            guard let output = UnsafeMutableAudioBufferListPointer(outputData).first?.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            // Both speakers render each cycle at the same time, which pairs their halves.
            let time = timestamp.pointee.mFlags.contains(.sampleTimeValid) ? timestamp.pointee.mSampleTime : Double(timestamp.pointee.mHostTime)
            ring.read(channel: channel, sampleTime: time, into: output, frames: Int(frameCount))
            // The sync test's steady tone, heard as the left speaker plays it,
            // so rounds are counted in this placement too (21 Nov 2026).
            if channel == 0 {
                tone.withLockUnchecked { state in
                    guard state.on else { return }
                    if let report = state.watch.feed(UnsafeBufferPointer(start: output, count: Int(frameCount))) {
                        state.latest = report
                        state.finished += 1
                    }
                }
            }
            // A little louder, to match the sound from the window. RealityKit
            // only turns a source down, so the lift is here, and the loudest
            // peaks are eased under full level, not cut off square.
            for frame in 0..<Int(frameCount) {
                let lifted = output[frame] * Self.speakerLift
                let size = abs(lifted)
                output[frame] = size <= 0.8 ? lifted : (lifted < 0 ? -1 : 1) * (0.8 + 0.2 * tanh((size - 0.8) / 0.2))
            }
            isSilence.pointee = false
            return noErr
        }
    }

    /// How much louder the picture's two speakers play than they're handed:
    /// 3.5 dB. With no falling away with distance they were still slightly
    /// quieter than the window (by ear, 21 Nov 2026), and at 2 dB still a bit
    /// lower (22 Nov). Set by ear, not measured.
    static let speakerLift: Float = 1.5

    /// The picture's speakers play from now on: the engine's own output stops.
    func useSpeakers() {
        bySpeakers = true
        stopEngine()
    }

    /// The engine plays again, after the speakers.
    func useEngine() {
        guard bySpeakers else { return }
        bySpeakers = false
        if isStarted { try? startEngine() }
    }

    /// Starts the output. Bytes from `write` play as they come.
    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        applyPlacement()
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        isStarted = true
        startReporter()
        if !bySpeakers { try startEngine() }
        watchOutput()
    }

    /// visionOS stops the app's output when the Vision Pro is taken off, or
    /// when something else takes the sound, and doesn't start it again by
    /// itself: sound kept arriving and none played (20 Nov 2026). So it's
    /// started again when visionOS says the interruption is over or the
    /// output changed, and the reporter does the same if sound arrives for
    /// five seconds and none is taken.
    private func watchOutput() {
        guard watchers.isEmpty else { return }
        let centre = NotificationCenter.default
        // Only this engine's own change: another player's engine in the app
        // changing is nothing to restart for.
        let names: [(Notification.Name, AnyObject?)] = [
            (AVAudioSession.interruptionNotification, nil),
            (AVAudioSession.mediaServicesWereResetNotification, nil),
            (.AVAudioEngineConfigurationChange, engine),
        ]
        watchers = names.map { name, object in
            centre.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                // The start of an interruption is nothing to act on.
                if name == AVAudioSession.interruptionNotification,
                   let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   AVAudioSession.InterruptionType(rawValue: raw) == .began { return }
                self?.revive()
            }
        }
    }

    /// On the main thread: starts the output again after visionOS stopped it.
    /// Starting it can itself bring a change of configuration, which asks for
    /// another start, so only a few are made close together: see `RestartLimit`.
    private func revive() {
        guard isStarted, !bySpeakers else { return }
        guard restarts.allows(now: SyncBench.now) else {
            if !saidRefused {
                saidRefused = true
                onReviveRefused?()
            }
            return
        }
        saidRefused = false
        stopEngine()
        ring.clear()
        try? AVAudioSession.sharedInstance().setActive(true)
        applyPlacement()
        try? startEngine()
        onRevived?()
    }

    private func startEngine() throws {
        guard source == nil,
              let format = AVAudioFormat(standardFormatWithSampleRate: SoundStreamFormat.sampleRate, channels: AVAudioChannelCount(SoundStreamFormat.channels)) else { return }
        let ring = ring
        let tone = tone
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            let left = buffers.count > 0 ? buffers[0].mData?.assumingMemoryBound(to: Float.self) : nil
            ring.read(
                left: left,
                right: buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil,
                frames: Int(frameCount)
            )
            // The sync test's steady tone, heard as it's played.
            if let left {
                tone.withLockUnchecked { state in
                    guard state.on else { return }
                    if let report = state.watch.feed(UnsafeBufferPointer(start: left, count: Int(frameCount))) {
                        state.latest = report
                        state.finished += 1
                    }
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.start()
        self.source = source
    }

    private func stopEngine() {
        engine.stop()
        if let source { engine.detach(source) }
        source = nil
    }

    private func startReporter() {
        reporter?.cancel()
        let ring = ring
        let arrivals = arrivals
        let tone = tone
        let onTone = onTone
        var tonesTold = tone.withLock { $0.finished }
        let onReport = onReport
        let onSpeakersOutOfStep = onSpeakersOutOfStep
        let onSpeakerRate = onSpeakerRate
        reporter = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.reportSeconds))
                let counts = ring.takeCounts()
                let asks = ring.takeEngineCounts()
                let heard = tone.withLock { ($0.finished, $0.latest) }
                if heard.0 != tonesTold, let report = heard.1 {
                    tonesTold = heard.0
                    onTone?(report)
                }
                // Sound came and the output took none of it: it has stopped.
                if counts.received > 0, asks.reads == 0 {
                    await MainActor.run { [weak self] in self?.revive() }
                }
                let came = arrivals.withLock { state in
                    defer {
                        state.count = 0
                        state.longest = 0
                        state.long = 0
                        state.peak = 0
                    }
                    return (count: state.count, longest: Int(state.longest * 1_000), long: state.long, priority: state.priority, peak: state.peak)
                }
                #if DEBUG
                print("relayed-sound 5s: received \(counts.received) frames, dry \(counts.dry), dropped \(counts.dropped), lowest \(counts.lowest), highest \(counts.highest) frames, holding \(counts.holding.milliseconds) ms, io \(AVAudioSession.sharedInstance().ioBufferDuration)")
                #endif
                onReport?(SoundReport(receivedFrames: counts.received, dryRuns: counts.dry, droppedFrames: counts.dropped, holdingMilliseconds: counts.holding.milliseconds,
                    waitingLowMilliseconds: counts.lowest < 0 ? -1 : counts.lowest * 1_000 / Int(SoundStreamFormat.sampleRate),
                    waitingHighMilliseconds: counts.lowest < 0 ? -1 : counts.highest * 1_000 / Int(SoundStreamFormat.sampleRate),
                    caughtUpFrames: counts.caughtUp,
                    bridgedFrames: counts.bridged,
                    engineReads: asks.reads,
                    engineLargestAsk: asks.largestAsk,
                    arrivals: came.count,
                    longestGapMilliseconds: came.longest,
                    longGaps: came.long,
                    arrivalPriority: came.priority,
                    peak: came.peak
                ))
                // Each speaker pulling its own frames would play at double speed.
                let speakers = ring.takeSpeakerCounts()
                if speakers.reads > 20, speakers.pulls * 4 > speakers.reads * 3 { onSpeakersOutOfStep?() }
                if speakers.reads > 0 { onSpeakerRate?(speakers.frames / Self.reportSeconds, speakers.largestAsk) }
            }
        }
    }

    /// PCM from the Mac, in `SoundStreamFormat`.
    func write(_ pcm: Data) {
        let now = SyncBench.now
        // The loudest sample in the piece: a few hundred samples, so cheap to look at them all.
        let peak = pcm.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            var most = 0
            var offset = 0
            while offset + 1 < raw.count {
                most = max(most, abs(Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)))))
                offset += 2
            }
            return most
        }
        arrivals.withLock { state in
            state.peak = max(state.peak, peak)
            if state.last > 0 {
                let gap = now - state.last
                state.longest = max(state.longest, gap)
                if gap > 0.03 { state.long += 1 }
            }
            state.last = now
            state.count += 1
            state.priority = Int(qos_class_self().rawValue)
        }
        ring.write(pcm)
    }

    func stop() {
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        reporter?.cancel()
        stopEngine()
        ring.clear()
        isStarted = false
        // The window may be closing: nothing else should be tied to it.
        sceneIdentifier = nil
        placement = .automatic
        applyPlacement()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Runs its action the first time it fires, from any thread.
final class OnceFlag: Sendable {
    private let fired = OSAllocatedUnfairLock(initialState: false)
    private let action: @Sendable () -> Void

    init(_ action: @escaping @Sendable () -> Void) {
        self.action = action
    }

    func fire() {
        let first = fired.withLock { fired in
            defer { fired = true }
            return !fired
        }
        if first { action() }
    }

    var hasFired: Bool { fired.withLock { $0 } }
}
