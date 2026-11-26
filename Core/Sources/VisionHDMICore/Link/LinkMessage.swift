// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// Which side of the link a device is on. The Mac is always the host.
public enum LinkRole: String, Codable, Sendable {
    case mac, headset
}

/// Everything the two apps say to each other, sent as length-prefixed JSON.
///
/// `runNetworkTest` has two uses. On the control connection it asks the headset
/// to start a test. As the first message on a new connection, it marks that
/// connection as the test's data connection.
public enum LinkMessage: Codable, Sendable, Equatable {
    case hello(protocolVersion: Int, role: LinkRole, facts: SetupFacts)
    /// Pairing, step 1, from the Vision Pro: a hash of its one-time public key
    /// and random number. See `PairingExchange`.
    case pairingCommit(Data)
    /// Step 2, from the Mac: its one-time public key and random number.
    case pairingOffer(publicKey: Data, nonce: Data)
    /// Step 3, from the Vision Pro: what it committed to in step 1.
    case pairingReveal(publicKey: Data, nonce: Data)
    /// The person in the Vision Pro said the codes match. Only for the Mac to
    /// show: it proves nothing, and the Mac's own person must still say so.
    case pairingMatch
    /// The long-term key, sealed for the Vision Pro's one-time key. Sent once,
    /// after the person at the Mac said the codes match.
    case pairingKey(Data)
    case factsUpdate(SetupFacts)
    case ping(UInt64)
    case pong(UInt64)
    case runNetworkTest(NetworkTestRequest)
    case networkTestResult(NetworkTestResult)
    case testResult(TestResults)
    /// What the Mac asks the headset to show, such as a test asked for on the
    /// Mac. Sent on every change, and again whenever a headset connects.
    case headsetRequest(HeadsetRequest)
    /// As the first message on a new connection: the headset asks for the
    /// capture card's sound. The Mac then sends raw PCM on it, in `SoundStreamFormat`.
    case soundStream
    /// On the paired connection: the headset asks for the sound in datagrams,
    /// each sent once, to this port on it, sealed with this key. See
    /// `SoundDatagram`. A Mac app that doesn't know it skips it.
    case soundDatagrams(port: UInt16, key: Data)
    /// The headset wants no more of them.
    case soundDatagramsStop
    /// From the Mac, when the person asks there: its Remote Play sign-in,
    /// consoles and pairing keys, as the text Remote Play keeps, so the
    /// headset needn't sign in and pair again. It holds secrets, so it only
    /// ever travels on the paired connection, and must not be logged. An app
    /// that doesn't know it skips it.
    case remotePlayHandover(String)
    /// The headset's answer to `remotePlayHandover`: whether it took it. It
    /// can't while it is playing, pairing or signing in.
    case remotePlayHandoverTaken(Bool)
}

/// What the Mac asks the headset to show. The headset app only points back to
/// the Mac, except when the Mac asks for a test done in the headset.
public enum HeadsetRequest: Codable, Sendable, Equatable {
    /// "Your setup is on your Mac."
    case none
    case sharpnessTest
    case smoothnessTest
    /// Run the Vision Pro's own internet test. It needs no screen of its own.
    case internetTest

    /// Short words for a debug log.
    public var name: String {
        switch self {
        case .none: "none"
        case .sharpnessTest: "sharpnessTest"
        case .smoothnessTest: "smoothnessTest"
        case .internetTest: "internetTest"
        }
    }
}

/// A frame is a `UInt32` big-endian length, then that many bytes of JSON.
public enum LinkFraming {
    /// Anything longer is rejected.
    public static let maximumMessageBytes = 8 * 1024 * 1024
    static let headerBytes = 4

    public enum FrameError: Error, Equatable {
        case tooLarge
    }

    public static func frame(_ payload: Data) throws(FrameError) -> Data {
        guard payload.count <= maximumMessageBytes else { throw .tooLarge }
        var frame = Data(capacity: headerBytes + payload.count)
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    public static func frame(_ message: LinkMessage) throws -> Data {
        try frame(JSONEncoder().encode(message))
    }

    /// Just enough of a hello to learn who's calling and which version they speak.
    private struct HelloHeader: Decodable {
        struct Body: Decodable {
            let protocolVersion: Int
            let role: String?
        }

        let hello: Body
    }

    /// Nil for a message this build can't read, which is skipped rather than fatal.
    ///
    /// A hello is the exception. A newer app's facts may not decode here, and
    /// skipping its hello would hide the very version difference it carries. So its
    /// version and role still come through, with empty facts.
    public static func message(from payload: Data) -> LinkMessage? {
        let decoder = JSONDecoder()
        if let message = try? decoder.decode(LinkMessage.self, from: payload) { return message }
        guard let header = try? decoder.decode(HelloHeader.self, from: payload) else { return nil }
        let role = header.hello.role.flatMap(LinkRole.init(rawValue:)) ?? .headset
        return .hello(protocolVersion: header.hello.protocolVersion, role: role, facts: SetupFacts())
    }
}

/// Turns a stream of bytes back into whole frames. An oversized frame is
/// rejected from its header alone, before any of its body is held in memory.
public struct FrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    /// Adds bytes and returns every frame now complete.
    public mutating func feed(_ bytes: Data) throws(LinkFraming.FrameError) -> [Data] {
        buffer.append(bytes)
        var frames: [Data] = []
        while buffer.count >= LinkFraming.headerBytes {
            let start = buffer.startIndex
            let length = buffer[start..<(start + LinkFraming.headerBytes)].reduce(0) { ($0 << 8) | Int($1) }
            guard length <= LinkFraming.maximumMessageBytes else {
                buffer = Data()
                throw .tooLarge
            }
            let end = start + LinkFraming.headerBytes + length
            guard buffer.count >= LinkFraming.headerBytes + length else { break }
            frames.append(Data(buffer[(start + LinkFraming.headerBytes)..<end]))
            buffer = Data(buffer[end...])
        }
        return frames
    }
}
