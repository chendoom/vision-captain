// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// When the Mac listens on its cable only (20 Nov 2026).
struct CableChoiceTests {
    private func address(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) -> UInt32 { a << 24 | b << 16 | c << 8 | d }
    private let mask22: UInt32 = 0xFFFF_FC00
    private let mask16: UInt32 = 0xFFFF_0000

    @Test func aCableOnTheWiFisNetworkIsTheOnlyWayIn() {
        // A mesh network with a /22: the Wi-Fi and the cable are on it together.
        let links = [
            NetworkLink(name: "en0", kind: .wifi, address: address(10, 20, 69, 20), mask: mask22),
            NetworkLink(name: "en9", kind: .cable, address: address(10, 20, 68, 112), mask: mask22),
        ]
        #expect(CableChoice.cableSharesWiFisNetwork(links))
        #expect(CableChoice.wifiNames(links) == ["en0"])
    }

    @Test func aCableOnAnotherNetworkChangesNothing() {
        // A Developer Strap's own link beside the house's Wi-Fi.
        let links = [
            NetworkLink(name: "en0", kind: .wifi, address: address(10, 20, 69, 20), mask: mask22),
            NetworkLink(name: "en12", kind: .cable, address: address(169, 254, 3, 9), mask: mask16),
        ]
        #expect(!CableChoice.cableSharesWiFisNetwork(links))
    }

    @Test func wiFiAloneOrACableAloneChangesNothing() {
        #expect(!CableChoice.cableSharesWiFisNetwork([NetworkLink(name: "en0", kind: .wifi, address: address(10, 20, 69, 20), mask: mask22)]))
        #expect(!CableChoice.cableSharesWiFisNetwork([NetworkLink(name: "en9", kind: .cable, address: address(10, 20, 68, 112), mask: mask22)]))
        #expect(!CableChoice.cableSharesWiFisNetwork([]))
    }

    @Test func aLinkWithNoAddressYetDoesNotCount() {
        let links = [
            NetworkLink(name: "en0", kind: .wifi, address: 0, mask: 0),
            NetworkLink(name: "en9", kind: .cable, address: 0, mask: 0),
        ]
        #expect(!CableChoice.cableSharesWiFisNetwork(links))
    }

    @Test func otherLinksAreNeitherCableNorWiFi() {
        let links = [
            NetworkLink(name: "en0", kind: .wifi, address: address(10, 0, 0, 5), mask: mask16),
            NetworkLink(name: "bridge0", kind: .other, address: address(10, 0, 0, 9), mask: mask16),
        ]
        #expect(!CableChoice.cableSharesWiFisNetwork(links))
    }
}
