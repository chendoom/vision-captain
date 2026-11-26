// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization
import Testing

@testable import RemotePlayKit

/// The core opens once for the process, so every test opens it the same way,
/// keeping what it saves in memory.
enum TestCore {
    static let saved = Mutex<String?>(nil)
    static let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("remote-play-tests-\(UUID().uuidString)")

    static func open() -> Bool {
        RemotePlay.open(
            directory: directory,
            saved: RemotePlaySavedState(load: { nil }, save: { text in saved.withLock { $0 = text } }))
    }
}

@Suite struct RemotePlayTests {
    @Test func coreReportsItsVersion() {
        #expect(RemotePlay.coreVersion.hasPrefix("2."))
    }

    @Test func subnetIsNoWiderThanTwentyFourBits() {
        // Addresses from the ranges kept for documentation (RFC 5737).
        // 198.51.100.112 on a /22: the /24 the address itself is in.
        #expect(RemotePlay.subnet(host: 0xC633_6470, mask: 0xFFFF_FC00) == "198.51.100.0/24")
        #expect(RemotePlay.subnet(host: 0xC000_0205, mask: 0xFFFF_FF00) == "192.0.2.0/24")
        #expect(RemotePlay.subnet(host: 0xCB00_7105, mask: 0xFFFF_FFF0) == "203.0.113.0/28")
        #expect(RemotePlay.subnet(host: 0xCB00_7105, mask: 0xFFFF_FFFF) == "203.0.113.5/32")
    }

    @Test func linkLocalAddressesAreLeftOut() {
        #expect(RemotePlay.subnet(host: 0xA9FE_0102, mask: 0xFFFF_0000) == nil)
    }

    @Test func coreOpensAndASearchStopsWhenDropped() async throws {
        #expect(TestCore.open())
        // Whatever the network holds, the search must report a first view and
        // end cleanly when its stream is dropped.
        var views = 0
        for try await _ in RemotePlay.search() {
            views += 1
            break
        }
        #expect(views == 1)
    }

    @Test func aBadSubnetIsRefused() async {
        #expect(TestCore.open())
        await #expect(throws: RemotePlaySearchError.invalidSubnet) {
            for try await _ in RemotePlay.search(subnets: ["not a network"]) {}
        }
    }

    @Test func aPlayerIsAddedByNumberOrBase64AndSaved() throws {
        #expect(TestCore.open())
        let player = try #require(RemotePlay.addPlayer(accountID: " 1234567890123456789 ", name: "Sam"))
        #expect(player.account == 1_234_567_890_123_456_789)
        // The same eight bytes, low byte first, as other Remote Play apps show them.
        var number = UInt64(1_234_567_890_123_456_789).littleEndian
        let base64 = withUnsafeBytes(of: &number) { Data($0).base64EncodedString() }
        #expect(RemotePlay.addPlayer(accountID: base64, name: "Sam") == player)
        #expect(RemotePlay.addPlayer(accountID: "not an id", name: "Sam") == nil)
        #expect(RemotePlay.addPlayer(accountID: "0", name: "Sam") == nil)
        // "Sam" in hex, on the player's line of the saved text.
        let saved = try #require(TestCore.saved.withLock { $0 })
        #expect(saved.contains("home 1234567890123456789 53616d"))
    }

    @Test func pairingAndPlayingAnUnknownConsoleAreRefused() async throws {
        #expect(TestCore.open())
        let player = try #require(RemotePlay.addPlayer(accountID: "42", name: "Sam"))
        #expect(await RemotePlay.pair(player, consoleID: "001122334455", code: "12345678") == .unknownConsole)
        #expect(await RemotePlay.pair(RemotePlayPlayer(account: 7), consoleID: "001122334455", code: "12345678") == .unknownPlayer)
        await #expect(throws: RemotePlayStartError.unknownConsole) {
            _ = try await RemotePlaySession.start(player, consoleID: "001122334455") { _ in true }
        }
    }
}
