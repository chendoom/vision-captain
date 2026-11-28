// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AudioToolbox
import AVFoundation
import CoreAudio
import OSLog
import SystemConfiguration
import os
import VisionHDMICore

/// Sends the capture card's sound to the Vision Pro while its capture viewer is
/// open. visionOS gives apps no sound from a card on the Developer Strap, so it
/// comes from a capture device on this Mac instead, such as a USB HDMI stick on
/// the card's HDMI out, captured as 48 kHz stereo 16-bit PCM.
final class SoundRelay: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    // Everything below is only touched on `queue`.
    private let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.sound", qos: .userInteractive)
    private var session: AVCaptureSession?
    private var sender: SoundStreamSender?
    /// The capture in small pieces, when the Vision Pro asked for it and the
    /// device allows it. Then `session` is nil.
    private var smallPieces: SmallPieceCapture?
    /// Held while relaying, so macOS keeps this app's timers exact. Only touched on `queue`.
    private var awake: NSObjectProtocol?
    private var wantsSmallPieces = false
    /// The sync test, watching the capture device's picture while sound goes out.
    private let probe = SyncProbe()
    /// Reads the device's picture while its sound is captured: see `PictureWaker`.
    /// The sync test reads the picture itself, so this stands aside for it.
    private let waker = PictureWaker()
    private var measuringSync = false
    /// The share of the last 5 s of sound that was dropped for a slow link, 0 to 100.
    /// The shape of the sound the capture device gives, while it's being sent.
    private let format = OSAllocatedUnfairLock<SoundFormatFact?>(initialState: nil)
    var captureFormat: SoundFormatFact? { format.withLock { $0 } }
    private let droppedShare = OSAllocatedUnfairLock(initialState: 0)
    var droppedPercent: Int { droppedShare.withLock { $0 } }
    private var cardNames: [String] = []
    private var countingSince = ContinuousClock.now
    /// Told when sound starts going out or playing here, and when it stops, so
    /// the app can say so.
    private var onRunning: (@Sendable (SoundSending) -> Void)?

    func whenRunningChanges(_ handler: @escaping @Sendable (SoundSending) -> Void) {
        queue.async { [self] in onRunning = handler }
    }

    /// Plays the capture device's sound through this Mac's own output, such as
    /// its speakers or Bluetooth headphones on it, and sends none.
    func playHere(cardNames: [String]) {
        Task {
            let allowed = await microphoneAllowed()
            queue.async { [self] in
                stopCapture()
                guard allowed, let device = Self.soundInput(matching: cardNames),
                      let input = try? AVCaptureDeviceInput(device: device) else { return }
                let session = AVCaptureSession()
                // The Mac's current output, so headphones connected later take over.
                let output = AVCaptureAudioPreviewOutput()
                output.volume = 1
                session.beginConfiguration()
                guard session.canAddInput(input), session.canAddOutput(output) else {
                    session.commitConfiguration()
                    return
                }
                session.addInput(input)
                session.addOutput(output)
                session.commitConfiguration()
                self.session = session
                session.startRunning()
                waker.start(cardNames: cardNames)
                onRunning?(.playingHere)
                Logger(subsystem: "dev.chendoom.visioncaptain", category: "sound").notice("sound playing here from \(device.localizedName, privacy: .public)")
            }
        }
    }

    /// macOS's answer on the microphone, saying while it asks. It asks the
    /// first time, and again for a build signed differently, such as a
    /// TestFlight copy after a test build: the sound waits on the Mac's screen.
    private func microphoneAllowed() async -> Bool {
        let asks = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        if asks { queue.async { [self] in onRunning?(.waitingForMicrophone) } }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        if asks {
            queue.async { [self] in
                if session == nil, smallPieces == nil { onRunning?(.idle) }
            }
        }
        return allowed
    }

    /// Stops sending, such as when the person says to.
    func stop() {
        queue.async { [self] in stopCapture() }
    }

    /// Starts sending to `sender`, from the sound input whose name matches one of
    /// `cardNames`, the capture devices on this Mac. With none, or no microphone
    /// access, the stream is closed and the headset says to use headphones.
    func start(_ sender: SoundStreamSender, cardNames: [String], smallPieces: Bool) {
        Task {
            let allowed = await microphoneAllowed()
            queue.async { [self] in
                wantsSmallPieces = smallPieces
                begin(sender, cardNames: cardNames, allowed: allowed)
            }
        }
    }

    /// The Vision Pro's small-pieces test changed: sound going out now is
    /// captured the other way from here on, on the same stream.
    func setSmallPieces(_ on: Bool) {
        queue.async { [self] in
            guard on != wantsSmallPieces else { return }
            wantsSmallPieces = on
            guard let sender else { return }
            self.sender = nil
            begin(sender, cardNames: cardNames, allowed: true)
        }
    }

    /// The Vision Pro's sync test went on or off. It measures here only while
    /// sound is going out, as the steps in its tone are found in that sound.
    func setMeasuringSync(_ on: Bool) {
        queue.async { [self] in
            guard on != measuringSync else { return }
            measuringSync = on
            if on, sender != nil {
                waker.stop()
                probe.start(cardNames: cardNames)
            } else {
                probe.stop()
                if sender != nil { waker.start(cardNames: cardNames) }
            }
        }
    }

    /// What the sync test measured at this Mac over its last 10 beats.
    var syncReading: SyncReading? {
        probe.bench.reading(last: 10).arrived
    }

    private func begin(_ sender: SoundStreamSender, cardNames: [String], allowed: Bool) {
        // Closed while macOS asked about the microphone: the headset gave up on
        // it, and the stream it opened since is the one to keep.
        guard !sender.hasClosed else { return }
        stopCapture()
        guard allowed, let device = Self.soundInput(matching: cardNames),
              let input = try? AVCaptureDeviceInput(device: device) else {
            sender.close()
            return
        }
        self.cardNames = cardNames
        // While it relays, macOS must not put this app to sleep in the
        // background (App Nap) or bunch its timers: each piece is sent on a
        // timer about 2 ms after the last, and bunched they go out back to
        // back, which loses most of them on the Vision Pro's Wi-Fi. With the
        // window behind another app's, two pieces in three were lost; with it
        // in front, none (21 Nov 2026).
        // The Mac's screen stays on too: the sound broke up for two minutes
        // from the second the screen switched off, though this app went on
        // sending evenly (22 Nov 2026). Why isn't known yet.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled], reason: "Relaying the capture device's sound to the Vision Pro")
        let log = Logger(subsystem: "dev.chendoom.visioncaptain", category: "sound")
        // What the device itself gives, before it's made into the stream's stereo.
        if let shape = device.activeFormat.formatDescription.audioStreamBasicDescription {
            let fact = SoundFormatFact(channels: Int(shape.mChannelsPerFrame), sampleRate: shape.mSampleRate, bits: Int(shape.mBitsPerChannel))
            format.withLock { $0 = fact }
            log.notice("sound from \(device.localizedName, privacy: .public): \(fact.words, privacy: .public)")
        }
        let voice = sender.isInDatagrams ? "in datagrams, each piece sent once, marked as \(SoundStreamSender.datagramClassWords)" : sender.isMarkedAsVoice ? "marked as voice" : "not marked as voice: on the main port, as from an older Vision Pro app or after the sound port brought nothing"
        if wantsSmallPieces {
            // Straight from the device, 128 frames at a time: 4 ms old where
            // the capture session's 512 are 12.5 ms old (measured 19 Nov 2026).
            let small = SmallPieceCapture { [weak self] pcm in self?.send(pcm, by: sender) }
            if small.start(deviceUID: device.uniqueID) {
                smallPieces = small
                self.sender = sender
                watchEnd(of: sender)
                if measuringSync { probe.start(cardNames: cardNames) } else { waker.start(cardNames: cardNames) }
                onRunning?(.sending)
                log.notice("sound relay from \(device.localizedName, privacy: .public) in small pieces, \(voice, privacy: .public)")
                return
            }
            log.notice("sound relay: \(device.localizedName, privacy: .public) can't be read in small pieces, so the usual way")
        }
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: SoundStreamFormat.sampleRate,
            AVNumberOfChannelsKey: SoundStreamFormat.channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            sender.close()
            return
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        self.session = session
        self.sender = sender
        watchEnd(of: sender)
        session.startRunning()
        if measuringSync { probe.start(cardNames: cardNames) } else { waker.start(cardNames: cardNames) }
        onRunning?(.sending)
        log.notice("sound relay from \(device.localizedName, privacy: .public), \(voice, privacy: .public)")
    }

    private func watchEnd(of sender: SoundStreamSender) {
        sender.onEnd { [weak self] in
            guard let self else { return }
            queue.async { [self] in
                if self.sender === sender { stopCapture() }
            }
        }
    }

    private func stopCapture() {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        if session != nil || smallPieces != nil { onRunning?(.idle) }
        session?.stopRunning()
        session = nil
        smallPieces?.stop()
        smallPieces = nil
        format.withLock { $0 = nil }
        probe.stop()
        waker.stop()
        sender?.close()
        sender = nil
    }

    /// The sound input that belongs to one of these capture devices, by name,
    /// as `MacFacts.soundInput` picks it. Never the Mac's own microphone or anything else.
    static func soundInput(matching cardNames: [String]) -> AVCaptureDevice? {
        let inputs = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        guard let name = MacFacts.soundInput(among: inputs.map(\.localizedName), cards: cardNames) else { return nil }
        return inputs.first { $0.localizedName == name }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let sender, let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { return }
        var pcm = Data(count: length)
        let status = pcm.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
        }
        if status == kCMBlockBufferNoErr { send(pcm, by: sender) }
    }

    /// Sends a chunk, from either way of capturing. The counts are only a log
    /// line, so the small pieces' own thread touching them is harmless.
    private func send(_ pcm: Data, by sender: SoundStreamSender) {
        sender.send(pcm)
        if measuringSync { probe.heard(pcm) }
        // Every 5 s, any sound that was dropped because the link was slow, for
        // the log: the Vision Pro only sees that it ran dry.
        let now = ContinuousClock.now
        if countingSince.duration(to: now) >= .seconds(5) {
            countingSince = now
            let counts = sender.takeCounts()
            let all = counts.sent + counts.dropped
            droppedShare.withLock { $0 = all > 0 ? counts.dropped * 100 / all : 0 }
            if counts.dropped > 0 {
                Logger(subsystem: "dev.chendoom.visioncaptain", category: "sound").notice("sound relay: \(counts.dropped) of \(counts.sent + counts.dropped) chunks dropped in the last 5 s, as the link was slow")
            }
        }
    }
}

/// The capture device read straight from Core Audio, 128 frames at a time, for
/// less lag than a capture session, which hands over 512 at a time. Only for a
/// device already at the stream's 48 kHz; anything else stays with the session.
final class SmallPieceCapture: @unchecked Sendable {
    static let frames: UInt32 = 128

    private let onPCM: @Sendable (Data) -> Void
    private var unit: AudioUnit?
    private var device = AudioDeviceID(0)
    /// The device's own buffer size before this, put back at the end.
    private var sizeBefore: UInt32?
    private let scratch = UnsafeMutableRawPointer.allocate(byteCount: 4_096 * SoundStreamFormat.bytesPerFrame, alignment: 2)

    init(onPCM: @escaping @Sendable (Data) -> Void) {
        self.onPCM = onPCM
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    /// False if the device can't be read this way, with nothing left running.
    func start(deviceUID: String) -> Bool {
        guard unit == nil, let device = Self.device(uid: deviceUID) else { return false }
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return false }
        var made: AudioUnit?
        guard AudioComponentInstanceNew(component, &made) == noErr, let unit = made else { return false }
        var on: UInt32 = 1
        var off: UInt32 = 0
        var id = device
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4) == noErr,
              AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size) == noErr,
              hardware.mSampleRate == SoundStreamFormat.sampleRate else {
            AudioComponentInstanceDispose(unit)
            return false
        }
        var format = AudioStreamBasicDescription(
            mSampleRate: SoundStreamFormat.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(SoundStreamFormat.bytesPerFrame), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(SoundStreamFormat.bytesPerFrame), mChannelsPerFrame: UInt32(SoundStreamFormat.channels),
            mBitsPerChannel: 16, mReserved: 0
        )
        var callback = AURenderCallbackStruct(inputProc: { reference, flags, time, bus, count, _ in
            Unmanaged<SmallPieceCapture>.fromOpaque(reference).takeUnretainedValue().render(flags, time, bus, count)
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr else {
            AudioComponentInstanceDispose(unit)
            return false
        }
        // The device's buffer is what sets the piece size. Other apps reading
        // the same device get it too, until it's put back.
        var address = Self.bufferSizeAddress
        var before: UInt32 = 0
        var four: UInt32 = 4
        if AudioObjectGetPropertyData(device, &address, 0, nil, &four, &before) == noErr { sizeBefore = before }
        var wanted = Self.frames
        AudioObjectSetPropertyData(device, &address, 0, nil, 4, &wanted)
        self.device = device
        self.unit = unit
        guard AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
        if var before = sizeBefore {
            var address = Self.bufferSizeAddress
            AudioObjectSetPropertyData(device, &address, 0, nil, 4, &before)
            sizeBefore = nil
        }
    }

    /// On Core Audio's own thread for the device.
    private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ time: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ count: UInt32) -> OSStatus {
        guard let unit, count <= 4_096 else { return noErr }
        let bytes = Int(count) * SoundStreamFormat.bytesPerFrame
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(SoundStreamFormat.channels), mDataByteSize: UInt32(bytes), mData: scratch))
        let status = AudioUnitRender(unit, flags, time, bus, count, &list)
        if status == noErr { onPCM(Data(bytes: scratch, count: bytes)) }
        return status
    }

    private static var bufferSizeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// Core Audio's device for a capture device's unique ID, which is its UID there.
    private static func device(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var name = uid as CFString
        let status = withUnsafePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return status == noErr && id != 0 ? id : nil
    }
}

/// How busy this Mac's processor is, across all its cores, between two looks.
final class ProcessorLoad: @unchecked Sendable {
    private var last: (busy: UInt64, total: UInt64)?

    /// 0 to 100 since the last call; nil the first time, or if macOS won't say.
    func percentSinceLastLook() -> Int? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map(UInt64.init)
        // User, system, idle, nice.
        let now = (busy: ticks[0] + ticks[1] + ticks[3], total: ticks.reduce(0, +))
        defer { last = now }
        guard let last, now.total > last.total else { return nil }
        return Int((now.busy - last.busy) * 100 / (now.total - last.total))
    }
}

/// This Mac's own link for Mac Virtual Display, which macOS names `llw0`.
enum DesktopLink {
    /// True when it's up, false when it's down, nil when macOS won't say.
    static func isUp() -> Bool? {
        guard let store = SCDynamicStoreCreate(nil, "Vision Captain" as CFString, nil, nil),
              let value = SCDynamicStoreCopyValue(store, "State:/Network/Interface/llw0/Link" as CFString) as? [String: Any] else { return nil }
        return value["Active"] as? Bool
    }
}
