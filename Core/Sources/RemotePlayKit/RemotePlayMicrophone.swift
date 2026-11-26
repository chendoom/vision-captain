// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import AVFAudio
import Foundation
import os

/// Listens to this device's microphone for party chat and hands it on in the
/// pieces the console takes: 10 ms of stereo 16-bit sound at 48 kHz.
final class RemotePlayMicrophone: @unchecked Sendable {
    static let framesPerPiece = 480
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true)!

    private let engine = AVAudioEngine()
    /// Held for the whole of `start` and `stop`, which come from the main
    /// actor, the core's thread and `close`, so two can't run at once.
    private let control = NSLock()
    /// Guards the three below, which the audio thread's tap reads. Never held
    /// across a call to the engine, in case that waits for the tap.
    private let state = NSLock()
    private var converter: AVAudioConverter?
    private var pending: [Int16] = []
    private var running = false

    /// Starts listening. `send` gets each piece and its count of samples
    /// (960), on the audio thread. False when there is no microphone to listen to.
    func start(send: @escaping @Sendable (UnsafePointer<Int16>, Int) -> Void) -> Bool {
        control.lock()
        defer { control.unlock() }
        guard !state.withLock({ running }) else { return true }
        #if !os(macOS)
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playAndRecord, mode: .gameChat, options: [.defaultToSpeaker, .allowBluetooth])
        try? audio.setActive(true)
        #endif
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0, let converter = AVAudioConverter(from: from, to: Self.format) else {
            restorePlayback()
            return false
        }
        state.withLock {
            self.converter = converter
            pending.removeAll(keepingCapacity: true)
            running = true
        }
        input.installTap(onBus: 0, bufferSize: 1_024, format: from) { [weak self] buffer, _ in
            self?.take(buffer, send: send)
        }
        do {
            try engine.start()
        } catch {
            state.withLock { running = false }
            input.removeTap(onBus: 0)
            restorePlayback()
            return false
        }
        return true
    }

    /// Stops listening. A piece the audio thread is already handing on may
    /// still arrive; none is started after this returns.
    func stop() {
        control.lock()
        defer { control.unlock() }
        let wasRunning = state.withLock { () -> Bool in
            defer { running = false }
            return running
        }
        guard wasRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        restorePlayback()
    }

    /// Listening needed the play-and-record kind of audio session. With the
    /// microphone off the game's sound goes back to the kind it plays with
    /// (`RemotePlaySound` sets the same).
    private func restorePlayback() {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #endif
    }

    private func take(_ buffer: AVAudioPCMBuffer, send: (UnsafePointer<Int16>, Int) -> Void) {
        state.lock()
        defer { state.unlock() }
        guard running, let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 48_000 / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
        var given = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard failure == nil, let samples = out.int16ChannelData?[0], out.frameLength > 0 else { return }
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(out.frameLength) * 2))
        let piece = Self.framesPerPiece * 2
        var sent = 0
        pending.withUnsafeBufferPointer { all in
            while all.count - sent >= piece {
                send(all.baseAddress! + sent, piece)
                sent += piece
            }
        }
        if sent > 0 { pending.removeFirst(sent) }
    }
}
