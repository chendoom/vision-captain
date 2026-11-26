// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox
import VisionHDMICore

enum EncodeTestError: Error {
    /// The hardware HEVC encoder wouldn't start.
    case encoderUnavailable
}

/// Times this Mac's hardware HEVC encoder at 1080p60 and 4K60, on the default
/// real-time setting. Ported from `tools/vt-encode-bench`, with its harder
/// content: a moving pattern with a band of noise. It's generated video, not game
/// footage. Times run from handing over a frame to getting it back encoded.
enum EncodeTest {
    private struct Plan: Sendable {
        let width: Int
        let height: Int
        let fps: Int
        let mbps: Int
        let label: String
    }

    /// Runs on its own thread, because pacing frames means blocking it.
    static func run(thresholds: Thresholds, settings: TestSettings.Encode, progress: @escaping @Sendable (EncodeProgress) -> Void) async throws -> EncodeTestResult {
        let plans = [
            Plan(width: 1920, height: 1080, fps: 60, mbps: Int(thresholds.mbpsFor1080p), label: "1080p"),
            Plan(width: 2560, height: 1440, fps: 60, mbps: Int(thresholds.mbpsFor1440p), label: "1440p"),
            Plan(width: 3840, height: 2160, fps: 60, mbps: Int(thresholds.mbpsFor4K), label: "4K"),
        ]
        return try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                do {
                    var runs: [EncodeRun] = []
                    for (index, plan) in plans.enumerated() {
                        if index > 0 { Thread.sleep(forTimeInterval: 1) }
                        let run = try measure(plan, settings: settings) { part, label in
                            progress(EncodeProgress(fraction: (Double(index) + part) / Double(plans.count), label: label))
                        }
                        runs.append(run)
                    }
                    continuation.resume(returning: EncodeTestResult(runs: runs))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            thread.name = "VisionHDMI.EncodeTest"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    private static func measure(_ plan: Plan, settings: TestSettings.Encode, progress: (Double, String) -> Void) throws -> EncodeRun {
        progress(0, "Getting ready for \(plan.label)")
        let frames = try makeFrames(width: plan.width, height: plan.height, count: settings.frameCount)

        let collector = FrameCollector()
        let session = try makeSession(plan, collector: collector)
        defer { VTCompressionSessionInvalidate(session) }

        let total = plan.fps * (settings.warmUpSeconds + settings.measuredSeconds)
        let firstMeasured = plan.fps * settings.warmUpSeconds
        let period = UInt64(1_000_000_000 / plan.fps)
        let start = now()
        for index in 0..<total {
            let target = start + UInt64(index) * period
            while now() < target { usleep(100) }
            collector.submitted(Int64(index), at: now())
            VTCompressionSessionEncodeFrame(
                session,
                imageBuffer: frames[index % frames.count],
                presentationTimeStamp: CMTime(value: Int64(index), timescale: Int32(plan.fps)),
                duration: CMTime(value: 1, timescale: Int32(plan.fps)),
                frameProperties: nil,
                sourceFrameRefcon: nil,
                infoFlagsOut: nil
            )
            if index % 6 == 0 {
                progress(Double(index) / Double(total), "Testing \(plan.label)")
            }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)

        let times = withExtendedLifetime(collector) { $0.times(from: Int64(firstMeasured)) }
        return EncodeRun(
            width: plan.width,
            height: plan.height,
            fps: plan.fps,
            medianMs: NetworkTestMath.percentile(times, 0.5),
            p95Ms: NetworkTestMath.percentile(times, 0.95),
            framesDropped: (total - firstMeasured) - times.count
        )
    }

    private static func now() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds
    }

    private static func makeSession(_ plan: Plan, collector: FrameCollector) throws -> VTCompressionSession {
        let specification = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true]
        let callback: VTCompressionOutputCallback = { context, _, status, flags, sample in
            guard let context, let sample, status == noErr, !flags.contains(.frameDropped) else { return }
            let collector = Unmanaged<FrameCollector>.fromOpaque(context).takeUnretainedValue()
            collector.finished(CMSampleBufferGetPresentationTimeStamp(sample).value, at: EncodeTest.now())
        }

        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(plan.width),
            height: Int32(plan.height),
            codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: callback,
            refcon: Unmanaged.passUnretained(collector).toOpaque(),
            compressionSessionOut: &created
        )
        guard status == noErr, let session = created else { throw EncodeTestError.encoderUnavailable }

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: (plan.mbps * 1_000_000) as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: plan.fps as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: (plan.fps * 2) as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    // MARK: Test pictures

    /// Drawn in advance, so drawing never counts towards the encode time.
    private static func makeFrames(width: Int, height: Int, count: Int) throws -> [CVPixelBuffer] {
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        return try (0..<count).map { index in
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &buffer)
            guard let buffer else { throw EncodeTestError.encoderUnavailable }
            draw(into: buffer, frame: index)
            return buffer
        }
    }

    /// A moving gradient, fast-panning blocks and a band of noise.
    private static func draw(into buffer: CVPixelBuffer, frame: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self) else { return }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)

        let step = 4
        var random = UInt32(truncatingIfNeeded: frame &* 2_654_435_761)
        for row in stride(from: 0, to: height, by: step) {
            let isNoise = row > height / 2 && row < height * 3 / 4
            let line = luma + row * lumaStride
            for column in stride(from: 0, to: width, by: step) {
                var value: UInt8
                if isNoise {
                    random = random &* 1_664_525 &+ 1_013_904_223
                    value = UInt8(truncatingIfNeeded: random >> 24)
                } else {
                    let checker = ((column + frame * 14) / 64 & 1) ^ ((row + frame * 6) / 64 & 1)
                    value = UInt8(truncatingIfNeeded: column / 8 + row / 8 + frame * 3)
                    value = value &+ UInt8(checker * 70)
                }
                memset(line + column, Int32(value), min(step, width - column))
            }
            for extra in 1..<step where row + extra < height {
                memcpy(luma + (row + extra) * lumaStride, line, width)
            }
        }
        for row in 0..<(height / 2) {
            memset(chroma + row * chromaStride, Int32(128 + (row + frame) % 40), width)
        }
    }
}

/// When each frame went in and came out. The encoder calls back on its own thread.
private final class FrameCollector: Sendable {
    private struct State {
        var submitted: [Int64: UInt64] = [:]
        var milliseconds: [Int64: Double] = [:]
    }

    private let state = Mutex(State())

    func submitted(_ frame: Int64, at time: UInt64) {
        state.withLock { $0.submitted[frame] = time }
    }

    func finished(_ frame: Int64, at time: UInt64) {
        state.withLock { state in
            guard let start = state.submitted[frame] else { return }
            state.milliseconds[frame] = Double(time - start) / 1_000_000
        }
    }

    /// Times for frames from this one on. A frame that never came out has no time.
    func times(from first: Int64) -> [Double] {
        state.withLock { state in
            state.milliseconds.filter { $0.key >= first }.map(\.value)
        }
    }
}
