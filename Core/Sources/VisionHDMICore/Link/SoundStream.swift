// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import os

// The capture card's sound, from the Mac to the headset. visionOS gives apps no
// sound from a card on the Developer Strap (only the headset's own microphone
// showed as an input on 27.0.1, 18 Nov 2026), so the Mac relays it from a second
// capture device on the card's HDMI out. It goes on a connection of its own, as
// raw PCM after the `.soundStream` greeting, so the control messages never wait
// behind it.

/// The sound's shape on the wire: 48 kHz, two channels, 16-bit little-endian,
/// interleaved.
public enum SoundStreamFormat {
    public static let sampleRate = 48_000.0
    public static let channels = 2
    public static let bytesPerFrame = 4
}

/// The Mac's end. Send PCM as it's captured. Once 64 ms of it is waiting, new
/// chunks are dropped rather than queued, so a slow moment loses a little sound
/// instead of leaving everything after it late.
public final class SoundStreamSender: @unchecked Sendable {
    /// 64 ms of sound, whatever size the chunks are: six of the 512 frames macOS captures in.
    static let maximumBytesInFlight = 3_072 * SoundStreamFormat.bytesPerFrame

    private let channel: SecureChannel?
    /// Set when the sound goes in datagrams, each sent once. Then nothing waits
    /// to be sent, and nothing is dropped here.
    private let datagrams: SoundDatagramSender?
    public var isInDatagrams: Bool { datagrams != nil }
    /// How datagrams are marked for the network, for the logs.
    public static var datagramClassWords: String { SoundDatagramSender.trafficClassWords }
    /// True when the headset opened it on the Mac's sound port, so what's sent
    /// is marked as voice. False from a Vision Pro app too old to know the port.
    public let isMarkedAsVoice: Bool
    private let lock = NSLock()
    private var inFlight = 0
    private var sent = 0
    private var dropped = 0
    private var hasEnded = false
    private var endHandlers: [@Sendable () -> Void] = []

    init(channel: SecureChannel, isMarkedAsVoice: Bool = false) {
        self.channel = channel
        datagrams = nil
        self.isMarkedAsVoice = isMarkedAsVoice
    }

    init(datagrams: SoundDatagramSender) {
        channel = nil
        self.datagrams = datagrams
        isMarkedAsVoice = true
        datagrams.start()
    }

    public func send(_ pcm: Data) {
        lock.lock()
        guard !hasEnded else {
            lock.unlock()
            return
        }
        if let datagrams {
            sent += 1
            lock.unlock()
            datagrams.send(pcm)
            return
        }
        guard let channel, inFlight < Self.maximumBytesInFlight else {
            dropped += 1
            lock.unlock()
            return
        }
        let bytes = pcm.count
        inFlight += bytes
        sent += 1
        lock.unlock()
        channel.sendRaw(pcm) { [weak self] _ in
            guard let self else { return }
            lock.lock()
            inFlight -= bytes
            lock.unlock()
        }
    }

    /// The chunks sent and dropped since the last call, to say when the link was slow.
    public func takeCounts() -> (sent: Int, dropped: Int) {
        lock.lock()
        defer {
            sent = 0
            dropped = 0
            lock.unlock()
        }
        return (sent, dropped)
    }

    /// True once the headset has closed it or the link dropped. A start that
    /// waited, as for macOS to ask about the microphone, may find it so.
    public var hasClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasEnded
    }

    /// Runs once, when the headset closes the stream or the link drops. At once,
    /// if it already has.
    public func onEnd(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        guard !hasEnded else {
            lock.unlock()
            handler()
            return
        }
        endHandlers.append(handler)
        lock.unlock()
    }

    public func close() {
        channel?.close()
        datagrams?.close()
    }

    func didEnd() {
        lock.lock()
        guard !hasEnded else {
            lock.unlock()
            return
        }
        hasEnded = true
        let handlers = endHandlers
        endHandlers = []
        lock.unlock()
        handlers.forEach { $0() }
    }
}

/// The headset's end. Bytes arrive through the handler given to
/// `HeadsetLink.openSoundStream`.
public final class SoundStreamReceiver: Sendable {
    private let channel: SecureChannel?
    /// Set when the sound comes in datagrams, each sent once.
    private let datagrams: SoundDatagramReceiver?
    private let stopDatagrams: (@Sendable () -> Void)?
    public var isInDatagrams: Bool { datagrams != nil }
    /// True when it was opened on the Mac's sound port, where the Mac marks
    /// what it sends as voice. False with a Mac app too old to have one.
    public let isOnVoicePort: Bool

    /// The timer behind `keepLinkAwake`.
    private let awake = OSAllocatedUnfairLock<DispatchSourceTimer?>(initialState: nil)
    /// How often it sends while keeping the link awake.
    public static let awakeEveryMilliseconds = 20

    init(channel: SecureChannel, isOnVoicePort: Bool = false) {
        self.channel = channel
        datagrams = nil
        stopDatagrams = nil
        self.isOnVoicePort = isOnVoicePort
    }

    /// - Parameter stop: Tells the Mac to send no more.
    init(datagrams: SoundDatagramReceiver, stop: @escaping @Sendable () -> Void) {
        channel = nil
        self.datagrams = datagrams
        stopDatagrams = stop
        isOnVoicePort = false
    }

    /// In datagrams, since the last call: frames never heard, frames a later
    /// piece brought along for one that was lost, pieces that came too late to
    /// use, and pieces in all. Nil the other way.
    public func takeDatagramCounts() -> (lostFrames: Int, recoveredFrames: Int, latePieces: Int, pieces: Int)? {
        datagrams?.takeCounts()
    }

    /// In datagrams, since the last call: the long waits between pieces as
    /// they arrived, and whether they left the Mac late. Nil the other way.
    public func takeDatagramArrivals() -> SoundArrivalWatch.Report? {
        datagrams?.takeArrivals()
    }

    /// Sends the Mac a few bytes every 20 ms, which it ignores. The sound only
    /// comes this way, so a Wi-Fi radio saving power sleeps between the
    /// router's beacons and takes the sound in clumps up to 100 ms apart
    /// (measured 20 Nov 2026: 58 waits over 30 ms in 30 s, the longest 99 ms,
    /// and none while Mac Virtual Display kept the radio busy). Something to
    /// send, marked as voice like the sound, has the radio awake to take what
    /// is waiting, as both ends talking does on a call.
    public func keepLinkAwake(_ on: Bool) {
        awake.withLock { timer in
            timer?.cancel()
            timer = nil
            guard on, let channel else { return }
            let made = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            made.schedule(deadline: .now(), repeating: .milliseconds(Self.awakeEveryMilliseconds), leeway: .milliseconds(1))
            // A second ask for the stream it already has: the Mac lets it pass.
            made.setEventHandler { [channel] in channel.send(.soundStream) }
            made.resume()
            timer = made
        }
    }

    /// The way the stream comes now, for the logs.
    public var pathWords: String { channel?.pathWords ?? "datagrams, \(datagrams?.pathWords ?? "no path")" }

    public func close() {
        keepLinkAwake(false)
        channel?.close()
        stopDatagrams?()
        datagrams?.close()
    }
}
