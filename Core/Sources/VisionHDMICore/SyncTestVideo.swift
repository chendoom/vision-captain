// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import CoreVideo
import Foundation

/// Makes the sync test video for a console to play (see `SyncPattern`): 720p60
/// H.264 with AAC sound in an MP4, which a PS5 plays from a USB drive. And reads
/// one back through the finders the apps use, to show the file itself has its
/// flashes and the tone's steps together.
public enum SyncTestVideo {
    public static let fileName = "Vision Captain sync test.mp4"
    /// The folder it goes in on a drive: a PS5 only lists videos inside one.
    public static let folderName = "Vision Captain"
    /// Its length in beats, each a second: 5 minutes.
    public static let seconds = 300
    /// Frames in a beat, and so in a second: see `SyncPattern`.
    static let framesPerSecond = 60
    static let frameTicks: CMTimeValue = 1_000
    static let frameTimescale: CMTimeScale = 60_000
    // 720p: the flash is four plain circles, so more pixels only take longer to make.
    static let width = 1_280
    static let height = 720
    static let sampleRate = Int(SoundStreamFormat.sampleRate)

    public enum Failure: Error {
        case noBuffer
        case noWriter
        case noTrack
    }

    /// True while a beat's flash is on, `position` being in `rate` a second:
    /// the start of each second of the cycle's tone.
    static func isOn(_ position: Int, rate: Int) -> Bool {
        SyncPattern.part(second: position / rate) == .tone && position % rate < Int(SyncPattern.flashSeconds * Double(rate))
    }

    /// A black frame, in video range (16 is black and 235 white), with the
    /// flash's four white circles in its corners when `circles` is set.
    private static func frame(circles: Bool) throws -> CVPixelBuffer {
        let luma: UInt8 = 16
        var made: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &made)
        guard let buffer = made else { throw Failure.noBuffer }
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<2 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { continue }
            memset(base, plane == 0 ? Int32(luma) : 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        if circles, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let pixels = base.assumingMemoryBound(to: UInt8.self)
            let radius = SyncPattern.circleRadius * Double(height)
            let inset = SyncPattern.circleInset * Double(height)
            for corner in 0..<4 {
                let middleX = corner % 2 == 0 ? inset : Double(width) - inset
                let middleY = corner < 2 ? inset : Double(height) - inset
                for row in max(0, Int(middleY - radius))...min(height - 1, Int(middleY + radius)) {
                    for column in max(0, Int(middleX - radius))...min(width - 1, Int(middleX + radius)) {
                        let x = Double(column) + 0.5 - middleX
                        let y = Double(row) + 0.5 - middleY
                        if x * x + y * y <= radius * radius { pixels[row * rowBytes + column] = 235 }
                    }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// One beat of the sound, as a sample buffer: silent, or the tone with
    /// its step up at the beat's start. The tone joins up from beat to
    /// beat, as `SyncPattern.wave` comes round exactly.
    private static func sound(second: Int, format: CMAudioFormatDescription) throws -> CMSampleBuffer {
        let beatFrames = SyncPattern.beatFrames
        var samples = [Int16](repeating: 0, count: beatFrames * 2)
        if SyncPattern.part(second: second) == .tone {
            for index in 0..<beatFrames {
                let value = Int16(SyncPattern.tonePeak * SyncPattern.wave(frame: index))
                samples[index * 2] = value
                samples[index * 2 + 1] = value
            }
        }
        let bytes = samples.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
        guard let block else { throw Failure.noBuffer }
        samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: beatFrames,
            presentationTimeStamp: CMTime(value: CMTimeValue(second * beatFrames), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        guard let sample else { throw Failure.noBuffer }
        return sample
    }

    /// Writes the video to `url`, replacing what's there.
    /// `progress` hears how far it has got, 0 to 1, about once for each second of video.
    public static func write(to url: URL, seconds: Int = SyncTestVideo.seconds, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        try? FileManager.default.removeItem(at: url)
        let framesPerSecond = framesPerSecond
        nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                AVVideoMaxKeyFrameIntervalKey: framesPerSecond,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
        ]
        // Asked first: making or adding an input the writer can't take raises
        // an exception, which Swift can't catch. Seen where no AAC encoder
        // could be reached (a restricted sandbox, 26 Nov 2026).
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video),
              writer.canApply(outputSettings: audioSettings, forMediaType: .audio) else { throw Failure.noWriter }
        nonisolated(unsafe) let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        nonisolated(unsafe) let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        nonisolated(unsafe) let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        guard writer.canAdd(video), writer.canAdd(audio) else { throw Failure.noWriter }
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? Failure.noWriter }
        writer.startSession(atSourceTime: .zero)

        nonisolated(unsafe) let black = try frame(circles: false)
        nonisolated(unsafe) let flash = try frame(circles: true)
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
        )
        var made: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &made)
        guard let description = made else { throw Failure.noBuffer }
        nonisolated(unsafe) let soundFormat = description

        // Each at its own pace: the writer takes one only as far ahead of the
        // other as it wants them interleaved.
        async let picture: Void = {
            for position in 0..<(seconds * framesPerSecond) {
                while !video.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                let time = CMTime(value: CMTimeValue(position) * frameTicks, timescale: frameTimescale)
                let picture = isOn(position, rate: framesPerSecond) ? flash : black
                guard adaptor.append(picture, withPresentationTime: time) else {
                    throw writer.error ?? Failure.noWriter
                }
                if position % framesPerSecond == 0 { progress?(Double(position) / Double(seconds * framesPerSecond)) }
            }
            video.markAsFinished()
        }()
        async let sound: Void = {
            for second in 0..<seconds {
                nonisolated(unsafe) let sample = try Self.sound(second: second, format: soundFormat)
                while !audio.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                guard audio.append(sample) else { throw writer.error ?? Failure.noWriter }
            }
            audio.markAsFinished()
        }()
        _ = try await (picture, sound)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.noWriter }
    }

    /// Plays a file back as a player would and measures it as the apps do:
    /// how long after each flash the tone's step starts, over every beat.
    public static func measure(_ url: URL) async throws -> SyncReading? {
        let asset = AVURLAsset(url: url)

        let videoReader = try AVAssetReader(asset: asset)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noTrack }
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        videoReader.add(videoOutput)
        videoReader.startReading()
        var flashes = FlashFinder()
        var flashTimes: [Double] = []
        while let sample = videoOutput.copyNextSampleBuffer() {
            guard let image = CMSampleBufferGetImageBuffer(sample), let brightness = SyncPattern.brightness(of: image) else { continue }
            if flashes.feed(brightness: brightness) { flashTimes.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }

        let audioReader = try AVAssetReader(asset: asset)
        guard let audioTrack = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noTrack }
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        audioReader.add(audioOutput)
        audioReader.startReading()
        var beeps = BeepFinder()
        var beepTimes: [Double] = []
        while let sample = audioOutput.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var pcm = Data(count: CMBlockBufferGetDataLength(block))
            pcm.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            let start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            for frame in beeps.feed(pcm) { beepTimes.append(start + Double(frame) / Double(sampleRate)) }
        }

        var meter = SyncMeter()
        // In time order, as a capture device would bring them.
        let events = flashTimes.map { (time: $0, isFlash: true) } + beepTimes.map { (time: $0, isFlash: false) }
        for event in events.sorted(by: { $0.time < $1.time }) {
            if event.isFlash { meter.flash(at: event.time) } else { meter.beep(arrivedAt: event.time, playsAt: nil) }
        }
        return meter.reading(last: SyncMeter.mostPoints).arrived
    }
}
