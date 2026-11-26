// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import CoreMedia
import Foundation
import VideoToolbox
import os

/// Decodes the session's compressed frames into pictures, for a player that
/// draws them itself (a curved screen, 3D, smoothing) rather than handing
/// compressed samples to a display layer.
///
/// Frames are decoded in order on VideoToolbox's own thread and handed to
/// `output` there, each marked to show at once.
public final class RemotePlayDecoder: @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var session: VTDecompressionSession?
        var format: CMVideoFormatDescription?
        var failed = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let output: @Sendable (CMSampleBuffer) -> Void
    private let tally = OSAllocatedUnfairLock(initialState: (decoded: 0, failed: 0))
    /// Frames decoded and frames the decoder failed on, since this was last read.
    public func takeCounts() -> (decoded: Int, failed: Int) {
        tally.withLock { tally in
            defer { tally = (0, 0) }
            return tally
        }
    }

    /// - Parameter output: Takes each decoded frame, a sample holding a pixel
    ///   buffer, on the decoder's thread.
    public init(output: @escaping @Sendable (CMSampleBuffer) -> Void) {
        self.output = output
    }

    deinit { reset() }

    /// Decodes one compressed frame. False when the decoder couldn't take it,
    /// after which the next frame it can use is a keyframe: ask the session
    /// for one.
    public func decode(_ sample: CMSampleBuffer) -> Bool {
        guard let format = CMSampleBufferGetFormatDescription(sample) else { return false }
        // Decoders given up here are invalidated once the lock is let go.
        var old: [VTDecompressionSession] = []
        defer { old.forEach { VTDecompressionSessionInvalidate($0) } }
        let session: VTDecompressionSession? = state.withLockUnchecked { state in
            if state.failed {
                if let ended = Self.end(&state) { old.append(ended) }
            }
            if let held = state.format, let session = state.session {
                if CMFormatDescriptionEqual(held, otherFormatDescription: format) { return session }
                if VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: format) {
                    state.format = format
                    return session
                }
                if let ended = Self.end(&state) { old.append(ended) }
            }
            state.session = Self.makeSession(for: format)
            state.format = state.session == nil ? nil : format
            return state.session
        }
        guard let session else { return false }
        var info = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback], infoFlagsOut: &info
        ) { [weak self] status, _, image, _, _ in
            guard let self else { return }
            guard status == noErr, let image else {
                self.state.withLockUnchecked { $0.failed = true }
                self.tally.withLock { $0.failed += 1 }
                return
            }
            self.tally.withLock { $0.decoded += 1 }
            if let decoded = Self.sample(holding: image) { self.output(decoded) }
        }
        if status != noErr {
            state.withLockUnchecked { $0.failed = true }
            return false
        }
        return !state.withLockUnchecked { $0.failed }
    }

    /// Drops the decoder, as when the session ends. The next frame starts a new one.
    public func reset() {
        // Invalidated after the lock is let go: the decoder's own handler
        // takes the same lock, and invalidating may wait for it.
        let old = state.withLockUnchecked { Self.end(&$0) }
        if let old { VTDecompressionSessionInvalidate(old) }
    }

    /// Forgets the decoder and hands it back to be invalidated by the caller,
    /// outside the lock.
    private static func end(_ state: inout State) -> VTDecompressionSession? {
        defer { state = State() }
        return state.session
    }

    private static func makeSession(for format: CMVideoFormatDescription) -> VTDecompressionSession? {
        // Ten bits a sample for an HDR stream, eight otherwise; two planes
        // either way, which the viewer's drawing and its checks expect.
        let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int ?? 8
        let pixels = depth > 8 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let wanted: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixels,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: wanted as CFDictionary,
            decompressionSessionOut: &session)
        guard status == noErr, let session else { return nil }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        return session
    }

    /// A decoded picture as a sample to show at once.
    static func sample(holding image: CVImageBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format) == noErr,
            let format
        else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: image, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
            let sample
        else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
