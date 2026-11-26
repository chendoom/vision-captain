// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation
import Network
import os

// The sound sent once, with nothing sent again: each piece in a datagram of its
// own, numbered and sealed. Over the connection that resends, Mac Virtual
// Display's link made a third or more of the sound go twice, the resends queued
// behind fresh sound, and the Mac had to drop most of it (measured 20 Nov
// 2026). Here a piece that's late is simply late, and one that's lost is a few
// milliseconds of silence, as on a call.
//
// The Vision Pro listens on a port it picks and tells the Mac that port and a
// key made for the stream, over the paired connection. The Mac sends to it.

/// One piece of sound on the wire: its number in the clear, then its place in
/// the stream, copies of earlier pieces and its own samples, sealed with the
/// stream's key.
///
/// The earlier pieces go along as cover. About 3 in 1,000 packets were lost in
/// the air on a good link (20 Nov 2026), and each was a click of silence. The
/// piece before mended those, but later the same day the Vision Pro's Wi-Fi
/// leg lost two and three in a row about eight times in half a minute, and
/// once eight in a row, 22 ms. So each piece brings the ones from 1, 4 and 8
/// before it, in mono to fit the packet: every piece is sent four times over
/// 21 ms, and a gap up to that long costs nothing but a moment of mono, as
/// long as the Vision Pro holds enough sound to wait for the copies (chosen
/// over sound level with the picture, 20 Nov 2026).
enum SoundDatagram {
    /// Frames in one piece.
    static let framesEach = 128
    /// Which earlier pieces go along, counted back from this one.
    static let coverBack = [1, 4, 8]

    /// A copy of an earlier piece: where it belongs in the stream, and its sound in stereo.
    typealias Cover = (position: UInt64, pcm: Data)

    /// When the Mac's app was handed a piece's sound and when it sent the
    /// piece, on the Mac's own clock in tenths of a millisecond, wrapping. Only
    /// the gaps between pieces mean anything. They say whether a piece that
    /// arrived late left the Mac late or was held up on the way (21 Nov 2026).
    typealias Times = (got: UInt32, sent: UInt32)

    /// The Mac's clock now, as `Times` counts it.
    static func stamp(_ time: DispatchTime = .now()) -> UInt32 {
        UInt32(truncatingIfNeeded: time.uptimeNanoseconds / 100_000)
    }

    /// - Parameter covers: Earlier pieces to send along, in stereo; they go in mono.
    /// - Parameter times: When the Mac's app got this sound and when it sent it.
    static func seal(sequence: UInt64, position: UInt64, pcm: Data, covers: [Cover] = [], times: Times = (0, 0), key: SymmetricKey) -> Data? {
        var plain = Data(capacity: 17 + covers.reduce(0) { $0 + 4 + $1.pcm.count / 2 } + pcm.count)
        withUnsafeBytes(of: position.bigEndian) { plain.append(contentsOf: $0) }
        withUnsafeBytes(of: times.got.bigEndian) { plain.append(contentsOf: $0) }
        withUnsafeBytes(of: times.sent.bigEndian) { plain.append(contentsOf: $0) }
        let sent = covers.filter { $0.position < position && position - $0.position <= UInt64(UInt16.max) }.prefix(255)
        plain.append(UInt8(sent.count))
        for cover in sent {
            let sound = mono(cover.pcm)
            withUnsafeBytes(of: UInt16(position - cover.position).bigEndian) { plain.append(contentsOf: $0) }
            withUnsafeBytes(of: UInt16(sound.count / 2).bigEndian) { plain.append(contentsOf: $0) }
            plain.append(sound)
        }
        plain.append(pcm)
        guard let nonce = nonce(sequence), let box = try? ChaChaPoly.seal(plain, using: key, nonce: nonce) else { return nil }
        var out = Data(capacity: 8 + box.ciphertext.count + 16)
        withUnsafeBytes(of: sequence.bigEndian) { out.append(contentsOf: $0) }
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }

    /// Stereo sound with its two sides averaged into one.
    static func mono(_ stereo: Data) -> Data {
        var out = Data(count: stereo.count / 2)
        stereo.withUnsafeBytes { (from: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) in
                for frame in 0..<(stereo.count / 4) {
                    let left = Int(Int16(littleEndian: from.loadUnaligned(fromByteOffset: frame * 4, as: Int16.self)))
                    let right = Int(Int16(littleEndian: from.loadUnaligned(fromByteOffset: frame * 4 + 2, as: Int16.self)))
                    to.storeBytes(of: Int16((left + right) / 2).littleEndian, toByteOffset: frame * 2, as: Int16.self)
                }
            }
        }
        return out
    }

    /// Mono sound on both sides.
    static func stereo(_ mono: Data) -> Data {
        var out = Data(count: mono.count * 2)
        mono.withUnsafeBytes { (from: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) in
                for frame in 0..<(mono.count / 2) {
                    let value = from.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self)
                    to.storeBytes(of: value, toByteOffset: frame * 4, as: Int16.self)
                    to.storeBytes(of: value, toByteOffset: frame * 4 + 2, as: Int16.self)
                }
            }
        }
        return out
    }

    /// Nil for anything not sealed with this key, or cut short. The covers
    /// come back in stereo.
    static func open(_ datagram: Data, key: SymmetricKey) -> (sequence: UInt64, position: UInt64, pcm: Data, covers: [Cover], times: Times)? {
        guard datagram.count >= 8 + 17 + 16 else { return nil }
        let bytes = Data(datagram)
        let sequence = bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard let nonce = nonce(sequence),
              let box = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: bytes.dropFirst(8).dropLast(16), tag: bytes.suffix(16)),
              let opened = try? ChaChaPoly.open(box, using: key), opened.count >= 17 else { return nil }
        let plain = Data(opened)
        let position = plain.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let got = plain[8..<12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let sent = plain[12..<16].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var covers: [Cover] = []
        var offset = 17
        for _ in 0..<Int(plain[16]) {
            guard plain.count >= offset + 4 else { return nil }
            let back = UInt64(Int(plain[offset]) << 8 | Int(plain[offset + 1]))
            let coverBytes = (Int(plain[offset + 2]) << 8 | Int(plain[offset + 3])) * 2
            offset += 4
            guard plain.count >= offset + coverBytes, back <= position else { return nil }
            covers.append((position - back, stereo(plain.subdata(in: offset..<(offset + coverBytes)))))
            offset += coverBytes
        }
        return (sequence, position, plain.subdata(in: offset..<plain.count), covers, (got, sent))
    }

    /// Each piece's own number makes its nonce, so none is used twice with a key.
    private static func nonce(_ sequence: UInt64) -> ChaChaPoly.Nonce? {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: sequence.bigEndian) { bytes.append(contentsOf: $0) }
        return try? ChaChaPoly.Nonce(data: bytes)
    }
}

/// Puts pieces back in order of their place in the stream. One that follows on
/// is passed straight through. When one is missing, what comes after it is
/// held until a later piece brings its copy, or until the last piece that
/// could have brought one has come or gone by; then the gap is silence, so the
/// sound keeps its time. A piece that comes after its place has gone by is
/// left out.
public struct SoundDatagramOrder: Sendable {
    /// A gap longer than this isn't filled: the stream has jumped, as after a stall.
    public static let mostFillFrames = 9_600
    /// How far past a missing piece the stream has to get before it's given
    /// up: the end of the last piece that carries its copy.
    public static let waitFrames = ((SoundDatagram.coverBack.max() ?? 0) + 1) * SoundDatagram.framesEach

    /// The place the next sound to hand on starts at, in frames.
    private var next: UInt64?
    /// Sound past a gap, by place, waiting for the gap to be filled.
    private var held: [(position: UInt64, pcm: Data, isCopy: Bool)] = []
    /// Where the furthest piece yet heard ends.
    private var furthest: UInt64 = 0
    public private(set) var lostFrames = 0
    /// Frames from lost pieces that a later piece brought along.
    public private(set) var recoveredFrames = 0
    public private(set) var latePieces = 0

    public init() {}

    /// The sound that can be handed on now this piece has come, with silence
    /// for what was lost for good. Nil when there's none yet, or it came too late.
    public mutating func take(position: UInt64, pcm: Data, covers: [(position: UInt64, pcm: Data)] = []) -> Data? {
        let frameBytes = SoundStreamFormat.bytesPerFrame
        guard let expected = next else {
            next = position + UInt64(pcm.count / frameBytes)
            furthest = position + UInt64(pcm.count / frameBytes)
            return pcm
        }
        if position < expected { latePieces += 1 }
        for cover in covers { hold(cover.position, cover.pcm, isCopy: true, from: expected) }
        hold(position, pcm, isCopy: false, from: expected)
        furthest = max(furthest, position + UInt64(pcm.count / frameBytes))

        var out = Data()
        var place = expected
        while let first = held.first {
            if first.position < place {
                // Its place went by while it waited: part of a longer piece already handed on.
                held.removeFirst()
            } else if first.position == place {
                out.append(first.pcm)
                if first.isCopy { recoveredFrames += first.pcm.count / frameBytes }
                place += UInt64(first.pcm.count / frameBytes)
                held.removeFirst()
            } else if furthest >= place + UInt64(Self.waitFrames) {
                // No piece still to come carries it.
                let gap = Int(first.position - place)
                lostFrames += gap
                if gap <= Self.mostFillFrames { out.append(Data(count: gap * frameBytes)) }
                place = first.position
            } else {
                break
            }
        }
        next = place
        return out.isEmpty ? nil : out
    }

    /// Keeps a piece or a copy that belongs at or after `from`. A piece
    /// itself takes the place of its copy; a copy never replaces anything.
    private mutating func hold(_ position: UInt64, _ pcm: Data, isCopy: Bool, from: UInt64) {
        guard position >= from, !pcm.isEmpty else { return }
        if let index = held.firstIndex(where: { $0.position >= position }) {
            if held[index].position == position {
                if held[index].isCopy, !isCopy { held[index] = (position, pcm, false) }
            } else {
                held.insert((position, pcm, isCopy), at: index)
            }
        } else {
            held.append((position, pcm, isCopy))
        }
    }

    /// Since the last call.
    public mutating func takeCounts() -> (lostFrames: Int, recoveredFrames: Int, latePieces: Int) {
        defer {
            lostFrames = 0
            recoveredFrames = 0
            latePieces = 0
        }
        return (lostFrames, recoveredFrames, latePieces)
    }
}

/// Whose each long wait between arriving pieces was: the Mac's or the way's.
/// Each piece says when the Mac's app got its sound and when it sent it, so a
/// wait here is split into the sound reaching the app late (the capture
/// stick), the app sending it late (its timers), and the rest, between the
/// Mac and here. Pieces lost between two that came aren't a wait of anyone's:
/// what they'd have taken is left out.
public struct SoundArrivalWatch: Sendable {
    /// A wait at least this long is counted.
    public static let longMilliseconds = 30.0

    public struct Wait: Sendable, Equatable {
        /// Between two pieces arriving here.
        public var milliseconds: Int
        /// How much later than its turn the sound reached the Mac's app.
        public var stickLate: Int
        /// How much longer than usual the app then held it before sending.
        public var appLate: Int
        /// The rest: between the Mac sending and this app being handed it.
        public var wayLate: Int
        /// Pieces sent between the two that never came.
        public var missing: Int

        /// True when most of the lateness was before the piece left the Mac.
        public var isTheMacs: Bool { stickLate + appLate > wayLate }
    }

    public struct Report: Sendable, Equatable {
        public var long = 0
        public var fromMac = 0
        public var longest: Wait?
        /// Pieces that left the Mac less than 1 ms after the one before: sent
        /// back to back, which the Vision Pro's Wi-Fi loses.
        public var sentTogether = 0
        /// The longest the Mac went between sending two pieces in a row, in milliseconds.
        public var longestBetweenSends = 0
    }

    private var last: (sequence: UInt64, got: UInt32, sent: UInt32, arrived: Double)?
    private var report = Report()

    public init() {}

    /// A piece arrived. `got` and `sent` are the Mac's stamps, in tenths of a
    /// millisecond, wrapping; `arrived` is this device's clock, in seconds.
    public mutating func take(sequence: UInt64, got: UInt32, sent: UInt32, arrived: Double) {
        defer { if last.map({ sequence > $0.sequence }) ?? true { last = (sequence, got, sent, arrived) } }
        guard let last, sequence > last.sequence else { return }
        if sequence == last.sequence + 1 {
            let apart = Double(Int32(bitPattern: sent &- last.sent)) / 10
            if apart < 1 { report.sentTogether += 1 }
            report.longestBetweenSends = max(report.longestBetweenSends, Int(apart.rounded()))
        }
        let waited = (arrived - last.arrived) * 1_000
        guard waited >= Self.longMilliseconds else { return }
        let each = Double(SoundDatagram.framesEach) / SoundStreamFormat.sampleRate * 1_000
        let due = Double(sequence - last.sequence) * each
        let gotApart = Double(Int32(bitPattern: got &- last.got)) / 10
        let sentApart = Double(Int32(bitPattern: sent &- last.sent)) / 10
        let wait = Wait(
            milliseconds: Int(waited.rounded()),
            stickLate: Int((gotApart - due).rounded()),
            appLate: Int((sentApart - gotApart).rounded()),
            wayLate: Int((waited - sentApart).rounded()),
            missing: Int(sequence - last.sequence) - 1
        )
        report.long += 1
        if wait.isTheMacs { report.fromMac += 1 }
        if wait.milliseconds > report.longest?.milliseconds ?? 0 { report.longest = wait }
    }

    public mutating func takeReport() -> Report {
        defer { report = Report() }
        return report
    }
}

/// When each piece goes out, so they never leave back to back. A capture
/// session hands over four pieces' worth at once; sent together, three of
/// each four were lost between the router and the Vision Pro, a buzz over
/// all the sound, while the same pieces sent one at a time all arrived
/// (20 Nov 2026). Times are seconds on any one clock.
public struct SoundPiecePacer: Sendable {
    /// Between pieces: three quarters of a piece's own length, so four are
    /// away well before the next four come.
    public static let spacing = Double(SoundDatagram.framesEach) / SoundStreamFormat.sampleRate * 0.75
    /// No piece waits longer than this: when sound comes faster than it can
    /// be spaced, it goes closer together instead of ever further behind.
    public static let mostWait = 0.008

    private var next = -Double.infinity

    public init() {}

    /// When the next piece should go, given the time now.
    public mutating func time(now: Double) -> Double {
        let time = min(max(now, next), now + Self.mostWait)
        next = time + Self.spacing
        return time
    }
}

/// The Mac's end: cuts captured sound into pieces and sends each once, spaced out.
final class SoundDatagramSender: @unchecked Sendable {
    /// How the sound's packets are marked for the network. Voice unless the
    /// app is started with `--sound-class video`, `data` or `plain`: a trial
    /// of whether the voice mark is what makes the Vision Pro's Wi-Fi hand
    /// the sound over in clumps, which a game's picture from the PS5, not so
    /// marked, doesn't come in (26 Nov 2026).
    static let trafficClass: NWParameters.ServiceClass = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let at = arguments.firstIndex(of: "--sound-class"), at + 1 < arguments.count else { return .interactiveVoice }
        switch arguments[at + 1] {
        case "video": return .interactiveVideo
        case "data": return .responsiveData
        case "plain": return .bestEffort
        default: return .interactiveVoice
        }
    }()
    static var trafficClassWords: String {
        switch trafficClass {
        case .interactiveVoice: "voice"
        case .interactiveVideo: "video"
        case .responsiveData: "data"
        case .bestEffort: "plain"
        default: "other"
        }
    }

    private let connection: NWConnection
    private let key: SymmetricKey
    private let queue = DispatchQueue(label: "VisionHDMI.SoundDatagrams.send", qos: .userInteractive)
    private let state = OSAllocatedUnfairLock(initialState: (sequence: UInt64(0), position: UInt64(0), sent: [SoundDatagram.Cover](), pacer: SoundPiecePacer()))

    init(host: NWEndpoint.Host, port: NWEndpoint.Port, key: Data) {
        let parameters = NWParameters.udp
        // Voice traffic, as the other way of sending it is, unless a trial says otherwise.
        parameters.serviceClass = Self.trafficClass
        connection = NWConnection(host: host, port: port, using: parameters)
        self.key = SymmetricKey(data: key)
    }

    func start() {
        connection.start(queue: queue)
    }

    func send(_ pcm: Data) {
        let frameBytes = SoundStreamFormat.bytesPerFrame
        let each = SoundDatagram.framesEach * frameBytes
        var offset = 0
        let whole = pcm.count - pcm.count % frameBytes
        while offset < whole {
            let piece = pcm.subdata(in: (pcm.startIndex + offset)..<(pcm.startIndex + min(offset + each, whole)))
            let now = DispatchTime.now()
            let (sequence, position, covers, wait) = state.withLock { state in
                defer {
                    state.sequence += 1
                    state.sent.append((state.position, piece))
                    state.position += UInt64(piece.count / frameBytes)
                    let most = SoundDatagram.coverBack.max() ?? 0
                    if state.sent.count > most { state.sent.removeFirst(state.sent.count - most) }
                }
                let seconds = Double(now.uptimeNanoseconds) / 1_000_000_000
                let covers = SoundDatagram.coverBack.compactMap { back in back <= state.sent.count ? state.sent[state.sent.count - back] : nil }
                return (state.sequence, state.position, covers, state.pacer.time(now: seconds) - seconds)
            }
            // Sealed as it goes, so its stamp is when it truly left, however
            // late its timer fired. Never queued behind anything: what can't
            // go at its time doesn't go.
            let connection = connection
            let key = key
            let got = SoundDatagram.stamp(now)
            let go: @Sendable () -> Void = {
                guard let datagram = SoundDatagram.seal(sequence: sequence, position: position, pcm: piece, covers: covers, times: (got, SoundDatagram.stamp()), key: key) else { return }
                connection.send(content: datagram, completion: .idempotent)
            }
            if wait <= 0 {
                go()
            } else {
                queue.asyncAfter(deadline: now + wait, flags: .enforceQoS, execute: go)
            }
            offset += each
        }
    }

    func close() {
        connection.cancel()
    }
}

/// The Vision Pro's end: listens for the pieces and hands their sound on in order.
final class SoundDatagramReceiver: @unchecked Sendable {
    /// With nothing for this long, the stream is taken to have ended.
    static let quietSeconds = 3.0

    private let key: SymmetricKey
    private let onBytes: @Sendable (Data) -> Void
    private let onEnd: @Sendable () -> Void
    private let queue = DispatchQueue(label: "VisionHDMI.SoundDatagrams.receive", qos: .userInteractive)
    // Everything below is only touched on `queue`.
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var order = SoundDatagramOrder()
    private var lastHeard = DispatchTime.now()
    private var watch: DispatchSourceTimer?
    private var hasEnded = false
    private let counts = OSAllocatedUnfairLock(initialState: (lostFrames: 0, recoveredFrames: 0, latePieces: 0, pieces: 0))
    private let arrivals = OSAllocatedUnfairLock(initialState: SoundArrivalWatch())
    /// The way the pieces come now, for a log: the interface, as `SecureChannel.pathWords` says it.
    private let path = OSAllocatedUnfairLock(initialState: "no path yet")
    var pathWords: String { path.withLock { $0 } }

    init(key: SymmetricKey, onBytes: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable () -> Void) {
        self.key = key
        self.onBytes = onBytes
        self.onEnd = onEnd
    }

    /// Starts listening. The port to tell the Mac, or nil if it couldn't.
    func start() async -> UInt16? {
        await withCheckedContinuation { (done: CheckedContinuation<UInt16?, Never>) in
            queue.async { [self] in
                let parameters = NWParameters.udp
                parameters.serviceClass = .interactiveVoice
                guard let listener = try? NWListener(using: parameters) else {
                    done.resume(returning: nil)
                    return
                }
                self.listener = listener
                // The state comes on `queue`, one at a time; the flag says the port was told once.
                let answered = OSAllocatedUnfairLock(initialState: false)
                let answer: @Sendable (UInt16?) -> Void = { port in
                    let first = answered.withLock { was in
                        defer { was = true }
                        return !was
                    }
                    if first { done.resume(returning: port) }
                }
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    switch state {
                    case .ready:
                        answer(listener?.port?.rawValue)
                    case .failed, .cancelled:
                        answer(nil)
                        self?.finish()
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.start(queue: queue)
                lastHeard = .now()
                let watch = DispatchSource.makeTimerSource(queue: queue)
                watch.schedule(deadline: .now() + 1, repeating: 1)
                watch.setEventHandler { [weak self] in
                    guard let self else { return }
                    let quiet = Double(DispatchTime.now().uptimeNanoseconds - lastHeard.uptimeNanoseconds) / 1_000_000_000
                    if quiet > Self.quietSeconds { finish() }
                }
                watch.resume()
                self.watch = watch
            }
        }
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        let path = path
        connection.pathUpdateHandler = { new in
            let kind = new.availableInterfaces.first.map { "\($0.name) \($0.type)" } ?? "no interface"
            path.withLock { $0 = kind }
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, !hasEnded else { return }
            if let data, let piece = SoundDatagram.open(data, key: key) {
                lastHeard = .now()
                let arrived = Double(lastHeard.uptimeNanoseconds) / 1_000_000_000
                arrivals.withLock { $0.take(sequence: piece.sequence, got: piece.times.got, sent: piece.times.sent, arrived: arrived) }
                let sound = order.take(position: piece.position, pcm: piece.pcm, covers: piece.covers)
                let taken = order.takeCounts()
                counts.withLock {
                    $0.lostFrames += taken.lostFrames
                    $0.recoveredFrames += taken.recoveredFrames
                    $0.latePieces += taken.latePieces
                    $0.pieces += 1
                }
                if let sound { onBytes(sound) }
            }
            if error == nil { receive(on: connection) }
        }
    }

    /// Since the last call: frames never heard, pieces that came too late, and pieces in all.
    func takeCounts() -> (lostFrames: Int, recoveredFrames: Int, latePieces: Int, pieces: Int) {
        counts.withLock { counts in
            defer { counts = (0, 0, 0, 0) }
            return counts
        }
    }

    /// Since the last call: the long waits between pieces as they arrived, and whose they were.
    func takeArrivals() -> SoundArrivalWatch.Report {
        arrivals.withLock { $0.takeReport() }
    }

    func close() {
        queue.async { [self] in finish() }
    }

    private func finish() {
        guard !hasEnded else { return }
        hasEnded = true
        watch?.cancel()
        watch = nil
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections = []
        onEnd()
    }
}
