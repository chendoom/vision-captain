// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network
import Security

/// TLS settings for every connection. Both ends hold the same key.
enum SecureTransport {
    /// `TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`. Apple's peer-to-peer sample
    /// uses a plain PSK suite. This one adds an elliptic-curve exchange, so a
    /// recording of a connection is no use to someone who learns the key later.
    ///
    /// A paired connection's key is the long-term key, 256 random bits, which
    /// proves each end to the other. A pairing connection's key is public and
    /// proves nothing: there the proof is the code a person compares on both
    /// screens. See `PairingExchange`.
    static let cipherSuite: UInt16 = 0xCCAC

    /// - Parameter reusesPort: Lets a fixed port come back straight after a restart.
    ///   A connection going out, or a listener on a port the system picks, has no
    ///   use for that.
    static func parameters(key: Data, identity: String, reusesPort: Bool = false) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_add_pre_shared_key(options, dispatchData(key) as __DispatchData, dispatchData(Data(identity.utf8)) as __DispatchData)
        if let suite = tls_ciphersuite_t(rawValue: cipherSuite) {
            sec_protocol_options_append_tls_ciphersuite(options, suite)
        }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3

        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.allowLocalEndpointReuse = reusesPort
        return parameters
    }

    private static func dispatchData(_ data: Data) -> DispatchData {
        data.withUnsafeBytes { DispatchData(bytes: $0) }
    }
}

/// One TLS connection. It reports through one ordered callback.
///
/// `@unchecked Sendable` because `decoder` and `hasFinished` are only touched on
/// `queue`, and `NWConnection` is safe to call from anywhere.
final class SecureChannel: @unchecked Sendable {
    enum Event: Sendable {
        case ready
        case message(LinkMessage)
        case closed(LinkFailure?)
    }

    enum Receiving: Sendable {
        case framed
        /// Counts bytes without keeping them, for the network test.
        case raw(@Sendable (Int) -> Void)
        /// Hands over the bytes as they come, for the sound stream.
        case data(@Sendable (Data) -> Void)
    }

    let queue: DispatchQueue

    private let connection: NWConnection
    private let receiving: Receiving
    private let greeting: LinkMessage?
    private let onEvent: @Sendable (Event) -> Void
    private var decoder = FrameDecoder()
    private var hasFinished = false
    private var addressRetries = 0

    /// - Parameter greeting: Sent as soon as the connection is ready.
    init(
        connection: NWConnection,
        receiving: Receiving = .framed,
        greeting: LinkMessage? = nil,
        queue: DispatchQueue = DispatchQueue(label: "VisionHDMI.SecureChannel"),
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.receiving = receiving
        self.greeting = greeting
        self.onEvent = onEvent
    }

    /// The local link this connection uses, such as `en0` or the strap's `anri2`.
    /// The way the connection goes now, for a log: its interface, and whether
    /// the system calls it costly or held back.
    var pathWords: String {
        guard let path = connection.currentPath else { return "no path" }
        let kind = path.availableInterfaces.first.map { "\($0.name) \($0.type)" } ?? "no interface"
        return kind + (path.isExpensive ? ", expensive" : "") + (path.isConstrained ? ", constrained" : "") + (path.status == .satisfied ? "" : ", \(path.status)")
    }

    var interfaceName: String? {
        connection.currentPath?.availableInterfaces.first?.name
    }

    /// The other end's address, once connected.
    var remoteHost: NWEndpoint.Host? {
        guard case .hostPort(let host, _) = connection.currentPath?.remoteEndpoint else { return nil }
        return host
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            handle(state)
        }
        connection.start(queue: queue)
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            if let greeting { send(greeting) }
            onEvent(.ready)
            receiveNext()
        case .waiting(.posix(.EADDRINUSE)) where addressRetries < Self.maximumAddressRetries:
            // With both ends on one machine, the system can briefly report this while
            // many connections open and close. It clears by itself, and a pairing or
            // a test's data connection has no other retry.
            addressRetries += 1
            queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
                if !hasFinished { connection.restart() }
            }
        case .waiting(let error), .failed(let error):
            // A connection left waiting retries forever, and that hides a wrong key.
            // The link does its own retrying.
            finish(Self.failure(for: error))
        case .cancelled:
            finish(nil)
        default:
            break
        }
    }

    private static let maximumAddressRetries = 5

    /// TLS errors that mean the keys don't match: the other end doesn't know this
    /// key's id (`errSSLUnknownPSKIdentity`), or the key itself is wrong
    /// (`errSSLBadRecordMac`, `errSSLPeerBadRecordMac` and the decryption
    /// failures). These are what a wrong key gave in the loopback tests.
    static let keyMismatchStatuses: Set<OSStatus> = [-9864, -9846, -9820, -9845, -9821]

    /// Only a key that doesn't match stops the link retrying. Any other TLS
    /// error, such as a connection cut off mid-handshake when a network changes,
    /// is worth another try.
    static func failure(for error: NWError) -> LinkFailure {
        if case .tls(let status) = error {
            return keyMismatchStatuses.contains(status) ? .keyRejected : .couldNotReach
        }
        return error.isLocalNetworkDenied ? .localNetworkDenied : .couldNotReach
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) { [self] data, _, isComplete, error in
            guard !hasFinished else { return }
            if let data, !data.isEmpty {
                guard process(data) else { return }
            }
            if isComplete {
                if case .framed = receiving { finish(.connectionLost) } else { finish(nil) }
            } else if error != nil {
                finish(.connectionLost)
            } else {
                receiveNext()
            }
        }
    }

    /// False if the connection had to be closed.
    private func process(_ data: Data) -> Bool {
        switch receiving {
        case .raw(let onBytes):
            onBytes(data.count)
            return true
        case .data(let onData):
            onData(data)
            return true
        case .framed:
            do {
                for payload in try decoder.feed(data) {
                    // A message type from a newer app is skipped, not fatal.
                    if let message = LinkFraming.message(from: payload) {
                        onEvent(.message(message))
                    }
                }
                return true
            } catch {
                finish(.connectionLost)
                return false
            }
        }
    }

    private func finish(_ failure: LinkFailure?) {
        guard !hasFinished else { return }
        hasFinished = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        onEvent(.closed(failure))
    }

    func send(_ message: LinkMessage, completion: (@Sendable (Bool) -> Void)? = nil) {
        guard let frame = try? LinkFraming.frame(message) else {
            completion?(false)
            return
        }
        connection.send(content: frame, completion: .contentProcessed { error in
            completion?(error == nil)
        })
    }

    /// The cipher suite in use, once connected.
    var negotiatedCipherSuite: UInt16? {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata).rawValue
    }

    func sendRaw(_ data: Data, completion: @escaping @Sendable (Bool) -> Void) {
        connection.send(content: data, completion: .contentProcessed { error in
            completion(error == nil)
        })
    }

    /// Closes gracefully: everything already sent still arrives, then the other
    /// end sees the stream finish. Half-closing doesn't work here, because through
    /// TLS the receiver never sees `isComplete`.
    func close() {
        queue.async { [self] in
            finish(nil)
        }
    }
}
