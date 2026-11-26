// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import CoreMedia
import VideoToolbox
import VisionHDMICore

/// Smooth motion: for a 30 fps game, holds the repeated frames the console sends
/// at 60 Hz and shows, in their place, a frame made between each pair of real
/// ones, then the real one 1/60 s later (see `FrameRhythm`). Made with Apple's
/// low-latency frame interpolation, which takes 1080p at most on the Vision Pro
/// and took about 15 ms a frame at 1080p and 3.4 ms at 720p (measured 19 Nov
/// 2026), so each real frame shows about that plus 1/60 s later than without it.
///
/// Everything here runs on the capture queue, except starting the processor,
/// which can take two seconds the first time; frames pass through until then.
final class FrameSmoother: @unchecked Sendable {
    private let queue: DispatchQueue
    private let show: (CMSampleBuffer) -> Void
    private let preparing = DispatchQueue(label: "dev.chendoom.visioncaptain.smooth-start")
    /// A line for the logs, on the capture queue.
    var onNote: (@Sendable (String) -> Void)?

    private var rhythm = FrameRhythm()
    private var lastReal: CVPixelBuffer?
    /// Counts in 1/60 s, so each call's frames have rising times.
    private var tick: Int64 = 0
    private var processor: VTFrameProcessor?
    private var pool: CVPixelBufferPool?
    private var size: (width: Int, height: Int)?
    private var isStarting = false
    private var isBusy = false
    /// Goes up at each reset, so work from before it is dropped.
    private var generation = Generation()
    /// Set when interpolation can't run here, so it isn't tried again.
    private var unavailable: String?

    private var made = 0
    private var passed = 0
    private var skippedBusy = 0
    private var milliseconds: [Double] = []
    private var countingSince = ContinuousClock.now

    init(queue: DispatchQueue, show: @escaping (CMSampleBuffer) -> Void) {
        self.queue = queue
        self.show = show
    }

    /// Each frame from the card while Smooth motion is on.
    func take(_ sample: CMSampleBuffer) {
        defer { report() }
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return show(sample) }
        switch rhythm.next(Self.brightness(image)) {
        case .repeated:
            // Held: the made frame takes its place.
            return
        case .new(_, let makeBetween):
            let previous = lastReal
            lastReal = image
            guard makeBetween, let previous, ready(for: image) else {
                passed += 1
                return show(sample)
            }
            guard !isBusy else {
                skippedBusy += 1
                passed += 1
                return show(sample)
            }
            interpolate(previous, image, then: sample)
        }
    }

    /// Starts afresh, as after a change of picture size.
    func reset() {
        generation.advance()
        rhythm.reset()
        lastReal = nil
        isBusy = false
    }

    /// Smooth motion turned off: lets the processor go.
    func stop() {
        reset()
        processor?.endSession()
        processor = nil
        pool = nil
        size = nil
    }

    // MARK: Making a frame

    private func interpolate(_ previous: CVPixelBuffer, _ current: CVPixelBuffer, then real: CMSampleBuffer) {
        #if targetEnvironment(simulator)
        // Apple's interpolation isn't in the simulator; `ready` never says yes there.
        passed += 1
        show(real)
        #else
        tick += 2
        guard let processor, let pool, let output = Self.buffer(from: pool),
              let before = VTFrameProcessorFrame(buffer: previous, presentationTimeStamp: CMTime(value: tick - 2, timescale: 60)),
              let after = VTFrameProcessorFrame(buffer: current, presentationTimeStamp: CMTime(value: tick, timescale: 60)),
              let between = VTFrameProcessorFrame(buffer: output, presentationTimeStamp: CMTime(value: tick - 1, timescale: 60)),
              let parameters = VTLowLatencyFrameInterpolationParameters(sourceFrame: after, previousFrame: before, interpolationPhase: [0.5], destinationFrames: [between])
        else {
            passed += 1
            return show(real)
        }
        isBusy = true
        let generation = generation.number
        let started = ContinuousClock.now
        processor.process(parameters: parameters) { [weak self] _, error in
            guard let self else { return }
            self.queue.async {
                guard self.generation.isCurrent(generation) else { return }
                self.isBusy = false
                if let error {
                    self.unavailable = error.localizedDescription
                    self.onNote?("Smooth motion stopped making frames: \(error.localizedDescription)")
                    return self.show(real)
                }
                let took = started.duration(to: .now)
                self.milliseconds.append(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
                CVBufferPropagateAttachments(current, output)
                if let made = Self.sample(output, like: real) {
                    self.made += 1
                    self.show(made)
                }
                // The real frame half a 30 fps frame later.
                self.queue.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                    guard let self, self.generation.isCurrent(generation) else { return }
                    self.show(real)
                }
            }
        }
        #endif
    }

    /// True once a processor for this frame's size is running. Starts one when
    /// there isn't, away from the capture queue, and says no until it's ready.
    private func ready(for image: CVPixelBuffer) -> Bool {
        guard unavailable == nil else { return false }
        let width = CVPixelBufferGetWidth(image)
        let height = CVPixelBufferGetHeight(image)
        if let size, size == (width, height), processor != nil { return true }
        guard !isStarting else { return false }
        let format = CVPixelBufferGetPixelFormatType(image)
        isStarting = true
        processor?.endSession()
        processor = nil
        let generation = generation.number
        preparing.async { [weak self] in
            // Handed to the capture queue whole; nothing else touches it.
            nonisolated(unsafe) let started = Self.start(width: width, height: height, format: format)
            guard let self else { return }
            self.queue.async {
                self.isStarting = false
                // Started for a size that's gone: let it go, and the next frame starts another.
                guard self.generation.isCurrent(generation) else {
                    if case .success(let (processor, _)) = started { processor.endSession() }
                    return
                }
                switch started {
                case .success(let (processor, pool)):
                    self.processor = processor
                    self.pool = pool
                    self.size = (width, height)
                    self.onNote?("Smooth motion ready at \(height)p")
                case .failure(let why):
                    self.unavailable = why.text
                    self.onNote?("Smooth motion can't run here: \(why.text)")
                }
            }
        }
        return false
    }

    private struct Refusal: Error { let text: String }

    private static func start(width: Int, height: Int, format: OSType) -> Result<(VTFrameProcessor, CVPixelBufferPool), Refusal> {
        #if targetEnvironment(simulator)
        return .failure(Refusal(text: "it needs a Vision Pro, not the simulator"))
        #else
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else {
            return .failure(Refusal(text: "frame interpolation isn't offered on this Vision Pro"))
        }
        // visionOS 27 can say; 1920 is what it said on the M5 headset (19 Nov 2026).
        var largest = 1920
        if #available(visionOS 27.0, *) {
            largest = VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: 1) ?? largest
        }
        guard max(width, height) <= largest,
              let configuration = VTLowLatencyFrameInterpolationConfiguration(frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1) else {
            return .failure(Refusal(text: "\(height)p is larger than it takes"))
        }
        guard configuration.supportedPixelFormats.contains(format) else {
            return .failure(Refusal(text: "the card's pixel format isn't one it takes"))
        }
        let processor = VTFrameProcessor()
        do {
            try processor.startSession(configuration: configuration)
        } catch {
            return .failure(Refusal(text: error.localizedDescription))
        }
        var attributes: [String: Any] = configuration.destinationPixelBufferAttributes
        attributes[kCVPixelBufferWidthKey as String] = width
        attributes[kCVPixelBufferHeightKey as String] = height
        attributes[kCVPixelBufferPixelFormatTypeKey as String] = format
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess, let pool else {
            processor.endSession()
            return .failure(Refusal(text: "no room for its frames"))
        }
        return .success((processor, pool))
        #endif
    }

    // MARK: Pieces

    /// A 64 × 36 grid of the frame's brightness, enough to tell a repeat.
    static func brightness(_ image: CVPixelBuffer) -> [UInt8] {
        guard CVPixelBufferIsPlanar(image) else { return [] }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return [] }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var grid = [UInt8]()
        grid.reserveCapacity(64 * 36)
        for row in 0..<36 {
            let y = (row * 2 + 1) * height / 72
            for column in 0..<64 {
                grid.append(bytes[y * stride + (column * 2 + 1) * width / 128])
            }
        }
        return grid
    }

    private static func buffer(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    /// The made frame as a sample to show, timed like the real one.
    static func sample(_ image: CVPixelBuffer, like real: CMSampleBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(real), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    /// Every 10 seconds, what it did, for the logs.
    private func report() {
        let now = ContinuousClock.now
        guard countingSince.duration(to: now) >= .seconds(10) else { return }
        countingSince = now
        defer {
            made = 0
            passed = 0
            skippedBusy = 0
            milliseconds = []
        }
        guard made + skippedBusy > 0 else { return }
        let sorted = milliseconds.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        onNote?(String(format: "Smooth motion in the last 10 s: %d frames made, %.1f ms each (median); %d real frames shown as they came, %d of them because it was still busy", made, median, passed, skippedBusy))
    }
}
