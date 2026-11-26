// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import VCRemotePlay

/// Whether a console is on, resting, or not answering.
public enum RemotePlayPresence: String, Sendable, Codable {
    case unknown
    /// On and ready to play.
    case on
    /// In rest mode: it can be woken once paired.
    case resting
    /// Known, but it has stopped answering.
    case notNearby

    init(_ presence: vcrp_presence) {
        switch presence {
        case VCRP_PRESENCE_READY: self = .on
        case VCRP_PRESENCE_REST_MODE: self = .resting
        case VCRP_PRESENCE_NOT_NEARBY: self = .notNearby
        default: self = .unknown
        }
    }
}

/// One PS5 or PS4 found on the home network.
public struct RemotePlayConsole: Identifiable, Hashable, Sendable, Codable {
    /// The console's MAC address, as twelve hex digits.
    public var id: String
    public var name: String
    /// The address it last answered from, if any.
    public var address: String?
    /// The game it reported running, if any.
    public var runningTitle: String?
    public var isPS5: Bool
    public var isPaired: Bool
    public var presence: RemotePlayPresence

    public init(
        id: String, name: String, address: String? = nil, runningTitle: String? = nil,
        isPS5: Bool = true, isPaired: Bool = false, presence: RemotePlayPresence = .unknown
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.runningTitle = runningTitle
        self.isPS5 = isPS5
        self.isPaired = isPaired
        self.presence = presence
    }

    init(_ console: vcrp_console) {
        var console = console
        func text<T>(_ field: inout T) -> String {
            withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        let address = text(&console.address)
        let title = text(&console.running_title)
        self.init(
            id: text(&console.hardware_id), name: text(&console.name),
            address: address.isEmpty ? nil : address, runningTitle: title.isEmpty ? nil : title,
            isPS5: console.is_ps5, isPaired: console.is_paired, presence: RemotePlayPresence(console.presence))
    }
}

/// What a running search of the home network sees now.
public struct RemotePlayNetworkView: Equatable, Sendable {
    /// The consoles answering, in name order.
    public var consoles: [RemotePlayConsole]
    /// Whether the device has a network the search can use.
    public var networkAvailable: Bool
    /// Whether the system refused to let the search send, as it does before
    /// local network access is allowed.
    public var permissionDenied: Bool

    public init(consoles: [RemotePlayConsole] = [], networkAvailable: Bool = true, permissionDenied: Bool = false) {
        self.consoles = consoles
        self.networkAvailable = networkAvailable
        self.permissionDenied = permissionDenied
    }
}

/// Why a search of the home network ended by itself.
public enum RemotePlaySearchError: Error, Equatable, Sendable {
    /// The core isn't open: `RemotePlay.open` failed or wasn't called.
    case coreClosed
    case invalidSubnet
    /// Another search with different networks is running.
    case busy
    case network
    /// The system refused local network access.
    case permissionDenied
    case notAvailable

    init?(_ result: vcrp_search_result) {
        switch result {
        case VCRP_SEARCH_STOPPED: return nil
        case VCRP_SEARCH_CORE_CLOSED: self = .coreClosed
        case VCRP_SEARCH_INVALID_SUBNET: self = .invalidSubnet
        case VCRP_SEARCH_BUSY: self = .busy
        case VCRP_SEARCH_NETWORK: self = .network
        case VCRP_SEARCH_PERMISSION_DENIED: self = .permissionDenied
        default: self = .notAvailable
        }
    }
}
