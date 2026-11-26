// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// How a Mac reads its keys. These never touch the real Keychain.
@Suite struct KeyStoreTests {
    private let host = StoredPairingKey(id: "host", key: Data(repeating: 1, count: 32))

    @Test func aKeyOnlyInTheLoginKeychainIsFound() {
        // A Mac build without the entitlement saves there, and reading the data
        // protection Keychain only finds nothing. Missing it made a new key at
        // every pairing, so a headset could never reconnect after a relaunch.
        #expect(KeychainKeyStore.merge(protected: [], login: [host]) == [host])
    }

    @Test func theDataProtectionCopyWinsWhenBothHaveOne() {
        let newer = StoredPairingKey(id: "host", key: Data(repeating: 2, count: 32))
        #expect(KeychainKeyStore.merge(protected: [newer], login: [host]) == [newer])
    }

    @Test func differentKeysAreAllKept() {
        let other = StoredPairingKey(id: "other", key: Data(repeating: 3, count: 32))
        #expect(KeychainKeyStore.merge(protected: [other], login: [host]) == [other, host])
    }
}
