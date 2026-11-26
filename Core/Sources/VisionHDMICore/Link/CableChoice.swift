// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network

/// One of this Mac's network links: what kind it is, and its IPv4 address and
/// the mask of its network, as numbers.
public struct NetworkLink: Sendable, Equatable {
    public enum Kind: Sendable { case wifi, cable, other }

    public var name: String
    public var kind: Kind
    public var address: UInt32
    public var mask: UInt32

    public init(name: String, kind: Kind, address: UInt32, mask: UInt32) {
        self.name = name
        self.kind = kind
        self.address = address
        self.mask = mask
    }
}

/// Whether the Vision Pro should only be let in over this Mac's cable.
///
/// A Mac with a cable and Wi-Fi on the same network is found on both, and the
/// Vision Pro connects on either. On 20 Nov 2026 it came in over the Mac's
/// Wi-Fi with the cable plugged in: the Mac's radio stepped away about twice a
/// second, and 13% of the sound never arrived. So with both on one network the
/// Mac listens on the cable only. A cable on some other network, such as a
/// Developer Strap's own, changes nothing: the Vision Pro may not be on it.
public enum CableChoice {
    /// True when a cable is on the same network as the Wi-Fi.
    public static func cableSharesWiFisNetwork(_ links: [NetworkLink]) -> Bool {
        let usable = links.filter { $0.mask != 0 && $0.address != 0 }
        let wifi = usable.filter { $0.kind == .wifi }
        return usable.contains { cable in
            cable.kind == .cable && wifi.contains { $0.mask == cable.mask && $0.address & $0.mask == cable.address & cable.mask }
        }
    }

    /// The names of the links to keep off when only the cable is listened on.
    public static func wifiNames(_ links: [NetworkLink]) -> Set<String> {
        Set(links.filter { $0.kind == .wifi }.map(\.name))
    }

    /// This device's links now, of the kinds a network path names.
    static func links(kinds: [String: NetworkLink.Kind]) -> [NetworkLink] {
        var found: [NetworkLink] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var entry = list
        while let current = entry {
            defer { entry = current.pointee.ifa_next }
            let name = String(cString: current.pointee.ifa_name)
            guard let kind = kinds[name], let address = current.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let mask = current.pointee.ifa_netmask else { continue }
            let number: (UnsafeMutablePointer<sockaddr>) -> UInt32 = { pointer in
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            }
            found.append(NetworkLink(name: name, kind: kind, address: number(address), mask: number(mask)))
        }
        return found
    }

    static func kinds(of path: NWPath) -> [String: NetworkLink.Kind] {
        Dictionary(path.availableInterfaces.map { ($0.name, $0.type == .wifi ? NetworkLink.Kind.wifi : $0.type == .wiredEthernet ? .cable : .other) }) { first, _ in first }
    }
}
