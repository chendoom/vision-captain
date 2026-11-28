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

// Vision Captain's own capture viewer: the picture from a capture card plugged
// into the Developer Strap, as in Apple's "Displaying video from connected
// devices". Since visionOS 26 this needs only camera access. Frames go straight
// from the card to an AVSampleBufferDisplayLayer, marked to show at once, for the
// least lag. visionOS 27.0.1 gives apps no sound from the card (only the headset's
// own microphone showed as an input, 18 Nov 2026), so the sound comes from the
// Mac when it has a capture device on the card's HDMI out (`RelayedSound`), and
// otherwise goes to headphones in the controller. The sound switch under the
// picture shows only while the Mac has that sound to send, and starts on.

@MainActor
@Observable
final class CaptureViewerModel {
    enum State: Equatable {
        case starting
        case noAccess
        case noCard
        case showing(card: String)
    }

    private(set) var state = State.starting
    /// Remote Play, when this viewer plays the PS5 itself rather than showing
    /// a capture card. The picture then comes decoded from the session into
    /// the same pipe, so Curved, 3D and Smooth work on it too; the sound
    /// comes with the stream, not from the Mac.
    private(set) var remotePlay: RemotePlayCenter?
    private var remoteDecoder: RemotePlayDecoder?
    private var remoteConsole: RemotePlayConsole?
    var isRemotePlay: Bool { remotePlay != nil }
    /// Whether the Mac is sending the card's sound. The Mac's picture hears of it.
    var soundFromMac = false {
        didSet {
            guard soundFromMac != oldValue else { return }
            reportSound?(soundFromMac)
            diary?.note(soundFromMac ? "Sound from the Mac playing" : "Sound from the Mac stopped")
        }
    }
    private var reportSound: ((Bool) -> Void)?

    /// What is going wrong right now, red first: the sound breaking up, and
    /// while it plays a PS5 itself, the network dropping or lag. Never what
    /// the main window's picture shows yellow: that is for before playing.
    func warnings(_ catalogue: Catalogue) -> [ViewerWarning] {
        var now = remotePlay?.liveWarnings ?? []
        if soundBreakingUp {
            now.append(ViewerWarning(id: "sound.breaking", title: catalogue.text(.captureViewerSoundBreakingTitle), detail: catalogue.text(.captureViewerSoundBreakingDetail), isRed: false))
        }
        if soundWaitsForMicrophone {
            now.append(ViewerWarning(id: "sound.microphone", title: catalogue.text(.captureViewerSoundMicrophoneTitle), detail: catalogue.text(.captureViewerSoundMicrophoneDetail), isRed: false))
        }
        if soundIsSilent, soundFromMac {
            now.append(ViewerWarning(id: "sound.silent", title: catalogue.text(.captureViewerSoundSilentTitle), detail: catalogue.text(.captureViewerSoundSilentDetail), isRed: false))
        }
        return viewerWarnings(now: now)
    }
    /// The sizes the card offers here, smallest first, one per height.
    private(set) var sizes: [CapturePictureSize] = []
    private(set) var size: CapturePictureSize?
    /// Smooth motion: frames made between a 30 fps game's real ones. Off at each opening.
    private(set) var smooth = false
    /// The size chosen before Smooth motion moved the picture down to 1080p, to go back to.
    private var sizeBeforeSmooth: CapturePictureSize?
    /// The largest picture Smooth motion takes: Apple's interpolation stops at 1080p.
    static let smoothMostHeight: Int32 = 1080
    /// The picture on a curved screen, drawn by RealityKit. As it was last
    /// left: see `restoreLook`.
    private(set) var curved = false
    /// How much Curved bends, in radians, from its slider. Kept between
    /// openings, like Curved.
    var curve = Double(PictureScreen.startingCurve) {
        didSet { screen?.setCurve(Float(curve)) }
    }
    /// The RealityKit picture, for Curved and 3D. Nil only with no Metal.
    let screen = PictureScreen()
    /// The newest frame on its way from the capture queue to the screen.
    private let newestFrame = NewestSlot<FrameBox>()
    /// How long frames for the curved or 3D screen waited for the main thread, since last read.
    private var hopWaits = (count: 0, total: 0.0, longest: 0.0)
    /// Frames let go for a newer one, since last read by `takeScreenWords`.
    private let skippedForWords = OSAllocatedUnfairLock(initialState: 0)

    /// The curved or 3D screen's timings since the last call, for the log:
    /// what a frame waits for and takes on the way to RealityKit, which the
    /// flat picture's display layer doesn't.
    func takeScreenWords() -> String {
        defer { hopWaits = (0, 0, 0) }
        let drawn = screen?.takeDrawTimes() ?? (count: 0, average: 0, longest: 0)
        let skipped = skippedForWords.withLock { count in
            defer { count = 0 }
            return count
        }
        guard hopWaits.count > 0 else { return "" }
        return String(
            format: ", %d drawn (%d let go), waited for the main thread %.1f ms on average and %.0f at most, drawn in %.1f ms on average and %.0f at most",
            hopWaits.count, skipped, hopWaits.total / Double(hopWaits.count), hopWaits.longest, drawn.average, drawn.longest)
    }
    /// Frames let go for a newer one since the last note in the logs.
    private let skippedFrames = OSAllocatedUnfairLock(initialState: 0)
    private var skippedSince = ContinuousClock.now
    /// Which port the last sound stream opened on, so the logs say it once.
    var notedVoicePort: Bool?
    /// True while the RealityKit screen shows the picture instead of the display layer.
    var drawsOwnScreen: Bool { curved || threeD }
    /// 3D: the picture's screen in relief from a depth guess. Off at each opening.
    private(set) var threeD = false
    /// How far 3D stands out, 0.1 to 1. At 1 the nearest part stands out by
    /// `mostRelief` of the screen's width.
    var strength = 0.5 {
        didSet { if let lastDepth { screen?.setRelief(lastDepth, standsOut: Float(strength) * Self.mostRelief) } }
    }
    static let mostRelief: Float = 0.08
    private var lastDepth: [Float]?
    private let depth = DepthEstimator(columns: PictureScreen.columns, rows: PictureScreen.rows)
    /// Whether this build has the depth model, so 3D can be offered.
    let canShow3D = DepthEstimator.isInTheApp

    let layer = AVSampleBufferDisplayLayer()
    let pipe: CapturePipe
    private var watchers: [Task<Void, Never>] = []
    /// Told whether a picture is coming from the card.
    private var reportSignal: ((Bool) -> Void)?
    let sound = RelayedSound()
    var soundStream: SoundStreamReceiver?
    var soundTask: Task<Void, Never>?
    /// Goes up at each start and stop, so a start still waiting when the viewer
    /// closes can tell, and starts nothing after it.
    var runs = Generation()
    /// Where what happens is written, for a tester to share. Set at `start`.
    var diary: ViewerDiary?
    /// The card last written in the diary, so a repeated look isn't written twice.
    private var cardNotes = CardNotes()
    var notedNoMacSound = false
    /// The viewer window's scene, kept for the sound each time it starts.
    var windowSceneID: String?
    /// The picture's two speakers' sources, once the view has made them, and
    /// their players, made the first time the speakers are chosen.
    var speakerEntities: (left: Entity, right: Entity)?
    var speakers: [AudioGeneratorController] = []
    /// How the sound plays, from the Logs' sound tests. See `SoundLab`.
    var lab = SoundLab()
    /// The sound is breaking up the way AirDrop and AirPlay cause it: the
    /// menu's mark says so while it lasts.
    var soundBreakingUp = false
    var radioAway = RadioAwayWatch()
    /// The Mac is sending nothing but silence: see `SilenceWatch`.
    var soundIsSilent = false
    var silence = SilenceWatch()
    /// The Mac may not use the microphone, so no sound can come: see `relaySound`.
    var soundWaitsForMicrophone = false
    /// The last 30 s of reports, for the diary's summary line.
    var summary = SoundReport(receivedFrames: 0, dryRuns: 0, droppedFrames: 0, holdingMilliseconds: 0)
    var summaryReports = 0
    /// Told each report, for the Logs' live line.
    var reportStatus: ((String) -> Void)?
    private var latestSignal = false
    private var notedSignal: Bool?
    /// The sync test's bench while it measures, for the sound's network thread.
    let syncBench = OSAllocatedUnfairLock<SyncBench?>(initialState: nil)
    var syncNotes: Task<Void, Never>?
    var keepsLinkAwake = false
    /// Which way the last sound stream came, so the logs say it once.
    var notedDatagrams: Bool?
    /// What visionOS says its output adds, in seconds, for the sync test.
    let outputDelay = OSAllocatedUnfairLock(initialState: 0.0)
    /// Starting the sound again when it comes in gulps. See `judge`.
    var startsSoundAgain = true
    /// When it is started again, and how much of it. See `judge`.
    var soundRestarts = SoundRestarts()
    /// The stream is being closed to open a new one at once, not because it ended.
    var reopeningStream = false

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        pipe = CapturePipe(renderer: layer.sampleBufferRenderer)
        pipe.onSignal = { [weak self] signal in
            #if DEBUG
            print("capture-signal:", signal)
            #endif
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reportSignal?(signal)
                self.latestSignal = signal
                // A dark scene can read as black for a moment: only black that
                // lasts goes in the diary, so it doesn't fill with flickers.
                if !signal { try? await Task.sleep(for: .seconds(3)) }
                if self.latestSignal == signal { self.noteSignal(signal) }
            }
        }
        pipe.onNote = { [weak self] words in
            Task { @MainActor [weak self] in self?.diary?.note(words) }
        }
        // Only the newest frame waits for the main actor, with one hop under way
        // at a time: when it's busy, older frames are let go rather than queued,
        // which would show them late and hold the card's buffers.
        let newest = newestFrame
        let skipped = skippedFrames
        let skippedForWords = skippedForWords
        pipe.screenFrames = { [weak self] frame in
            let hopNeeded = newest.put(frame)
            guard hopNeeded else {
                skipped.withLock { $0 += 1 }
                skippedForWords.withLock { $0 += 1 }
                return
            }
            let asked = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor [weak self] in
                let frame = newest.take()
                guard let self, let frame else { return }
                // How long the frame waited for the main thread, for finding lag.
                let waited = Double(DispatchTime.now().uptimeNanoseconds - asked) / 1_000_000
                hopWaits.count += 1
                hopWaits.total += waited
                hopWaits.longest = max(hopWaits.longest, waited)
                showOnScreen(frame)
            }
        }
        depth.onDepth = { [weak self] grid in
            Task { @MainActor [weak self] in
                guard let self, self.threeD else { return }
                self.lastDepth = grid
                self.screen?.setRelief(grid, standsOut: Float(self.strength) * Self.mostRelief)
            }
        }
        depth.onNote = { [weak self] words in
            Task { @MainActor [weak self] in self?.diary?.note(words) }
        }
        sound.onSpeakersOutOfStep = { [weak self] in
            Task { @MainActor [weak self] in self?.diary?.note("The picture's two speakers aren't rendering together, so the sound may play too fast") }
        }
        sound.onSpeakerRate = { [weak self] framesPerSecond, largestAsk in
            Task { @MainActor [weak self] in
                self?.diary?.note("The picture's speakers took \(framesPerSecond) frames a second, at most \(largestAsk) at a time; the Mac sends 48000")
            }
        }
        sound.onReport = { [weak self] report in
            Task { @MainActor [weak self] in self?.heard(report) }
        }
    }

    private func noteSignal(_ signal: Bool) {
        // The sync test's video is black between its flashes: not a lost signal.
        guard syncNotes == nil else { return }
        guard notedSignal != signal else { return }
        notedSignal = signal
        diary?.note(signal ? "Picture coming through" : "The picture went black: no signal from the console, or HDCP is on")
    }

    func start(app: AppModel) async {
        let run = runs.advance()
        appForStop = app
        reportSignal = { [weak app] signal in app?.setCaptureSignal(signal) }
        reportSound = { [weak app] playing in app?.setSoundFromMac(playing) }
        diary = app.diary
        cardNotes = CardNotes()
        notedSignal = nil
        restoredLook = false
        app.diary.note("Viewer opened")
        if let console = RemotePlayCenter.shared.takePendingPlay() {
            startRemotePlay(console, app: app)
            return
        }
        #if DEBUG
        if DebugLaunch.current.sampleRemotePlay {
            remotePlay = RemotePlayCenter.shared
            isOpen = true
            state = .showing(card: "PS5")
            if DebugLaunch.current.samplePicture?.contains("curved") == true { setCurved(true) }
            return
        }
        // Colour bars with no card or camera, to see the RealityKit picture in the simulator.
        if let mode = DebugLaunch.current.samplePicture {
            state = .showing(card: DebugLaunch.current.samplePlaying ? "Elgato 4K X" : "Sample picture")
            if DebugLaunch.current.samplePlaying {
                // The sizes the Elgato 4K X gave on 22 Nov 2026, so the menu is whole.
                sizes = [(1280, 720), (1920, 1080), (2560, 1440), (3840, 2160)].map { CapturePictureSize(width: $0.0, height: $0.1, framesPerSecond: 60) }
                size = sizes[2]
            }
            setCurved(mode.contains("curved"))
            if mode.contains("3d") { await setThreeD(true) }
            if let bars = DebugLaunch.current.samplePictureFile.flatMap(Self.picture(fromFile:)) ?? Self.colourBars() {
                pipe.setOwnScreen(true)
                // Again and again, as a card would, so the screen has it once it's up.
                Task { [weak self] in
                    while let self, self.runs.isCurrent(run) {
                        self.showOnScreen(FrameBox(bars))
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
            }
            return
        }
        #endif
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        // The viewer closed while the question was up.
        guard runs.isCurrent(run) else { return }
        guard allowed else {
            state = .noAccess
            app.diary.note("Camera access is off for Vision Captain in Settings, so the viewer can't show the card")
            return
        }
        watchForCards()
        await showFirstCard()
        guard runs.isCurrent(run) else { return }
        isOpen = true
        app.setSoundOnMac(app.soundOutput == .mac)
        reportStatus = { [weak app] words in app?.soundLabStatus = words }
        applySoundLab(app.soundLab, note: app.soundLab != SoundLab())
        if app.softGaps { setSoftGaps(true) }
        if app.gentleCatchUp { setGentleCatchUp(true) }
        if app.keepLinkAwake { setKeepLinkAwake(true) }
        startsSoundAgain = app.soundStartsAgain
        soundRestarts.reset()
        if app.smallMacPieces { diary?.note("Sound test: smaller pieces from the Mac on") }
        if app.steadyDepth { setSteadyDepth(true) }
        if app.measuringSync { setMeasuringSync(true, bench: app.syncBench) }
        relaySound(from: app)
    }

    /// A test from the Logs: 3D's depth averaged and its range held steadier.
    func setSteadyDepth(_ on: Bool) {
        depth.setSteady(on)
        diary?.note("3D test: steadier depth \(on ? "on" : "off")")
    }

    /// Plays a PS5 over Remote Play in place of a card: no camera, no card
    /// watching, no sound from the Mac.
    private func startRemotePlay(_ console: RemotePlayConsole, app: AppModel) {
        let center = RemotePlayCenter.shared
        remotePlay = center
        remoteConsole = console
        center.use()
        reportSignal = nil
        reportSound = nil
        sizes = []
        size = nil
        isOpen = true
        state = .showing(card: console.name)
        if app.steadyDepth { setSteadyDepth(true) }
        Task { await restoreLook(app: app) }
        // The layer keeps the host clock's time, so frames from the network
        // can be given the moment to show. A card's frames, marked to show at
        // once, take no notice of it.
        var timebase: CMTimebase?
        if CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase) == noErr, let timebase {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(timebase, rate: 1)
            layer.controlTimebase = timebase
            pipe.setFramesASecond(center.settings.smoothFrames ? 60 : 30)
            pipe.setLead(center.settings.pictureLead)
            let pipe = pipe
            center.applyPictureLead = { pipe.setLead($0) }
        }
        diary?.note("Remote Play: connecting to \(console.name)")
        playRemote()
    }

    /// Connects, or connects again after the session ended.
    func playRemote() {
        guard let center = remotePlay, let console = remoteConsole, center.playingConsole == nil else { return }
        remoteDecoder?.reset()
        let pipe = pipe
        let decoder = RemotePlayDecoder { decoded in pipe.take(decoded) }
        remoteDecoder = decoder
        center.readPlayer = { [weak self] in
            let counts = decoder.takeCounts()
            let mode = self.map { $0.drawsOwnScreen ? "own screen" : "layer" } ?? "closed"
            return "\(counts.decoded) decoded, \(counts.failed) failed, \(pipe.takeShown()) shown, \(mode)\(self?.takeScreenWords() ?? "")"
        }
        center.play(console) { decoder.decode($0) }
    }

    func stop() {
        runs.advance()
        isOpen = false
        if let center = remotePlay {
            center.stop()
            center.release()
            remoteDecoder?.reset()
            remoteDecoder = nil
            remoteConsole = nil
            remotePlay = nil
            pipe.setFramesASecond(0)
            center.applyPictureLead = nil
            layer.controlTimebase = nil
        }
        appForStop?.setSoundOnMac(false)
        smooth = false
        sizeBeforeSmooth = nil
        curved = false
        screen?.setCurved(false)
        curve = Double(PictureScreen.startingCurve)
        threeD = false
        lastDepth = nil
        depth.stop()
        screen?.setRelief(nil, standsOut: 0)
        pipe.setOwnScreen(false)
        newestFrame.clear()
        skippedFrames.withLock { $0 = 0 }
        notedVoicePort = nil
        syncNotes?.cancel()
        syncNotes = nil
        syncBench.withLock { $0 = nil }
        pipe.setSyncBench(nil)
        watchers.forEach { $0.cancel() }
        watchers = []
        pipe.stop()
        reportSignal?(false)
        soundTask?.cancel()
        soundTask = nil
        soundStream?.close()
        soundStream = nil
        sound.stop()
        soundFromMac = false
        soundWaitsForMicrophone = false
        diary?.note("Viewer closed")
    }

    /// True between `start` and `stop`.
    var isOpen = false
    /// True from `start` until `stop`.
    var isRunning: Bool { isOpen }

    /// Leaves the PS5 without closing the viewer, as when the Vision Pro has
    /// been off the person's head for a while. Play again brings it back.
    func leaveRemotePlay() {
        guard let center = remotePlay, center.playingConsole != nil else { return }
        diary?.note("Remote Play: stopped, as the viewer has been out of sight for a while")
        center.stop()
    }
    /// Told at `stop` that the Mac should no longer play the sound.
    weak var appForStop: AppModel?

    /// Turns Smooth motion on or off. On, a picture above 1080p moves down to
    /// 1080p, and back when it's turned off (decided 19 Nov 2026).
    func setSmooth(_ on: Bool) async {
        guard on != smooth else { return }
        if on, threeD {
            await setThreeD(false)
            diary?.note("3D off, as Smooth motion is on: the two take turns")
        }
        smooth = on
        if on {
            if let size, size.height > Self.smoothMostHeight,
               let largest = sizes.last(where: { $0.height <= Self.smoothMostHeight }) {
                sizeBeforeSmooth = size
                await choose(largest)
            }
            pipe.setSmoothing(true)
            diary?.note("Smooth motion on: a frame made between each pair of a 30 fps game's frames, up to 1080p")
        } else {
            pipe.setSmoothing(false)
            diary?.note("Smooth motion off")
            if let before = sizeBeforeSmooth {
                sizeBeforeSmooth = nil
                await choose(before)
            }
        }
        rememberLook()
    }

    /// A frame for the RealityKit screen, and for 3D's depth guess while it's on.
    private func showOnScreen(_ frame: FrameBox) {
        screen?.show(frame.buffer)
        if threeD { depth.offer(frame) }
        let now = ContinuousClock.now
        if skippedSince.duration(to: now) >= .seconds(10) {
            skippedSince = now
            let count = skippedFrames.withLock { count in
                defer { count = 0 }
                return count
            }
            if count > 0 { diary?.note("In the last 10 s: \(count) \(count == 1 ? "frame" : "frames") not drawn on the curved or 3D screen, as the app was busy with the one before") }
        }
    }

    /// 3D on or off. It takes turns with Smooth motion: both at once were too
    /// slow at 1080p on the headset (19 Nov 2026), so turning one on turns the
    /// other off.
    func setThreeD(_ on: Bool) async {
        guard on != threeD, screen != nil else { return }
        if on, smooth {
            await setSmooth(false)
            diary?.note("Smooth motion off, as 3D is on: the two take turns")
        }
        threeD = on
        pipe.setOwnScreen(drawsOwnScreen)
        if on {
            depth.start()
            diary?.note("3D on, at strength \(strengthPercent)%")
        } else {
            depth.stop()
            lastDepth = nil
            screen?.setRelief(nil, standsOut: 0)
            diary?.note("3D off")
        }
        rememberLook()
    }

    /// Notes the Curve slider's setting once a drag ends.
    func noteCurve() {
        diary?.note("Curve set to \(curveDegrees)°")
        rememberLook()
    }

    // MARK: Keeping the picture and screen settings

    /// True while the saved settings are being put back, so putting them
    /// back isn't itself saved half done.
    private var restoringLook = false
    private var restoredLook = false

    /// Saves how the picture and screen are set now, for the next opening.
    private func rememberLook() {
        guard isOpen, !restoringLook, let app = appForStop else { return }
        var look = app.viewerLook
        look.curved = curved
        look.curve = curve
        look.threeD = threeD
        look.strength = strength
        look.smooth = smooth
        // Smooth motion moves a large picture down; what was chosen is what's kept.
        if let chosen = sizeBeforeSmooth ?? size { look.sizeID = chosen.id }
        app.viewerLook = look
    }

    /// Puts the picture and screen back as they were last left, once at
    /// each opening, when there is a picture to show (decided 26 Nov 2026:
    /// the curve was forgotten each time).
    private func restoreLook(app: AppModel) async {
        guard !restoredLook, case .showing = state else { return }
        restoredLook = true
        restoringLook = true
        defer { restoringLook = false }
        let look = app.viewerLook
        curve = look.curve(in: Double(PictureScreen.gentlestCurve)...Double(PictureScreen.mostCurve), start: Double(PictureScreen.startingCurve))
        strength = look.strength(start: 0.5)
        if look.curved { setCurved(true) }
        if let wanted = sizes.first(where: { $0.id == look.sizeID }), wanted != size { await choose(wanted) }
        // 3D and Smooth motion take turns; 3D only where this build can show it.
        if look.threeD, canShow3D {
            await setThreeD(true)
        } else if look.smooth {
            await setSmooth(true)
        }
        if look != ViewerLook() { diary?.note("Picture and screen set as last time") }
    }

    /// Notes the 3D strength once a drag ends.
    func noteStrength() {
        diary?.note("3D strength set to \(strengthPercent)%")
        rememberLook()
    }

    /// 3D's strength in whole percent, for the bar and the logs.
    var strengthPercent: Int { Int((strength * 100).rounded()) }

    /// How much of a circle the curved screen spans, in whole degrees, for the logs.
    var curveDegrees: Int { Int((curve * 180 / .pi).rounded()) }

    /// The picture on a curved screen, or flat (decided 19 Nov 2026).
    func setCurved(_ on: Bool) {
        guard on != curved, screen != nil else { return }
        curved = on
        screen?.setCurved(on)
        pipe.setOwnScreen(drawsOwnScreen)
        diary?.note(on ? "Curved screen on, at \(curveDegrees)°: the picture drawn by RealityKit" : "Curved screen off")
        rememberLook()
    }

    func choose(_ size: CapturePictureSize) async {
        guard case .showing = state else { return }
        self.size = await pipe.use(size)
        diary?.note(self.size == size ? "Picture size chosen: \(size.words)" : "Couldn't change the picture size to \(size.words)")
        rememberLook()
    }

    private func watchForCards() {
        guard watchers.isEmpty else { return }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            watchers.append(Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    await self?.showFirstCard()
                }
            })
        }
    }

    /// The first external camera, which on a Vision Pro is the card on the strap.
    private func showFirstCard() async {
        let run = runs.number
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices.first
        guard let found else {
            reportSignal?(false)
            _ = await pipe.show(nil)
            guard runs.isCurrent(run) else { return }
            sizes = []
            size = nil
            state = .noCard
            switch cardNotes.gone() {
            case .unplugged: diary?.note("Card unplugged")
            case .noCard: diary?.note("No card on the strap")
            case nil: break
            }
            return
        }
        let shown = await pipe.show(found.uniqueID)
        guard runs.isCurrent(run) else { return }
        sizes = shown.sizes
        size = shown.size
        state = .showing(card: found.localizedName)
        if cardNotes.found(found.uniqueID) {
            let offered = shown.sizes.map(\.words).joined(separator: ", ")
            diary?.note("Card found: \(found.localizedName). Sizes here: \(offered.isEmpty ? "none" : offered); pixel formats: \(shown.pixelFormats.joined(separator: ", "))")
            diary?.note("Picture: \(shown.size?.words ?? "no size could be set")")
        }
        pipe.run()
        if let app = appForStop { await restoreLook(app: app) }
    }
}
