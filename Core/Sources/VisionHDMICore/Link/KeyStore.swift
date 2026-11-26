// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Security
import Synchronization

/// A stored long-term key. Printing one leaves the key out.
public struct StoredPairingKey: Sendable, Equatable, CustomStringConvertible {
    public let id: String
    public let key: Data

    public init(id: String, key: Data) {
        self.id = id
        self.key = key
    }

    public var description: String { "StoredPairingKey(\(id))" }
}

/// Where long-term keys live. The apps use `KeychainKeyStore`. Tests use
/// `InMemoryKeyStore`, so they never touch the person's real Keychain.
public protocol PairingKeyStore: Sendable {
    func allKeys() throws -> [StoredPairingKey]
    func save(_ key: StoredPairingKey) throws
    func deleteKey(id: String) throws
}

/// Keys held in memory only. For tests and previews.
public final class InMemoryKeyStore: PairingKeyStore {
    private let keys = Mutex<[String: Data]>([:])

    public init() {}

    public func allKeys() throws -> [StoredPairingKey] {
        keys.withLock { $0.map { StoredPairingKey(id: $0.key, key: $0.value) } }
    }

    public func save(_ key: StoredPairingKey) throws {
        keys.withLock { $0[key.id] = key.key }
    }

    public func deleteKey(id: String) throws {
        keys.withLock { $0[id] = nil }
    }
}

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

/// Keeps long-term keys in the Keychain, on this device only. They never sync.
///
/// It uses the data protection Keychain where the app's signing allows it. A Mac
/// build without that entitlement falls back to the login Keychain. Only adding
/// says so: reading the data protection Keychain there just finds nothing. So a
/// Mac always reads both, or it would never find the key it saved, and would
/// make a new one at every pairing.
public struct KeychainKeyStore: PairingKeyStore {
    private let service: String

    public init(service: String = "app.visionhdmi.pairing") {
        self.service = service
    }

    private func query(account: String? = nil, dataProtection: Bool) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
        ]
        if let account { query[kSecAttrAccount] = account }
        if dataProtection { query[kSecUseDataProtectionKeychain] = true }
        return query
    }

    /// Runs an operation, retrying without data protection where the Mac build lacks it.
    private func withKeychain<T>(_ body: (_ dataProtection: Bool) throws -> T) throws -> T {
        do {
            return try body(true)
        } catch let error as KeychainError where error.status == errSecMissingEntitlement {
            #if os(macOS)
            return try body(false)
            #else
            throw error
            #endif
        }
    }

    public func allKeys() throws -> [StoredPairingKey] {
        #if os(macOS)
        let protected = try keys(dataProtection: true, missingEntitlementMeansNone: true)
        return Self.merge(protected: protected, login: try keys(dataProtection: false))
        #else
        return try keys(dataProtection: true)
        #endif
    }

    /// Both Keychains' keys, the data protection copy first where both hold one.
    static func merge(protected: [StoredPairingKey], login: [StoredPairingKey]) -> [StoredPairingKey] {
        let ids = Set(protected.map(\.id))
        return protected + login.filter { !ids.contains($0.id) }
    }

    private func keys(dataProtection: Bool, missingEntitlementMeansNone: Bool = false) throws -> [StoredPairingKey] {
        do {
            return try readKeys(dataProtection: dataProtection)
        } catch let error as KeychainError where missingEntitlementMeansNone && error.status == errSecMissingEntitlement {
            return []
        }
    }

    private func readKeys(dataProtection: Bool) throws -> [StoredPairingKey] {
        // Attributes first and each key afterwards, because the login Keychain
        // can't return key data for several items in one call.
        var listQuery = query(dataProtection: dataProtection)
        listQuery[kSecMatchLimit] = kSecMatchLimitAll
        listQuery[kSecReturnAttributes] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(listQuery as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        let items = found as? [[CFString: Any]] ?? []

        return try items.compactMap { item -> StoredPairingKey? in
            guard let account = item[kSecAttrAccount] as? String else { return nil }
            var keyQuery = query(account: account, dataProtection: dataProtection)
            keyQuery[kSecMatchLimit] = kSecMatchLimitOne
            keyQuery[kSecReturnData] = true
            var data: CFTypeRef?
            let status = SecItemCopyMatching(keyQuery as CFDictionary, &data)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let key = data as? Data else { throw KeychainError(status: status) }
            return StoredPairingKey(id: account, key: key)
        }
    }

    public func save(_ key: StoredPairingKey) throws {
        try withKeychain { dataProtection in
            let target = query(account: key.id, dataProtection: dataProtection)
            let status = SecItemUpdate(target as CFDictionary, [kSecValueData: key.key] as CFDictionary)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw KeychainError(status: status) }

            var attributes = target
            attributes[kSecValueData] = key.key
            attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        }
    }

    /// Deletes from every Keychain it could be in. On a Mac the data protection
    /// one only says "not found", so the login copy has to go as well.
    public func deleteKey(id: String) throws {
        #if os(macOS)
        let places = [true, false]
        #else
        let places = [true]
        #endif
        for dataProtection in places {
            let status = SecItemDelete(query(account: id, dataProtection: dataProtection) as CFDictionary)
            // A Mac build without the entitlement has nothing in that Keychain to delete.
            let nothingThere = status == errSecItemNotFound || (places.count > 1 && status == errSecMissingEntitlement)
            guard status == errSecSuccess || nothingThere else { throw KeychainError(status: status) }
        }
    }
}
