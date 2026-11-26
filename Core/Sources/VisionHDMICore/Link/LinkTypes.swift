// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network
import os

/// What the link does, for Console and Xcode's log, so a reconnect that didn't
/// happen can be looked into. It never holds a code, a key or a person's name:
/// only states, failures and counts.
enum LinkLog {
    static let logger = Logger(subsystem: "dev.chendoom.visionhdmi", category: "link")

    static func words(_ state: LinkState) -> String {
        switch state {
        case .notPaired: "not paired"
        case .searching: "searching"
        case .connecting: "connecting"
        case .connected: "connected"
        case .failed(let failure): "failed: \(failure.rawValue)"
        }
    }
}

/// The Bonjour services.
public enum LinkService {
    /// Paired devices, using the long-term key.
    public static let paired = "_visionhdmi._tcp"
    /// Open only during a pairing window.
    public static let pairing = "_vhdmi-pair._tcp"
    /// A Vision Pro with Vision HDMI open and not connected. An announcement
    /// only: see `HeadsetPresence`.
    public static let presence = "_vhdmi-here._tcp"
}

/// Why the link isn't working. Get the plain words with `message(in:)`.
public enum LinkFailure: String, Error, Sendable, Codable, CaseIterable {
    /// From pairing by a typed code, before pairing by comparing codes. Kept
    /// so results written by older builds still read.
    case wrongCode
    case tooManyWrongCodes
    /// A person said the codes differ, or stopped pairing on the other device.
    case pairingStopped
    case pairingTimedOut
    case pairingNotOpen
    case couldNotReach
    case connectionLost
    case keyRejected
    case versionMismatch
    case localNetworkDenied
    case listenerFailed
    /// The Mac couldn't open pairing. Nothing retries this, unlike `listenerFailed`.
    case couldNotStartPairing
    case keyStorageFailed
    case notConnected
    case testAlreadyRunning
    case testFailed

    /// Plain words from the catalogue, so they can change with no release.
    public func message(in catalogue: Catalogue) -> String {
        catalogue.wording.linkFailures[rawValue] ?? catalogue.wording.linkFailureFallback
    }
}

/// The link's visible state.
public enum LinkState: Sendable, Equatable {
    case notPaired
    case searching
    case connecting
    case connected(LinkPeer)
    case failed(LinkFailure)
}

/// The device at the other end of a connection.
public struct LinkPeer: Sendable, Equatable, Identifiable {
    /// New for each connection, so a reconnect gets a new id.
    public let id: UUID
    public let role: LinkRole
    /// A model name for showing on screen. Never a person's device name.
    public let name: String
    /// On the Mac: the public id of the key this headset connected with, which
    /// is its own. See `HostLink.pairedHeadsets`. Nil on the headset.
    public let pairingID: String?

    init(id: UUID, role: LinkRole, name: String, pairingID: String? = nil) {
        self.id = id
        self.role = role
        self.name = name
        self.pairingID = pairingID
    }
}

/// A headset paired with this Mac, by the public id of its key.
public struct PairedHeadset: Sendable, Equatable, Identifiable {
    public let id: String
    /// Paired before each headset had a key of its own: it shares one key
    /// with any other headset paired then, and they are forgotten together.
    public let sharesOldKey: Bool
    public let isConnected: Bool

    public init(id: String, sharesOldKey: Bool, isConnected: Bool) {
        self.id = id
        self.sharesOldKey = sharesOldKey
        self.isConnected = isConnected
    }
}

/// A Mac offering to pair, from a Bonjour search.
public struct DiscoveredMac: Sendable, Hashable, Identifiable {
    public let name: String
    let endpoint: NWEndpoint

    public var id: String { name }

    /// A Mac that isn't there, for screenshots of the pairing screens.
    public static func sample(name: String) -> DiscoveredMac {
        DiscoveredMac(name: name, endpoint: .hostPort(host: "127.0.0.1", port: 1))
    }
}

/// What a link reports. Read `events` in one place, on one task.
public enum LinkEvent: Sendable {
    case stateChanged(LinkState)
    /// The Mac's pairing window opened, or closed with nil.
    case pairingWindowChanged(PairingWindow?)
    /// Nil means it worked.
    case pairingFinished(LinkFailure?)
    case macsFound([DiscoveredMac])
    /// The peer's facts arrived or changed. Combine them with `SetupFacts.merging(peer:)`.
    case peerFactsChanged(LinkPeer, SetupFacts)
    case testResultsReceived(TestResults)
    case networkTestStarted
    case networkTestFinished(NetworkTestResult)
    case networkTestFailed(LinkFailure)
    /// The Mac asked the headset to show something. Only a headset gets this.
    case headsetRequestChanged(HeadsetRequest)
    /// The Mac handed over its Remote Play sign-in and pairings. Never log the text.
    case remotePlayHandover(String)
}

/// The two ports a Mac listens on when Bonjour isn't in use.
public struct LinkPorts: Sendable, Equatable {
    public let paired: UInt16
    public let pairing: UInt16

    public init(paired: UInt16, pairing: UInt16) {
        self.paired = paired
        self.pairing = pairing
    }

    /// For `--listen-port`: pairing is always on the next port up.
    public init(fixedPort port: UInt16) {
        self.init(paired: port, pairing: port + 1)
    }
}

/// How a Mac makes itself reachable.
public enum LinkDiscovery: Sendable, Equatable {
    case bonjour
    /// No Bonjour. Uses this port and the next one, or any free ports for 0.
    case fixedPort(UInt16)
}

extension NWError {
    /// Bonjour's refusal when Local Network access was turned off (`kDNSServiceErr_PolicyDenied`).
    var isLocalNetworkDenied: Bool {
        if case .dns(let code) = self { return code == -65570 }
        return false
    }

    /// Bonjour's refusal for an app not allowed to use it at all, such as an
    /// unsigned build (`kDNSServiceErr_NoAuth`). Retrying can't fix it.
    var isNotAuthorized: Bool {
        if case .dns(let code) = self { return code == -65555 }
        return false
    }
}
