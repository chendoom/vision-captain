// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
import os

@testable import RemotePlayKit

@Suite struct RemotePlayTriggerEffectTests {
    @Test func unknownModesAndTheOffModeTurnTheTriggerOff() {
        #expect(RemotePlayTriggerEffect(mode: 0x05, parameters: []).action == .off)
        #expect(RemotePlayTriggerEffect(mode: 0x00, parameters: [9, 9, 9]).action == .off)
        #expect(RemotePlayTriggerEffect(mode: 0xFC, parameters: [1, 2, 3]).action == .off)
    }

    @Test func simpleFeedbackResistsFromAPosition() {
        #expect(RemotePlayTriggerEffect(mode: 0x01, parameters: [51, 255]).action == .feedback(start: 0.2, strength: 1))
        // No strength is no effect.
        #expect(RemotePlayTriggerEffect(mode: 0x01, parameters: [51, 0]).action == .off)
    }

    @Test func zonedFeedbackReadsThreeBitsAZone() {
        // Zones 0 and 9 on: zone 0 at strength 8 of 8 (bits 111), zone 9 at 1 of 8 (bits 000).
        let effect = RemotePlayTriggerEffect(mode: 0x21, parameters: [0b0000_0001, 0b0000_0010, 0b0000_0111, 0, 0, 0])
        guard case .zonedFeedback(let strengths) = effect.action else {
            Issue.record("not zoned feedback")
            return
        }
        #expect(strengths.count == 10)
        #expect(strengths[0] == 1 && strengths[9] == 0.125)
        #expect(strengths[1...8].allSatisfy { $0 == 0 })
    }

    @Test func aWeaponRunsBetweenItsTwoMarkedZones() {
        // Zones 2 and 5 marked, strength byte 7 is 8 of 8.
        let effect = RemotePlayTriggerEffect(mode: 0x25, parameters: [0b0010_0100, 0, 7])
        #expect(effect.action == .weapon(start: 2.0 / 9, end: 5.0 / 9, strength: 1))
        // One zone alone is no weapon.
        #expect(RemotePlayTriggerEffect(mode: 0x25, parameters: [0b0000_0100, 0, 7]).action == .off)
    }

    @Test func zonedVibrationCarriesItsFrequency() {
        let effect = RemotePlayTriggerEffect(mode: 0x26, parameters: [0b0000_0010, 0, 0b0011_1000, 0, 0, 0, 0, 0, 255])
        guard case .zonedVibration(let amplitudes, let frequency) = effect.action else {
            Issue.record("not zoned vibration")
            return
        }
        #expect(amplitudes[1] == 1 && amplitudes[0] == 0 && frequency == 1)
    }
}

@Suite struct RemotePlaySavedTextTests {
    static let heading = "vision-captain-remote-play 1"

    @Test func theIncomingSideWinsAndTheRestIsKept() {
        let mine = "\(Self.heading)\nhome 42 53616d\nconsole aabbccddeeff 3 3 4d696e65 -\nconsole 001122334455 3 3 4f6c64 -\npairing 42 001122334455 00 00 2 -\n"
        let theirs = "\(Self.heading)\npsn 42 53616d - - - - - - - - - - - - - - - - - -\nconsole 001122334455 3 3 4e6577 192.0.2.2\npairing 42 001122334455 11 11 2 -\n"
        let merged = RemotePlay.merging(saved: mine, with: theirs)
        let lines = merged.split(separator: "\n").map(String.init)
        #expect(lines.first == Self.heading)
        // Signed in replaces known by id alone: one person, not two.
        #expect(lines.filter { $0.hasPrefix("psn 42") }.count == 1)
        #expect(!lines.contains { $0.hasPrefix("home 42") })
        // My other console stays; the shared one takes the incoming name, address and keys.
        #expect(lines.contains("console aabbccddeeff 3 3 4d696e65 -"))
        #expect(lines.contains("console 001122334455 3 3 4e6577 192.0.2.2"))
        #expect(lines.contains("pairing 42 001122334455 11 11 2 -"))
        #expect(lines.filter { $0.hasPrefix("pairing") }.count == 1)
        // People, then consoles, then pairings.
        #expect(lines.map { String($0.prefix { $0 != " " }) }.dropFirst() == ["psn", "console", "console", "pairing"])
    }

    @Test func nothingOfMineOrAnotherFormatGivesTheIncomingTextAlone() {
        let theirs = "\(Self.heading)\nhome 7 41\n"
        #expect(RemotePlay.merging(saved: nil, with: theirs) == theirs)
        #expect(RemotePlay.merging(saved: "some other format\nhome 9 42\n", with: theirs) == theirs)
    }
}

@Suite struct RemotePlaySoundFormatTests {
    @Test func surroundGetsALayout() throws {
        #expect(RemotePlaySound.format(channels: 2, rate: 48_000)?.channelCount == 2)
        #expect(RemotePlaySound.format(channels: 6, rate: 48_000)?.channelCount == 6)
        #expect(RemotePlaySound.format(channels: 8, rate: 48_000)?.channelCount == 8)
    }

    /// A bare closure kept in a lock grew by a wrapper on every read, until
    /// calling it overflowed the stack after a minute or two of rumble.
    @Test func aHandlerKeptInALockCostsTheSameStackOnEveryCall() {
        let depths = OSAllocatedUnfairLock(initialState: [UInt]())
        let kept = OSAllocatedUnfairLock<Handler<Int>?>(initialState: nil)
        let handler = Handler<Int> { _ in
            var marker = 0
            let here = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
            depths.withLock { $0.append(here) }
        }
        kept.withLock { $0 = handler }
        for call in 0..<2_000 { kept.withLock { $0 }?.call(call) }
        let seen = depths.withLock { $0 }
        #expect(seen.count == 2_000)
        #expect(seen.first == seen.last)
    }
}
