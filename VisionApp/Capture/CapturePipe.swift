// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import os
import VisionHDMICore

/// One picture size the card offers, such as 2560 × 1440 at 60.
struct CapturePictureSize: Identifiable, Equatable, Sendable {
    let width: Int32
    let height: Int32
    let framesPerSecond: Int

    var id: String { "\(width)x\(height)@\(framesPerSecond)" }
    var words: String { "\(height)p\(framesPerSecond)" }
}

/// A frame handed from the capture queue to the main actor; nothing else holds it.
/// A sample on its way to the capture queue.
struct SampleBox: @unchecked Sendable {
    let sample: CMSampleBuffer
    init(_ sample: CMSampleBuffer) { self.sample = sample }
}

struct FrameBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

/// The capture session, on its own queue. Devices cross over by their IDs.
final class CapturePipe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.capture")
    private let renderer: AVSampleBufferVideoRenderer
    private var device: AVCaptureDevice?
    private var watchers: [NSObjectProtocol] = []
    /// Called on the queue when a picture starts or stops coming through.
    var onSignal: (@Sendable (Bool) -> Void)?
    /// Called on the queue with a line for the diary: the first frame's format
    /// after each change, and every 10 seconds that had any, the frames lost.
    var onNote: (@Sendable (String) -> Void)?
    private var frameCount = 0
    private var hasSignal = false
    private var describeNextFrame = false
    private var droppedLate = 0
    private var droppedOther = 0
    private var notShown = 0
    private var countingSince = ContinuousClock.now
    private var smoothing = false
    private var drawsOwnScreen = false
    /// The sync test's bench while it measures. Only touched on the queue.
    private var syncBench: SyncBench?
    /// Read from the main actor for the sync test, so kept behind a lock of
    /// its own: waiting for the capture queue there would hold up the main
    /// thread behind whatever the queue is doing, such as starting the card.
    private let flashDelays = OSAllocatedUnfairLock<[Int]>(initialState: [])
    /// Frames taken and frames the layer wasn't ready for, for the fault log,
    /// which is read from the main actor too.
    private let shownCounts = OSAllocatedUnfairLock(initialState: (taken: 0, notShown: 0))
    /// Called on the queue with each frame to show, while the RealityKit screen is in use.
    var screenFrames: (@Sendable (FrameBox) -> Void)?
    private lazy var smoother: FrameSmoother = {
        let smoother = FrameSmoother(queue: queue) { [unowned self] sample in self.display(sample) }
        smoother.onNote = { [weak self] words in self?.onNote?(words) }
        return smoother
    }()

    init(renderer: AVSampleBufferVideoRenderer) {
        self.renderer = renderer
        super.init()
        queue.async { [self] in
            session.beginConfiguration()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
        }
        // Taking the Vision Pro off stops the card's feed, and it stayed
        // blank afterwards until the size was changed (found in play, 20 Nov 2026).
        // So when visionOS says the feed may run again, or that it failed, the
        // display is cleared of what it held and the feed started if it stopped.
        for name in [AVCaptureSession.interruptionEndedNotification, AVCaptureSession.runtimeErrorNotification] {
            watchers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                self?.revive(because: name == AVCaptureSession.runtimeErrorNotification ? "the card's feed failed" : "the card's feed was stopped, as when the Vision Pro is taken off")
            })
        }
    }

    deinit {
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func revive(because reason: String) {
        queue.async { [self] in
            guard device != nil else { return }
            renderer.flush(removingDisplayedImage: false)
            if !session.isRunning { session.startRunning() }
            describeNextFrame = true
            onNote?("Picture started again: \(reason)")
        }
    }

    /// Shows the device with this ID, or nothing, at 1440p60 when it offers it,
    /// and says the sizes it offers and the pixel formats of all its formats.
    func show(_ id: String?) async -> (sizes: [CapturePictureSize], size: CapturePictureSize?, pixelFormats: [String]) {
        await withCheckedContinuation { done in
            queue.async { [self] in
                session.beginConfiguration()
                session.inputs.forEach(session.removeInput)
                renderer.flush(removingDisplayedImage: true)
                device = nil
                guard let id, let found = AVCaptureDevice(uniqueID: id),
                      let input = try? AVCaptureDeviceInput(device: found), session.canAddInput(input) else {
                    session.commitConfiguration()
                    done.resume(returning: ([], nil, []))
                    return
                }
                session.addInput(input)
                device = found
                let sizes = Self.sizes(found.formats)
                let preferred = sizes.last { $0.height <= 1440 && $0.framesPerSecond >= 60 } ?? sizes.last
                let used = preferred.flatMap(apply)
                session.commitConfiguration()
                let pixelFormats = Set(found.formats.map { Self.fourCC(CMFormatDescriptionGetMediaSubType($0.formatDescription)) }).sorted()
                describeNextFrame = true
                smoother.reset()
                done.resume(returning: (sizes, used, pixelFormats))
            }
        }
    }

    func use(_ size: CapturePictureSize) async -> CapturePictureSize? {
        await withCheckedContinuation { done in
            queue.async { [self] in
                session.beginConfiguration()
                renderer.flush(removingDisplayedImage: false)
                let used = apply(size)
                session.commitConfiguration()
                describeNextFrame = true
                smoother.reset()
                done.resume(returning: used)
            }
        }
    }

    func run() {
        queue.async { [self] in
            if !session.isRunning, device != nil { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            smoothing = false
            smoother.stop()
            if session.isRunning { session.stopRunning() }
            renderer.flush(removingDisplayedImage: true)
        }
    }

    /// On the queue: sets the device to this size, or leaves it as it is.
    private func apply(_ size: CapturePictureSize) -> CapturePictureSize? {
        guard let device else { return nil }
        let matches = device.formats.filter {
            let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return dimensions.width == size.width && dimensions.height == size.height
        }
        let rate = Double(size.framesPerSecond)
        guard let format = matches.first(where: { $0.videoSupportedFrameRateRanges.contains { abs($0.maxFrameRate - rate) < 1 } })
                ?? matches.first(where: { $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= rate && rate <= $0.maxFrameRate } }),
              (try? device.lockForConfiguration()) != nil else { return nil }
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        let frame = format.videoSupportedFrameRateRanges.first { abs($0.maxFrameRate - rate) < 1 }?.minFrameDuration
            ?? CMTime(value: 1, timescale: CMTimeScale(size.framesPerSecond))
        device.activeVideoMinFrameDuration = frame
        device.activeVideoMaxFrameDuration = frame
        return size
    }

    /// One size per 16:9 height up to 4K, each at the best rate up to 60.
    static func sizes(_ formats: [AVCaptureDevice.Format]) -> [CapturePictureSize] {
        var best: [Int32: CapturePictureSize] = [:]
        for format in formats {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dimensions.height >= 720, dimensions.height <= 2160, dimensions.width * 9 == dimensions.height * 16 else { continue }
            let top = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let fps = Int(min(top, 60).rounded())
            guard fps >= 24 else { continue }
            if fps > best[dimensions.height]?.framesPerSecond ?? 0 {
                best[dimensions.height] = CapturePictureSize(width: dimensions.width, height: dimensions.height, framesPerSecond: fps)
            }
        }
        return best.values.sorted { $0.height < $1.height }
    }

    /// A frame from a source other than a card, already decoded: Remote
    /// Play's. It takes the same path as a card's from here on.
    func take(_ sampleBuffer: CMSampleBuffer) {
        let box = SampleBox(sampleBuffer)
        queue.async { [self] in
            shownCounts.withLock { $0.taken += 1 }
            if smoothing {
                smoother.take(box.sample)
            } else if drawsOwnScreen || framesASecond == 0 {
                display(box.sample)
            } else {
                showInStep(box.sample)
            }
        }
    }

    /// How many frames a second a network source sends, so they can be shown
    /// in step; 0 shows each as it arrives. The layer must be keeping the
    /// host clock's time (see `CaptureViewerModel.startRemotePlay`).
    func setFramesASecond(_ frames: Int) {
        queue.async { [self] in
            framesASecond = Double(frames)
            lastShow = nil
        }
    }

    private var framesASecond = 0.0
    /// When the last frame was set to show, in host-clock seconds.
    private var lastShow: Double?
    /// How far ahead of now a frame is set to show: enough to even out
    /// frames that come late or bunched, little enough not to be felt. Longer
    /// when the person asks for a steadier picture on Wi-Fi.
    private var lead = 0.020

    func setLead(_ seconds: Double) {
        queue.async { [self] in
            lead = seconds
            lastShow = nil
        }
    }

    /// On the queue: shows a frame from the network a steady beat after the
    /// one before, where showing each as it arrived made the picture stutter
    /// (found in play, 25 Nov 2026). The show time is steered gently back to `lead`
    /// ahead of now, so a console a touch off 60 never builds up a delay.
    private func showInStep(_ sampleBuffer: CMSampleBuffer) {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let beat = 1 / framesASecond
        var show = now + lead
        if let lastShow {
            let next = lastShow + beat
            // Late by more than a beat, or more than three beats ahead: start again from now.
            if next > now + 0.002, next < now + lead + beat * 3 {
                show = next + ((now + lead) - next) * 0.05
            }
        }
        lastShow = show
        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: beat, preferredTimescale: 90_000),
            presentationTimeStamp: CMTime(seconds: show, preferredTimescale: 1_000_000_000), decodeTimeStamp: .invalid)
        var timed: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: nil, sampleBuffer: sampleBuffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &timed) == noErr,
            let timed
        else {
            display(sampleBuffer)
            return
        }
        // Shown at its time, not at once.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(timed, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionaryRemoveValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque())
        }
        if renderer.status == .failed { renderer.flush() }
        if renderer.isReadyForMoreMediaData {
            renderer.enqueue(timed)
        } else {
            notShown += 1
            shownCounts.withLock { $0.notShown += 1 }
        }
    }

    /// Frames that reached the queue from `take` since this was last read, and
    /// those the layer wasn't ready for. For finding faults.
    func takeShown() -> String {
        let counts = shownCounts.withLock { counts in
            defer { counts = (0, 0) }
            return counts
        }
        return "\(counts.taken) (\(counts.notShown) not ready)"
    }

    /// On the queue: shows a frame now, marked to show as soon as it arrives
    /// rather than at its capture time.
    private func display(_ sampleBuffer: CMSampleBuffer) {
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        if drawsOwnScreen, let image = CMSampleBufferGetImageBuffer(sampleBuffer) {
            screenFrames?(FrameBox(image))
            return
        }
        // A display that failed, as after the app was set aside, shows nothing
        // more until it's cleared.
        if renderer.status == .failed { renderer.flush() }
        if renderer.isReadyForMoreMediaData {
            renderer.enqueue(sampleBuffer)
        } else {
            notShown += 1
            shownCounts.withLock { $0.notShown += 1 }
        }
    }

    /// Frames go to `screenFrames` for the RealityKit screen (Curved or 3D),
    /// or to the display layer.
    func setOwnScreen(_ on: Bool) {
        queue.async { [self] in
            drawsOwnScreen = on
        }
    }

    /// The sync test sees each frame from the card as it comes, or none.
    func setSyncBench(_ bench: SyncBench?) {
        queue.async { [self] in
            syncBench = bench
            flashDelays.withLock { $0 = [] }
        }
    }

    /// For each flash since the last call, the milliseconds its frame took
    /// from the card's own stamp to reaching the app. When the sync graph has
    /// a valley, this says whose it is: the same step here is this Vision
    /// Pro taking the card's frames late; none here is the console or the
    /// card.
    func takeFlashDelays() -> [Int] {
        flashDelays.withLock { delays in
            defer { delays = [] }
            return delays
        }
    }

    /// Smooth motion on or off. See `FrameSmoother`.
    func setSmoothing(_ on: Bool) {
        queue.async { [self] in
            smoothing = on
            if on { smoother.reset() } else { smoother.stop() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let syncBench, let image = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let now = SyncBench.now
            if syncBench.saw(image, at: now) {
                // How long this flash's frame took to get here from the time
                // the card stamped on it, both on the system's own clock.
                let stamped = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                if stamped.isFinite {
                    let delay = Int(((now - stamped) * 1_000).rounded())
                    flashDelays.withLock { if $0.count < 60 { $0.append(delay) } }
                }
            }
        }
        if smoothing { smoother.take(sampleBuffer) } else { display(sampleBuffer) }
        if describeNextFrame {
            describeNextFrame = false
            onNote?(Self.describe(sampleBuffer))
        }
        reportLostFrames()
        // Twice a second, whether the frame shows anything: a card with no input,
        // or with HDCP on, sends black.
        frameCount += 1
        if frameCount % 30 == 1, let image = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let signal = Self.showsPicture(image)
            #if DEBUG
            if frameCount < 200 { print("capture-frame", frameCount, CVPixelBufferGetPixelFormatType(image), CVPixelBufferIsPlanar(image), signal) }
            #endif
            if signal != hasSignal {
                hasSignal = signal
                onSignal?(signal)
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String
        if reason == kCMSampleBufferDroppedFrameReason_FrameWasLate as String { droppedLate += 1 } else { droppedOther += 1 }
        reportLostFrames()
    }

    /// On the queue: every 10 seconds, the frames lost in them, if any.
    private func reportLostFrames() {
        let now = ContinuousClock.now
        guard countingSince.duration(to: now) >= .seconds(10) else { return }
        countingSince = now
        defer {
            droppedLate = 0
            droppedOther = 0
            notShown = 0
        }
        var parts: [String] = []
        let dropped = droppedLate + droppedOther
        if dropped > 0 { parts.append("\(dropped) \(dropped == 1 ? "frame" : "frames") from the card dropped (\(droppedLate) arrived late)") }
        if notShown > 0 { parts.append("\(notShown) not shown because the display wasn't ready") }
        if !parts.isEmpty { onNote?("In the last 10 s: " + parts.joined(separator: "; ")) }
    }

    /// The frame's size, pixel format and colour tags, such as
    /// "Frames: 2560x1440 420v; colour primaries ITU_R_709_2, transfer ITU_R_709_2, matrix ITU_R_709_2".
    static func describe(_ sample: CMSampleBuffer) -> String {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return "Frames: no picture in them" }
        let tags = (CVBufferCopyAttachments(image, .shouldPropagate) as? [String: Any]) ?? [:]
        let extensions = CMSampleBufferGetFormatDescription(sample).flatMap { CMFormatDescriptionGetExtensions($0) as? [String: Any] } ?? [:]
        func tag(_ key: CFString) -> String {
            (tags[key as String] ?? extensions[key as String]) as? String ?? "none"
        }
        return "Frames: \(CVPixelBufferGetWidth(image))x\(CVPixelBufferGetHeight(image)) \(fourCC(CVPixelBufferGetPixelFormatType(image))); "
            + "colour primaries \(tag(kCVImageBufferColorPrimariesKey)), transfer \(tag(kCVImageBufferTransferFunctionKey)), matrix \(tag(kCVImageBufferYCbCrMatrixKey))"
    }

    /// A pixel format's four letters, such as 420v, or its number.
    static func fourCC(_ code: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return bytes.allSatisfy { $0 >= 32 && $0 < 127 } ? String(decoding: bytes, as: UTF8.self) : String(code)
    }

    /// True unless the frame is all but black, judged from its brightness plane.
    static func showsPicture(_ image: CVPixelBuffer) -> Bool {
        guard CVPixelBufferIsPlanar(image) else { return true }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return true }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var brightest = 0
        for row in Swift.stride(from: height / 16, to: height, by: max(height / 8, 1)) {
            for column in Swift.stride(from: width / 16, to: width, by: max(width / 8, 1)) {
                brightest = max(brightest, Int(bytes[row * stride + column]))
            }
        }
        // Video black is 16; anything real lights some part of the picture.
        return brightest > 40
    }
}
