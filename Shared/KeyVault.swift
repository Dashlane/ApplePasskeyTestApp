import CryptoKit
import Foundation
import Security

// MARK: - Keychain

/// Generic-password items in the keychain access group both targets list first in `keychain-access-groups`,
/// so the app and the extension share them. Items marked synchronizable sync through iCloud Keychain
/// to the user's other devices (iOS and macOS) running a build signed by the same team.
enum Keychain {
    struct Item: Hashable {
        let account: String
        let synced: Bool
        /// Changes when the item is updated here or by iCloud Keychain.
        let modified: Date?
    }

    enum KeychainError: Error, CustomStringConvertible {
        case status(OSStatus, String)

        var description: String {
            switch self {
            case .status(let status, let action):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
                return "Keychain \(action) failed: \(status) (\(message)). Check the keychain-access-groups entitlement of both targets."
            }
        }
    }

    private static func query(service: String, account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    /// Accounts of every item in `service`, synced or not.
    static func items(service: String) throws -> [Item] {
        var query = query(service: service)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw KeychainError.status(status, "list \(service)") }
        return rows.compactMap { row in
            guard let account = row[kSecAttrAccount as String] as? String else { return nil }
            let synced = (row[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue ?? false
            return Item(account: account, synced: synced, modified: row[kSecAttrModificationDate as String] as? Date)
        }
    }

    static func read(service: String, account: String) throws -> Data? {
        var query = query(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError.status(status, "read \(service)/\(account)") }
        return data
    }

    /// Fails with errSecDuplicateItem if the item exists.
    static func add(service: String, account: String, data: Data, synced: Bool, label: String? = nil) throws {
        var query = query(service: service, account: account)
        query[kSecAttrSynchronizable as String] = synced
        query[kSecValueData as String] = data
        // Synced items can't be "ThisDeviceOnly". Both are readable by the extension once the device has been unlocked after boot.
        query[kSecAttrAccessible as String] = synced ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let label { query[kSecAttrLabel as String] = label }
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status, "add \(service)/\(account)") }
    }

    /// Replaces the data (and label) of an existing item, keeping its sync and accessibility settings.
    static func update(service: String, account: String, data: Data, label: String? = nil) throws {
        var attributes: [String: Any] = [kSecValueData as String: data]
        if let label { attributes[kSecAttrLabel as String] = label }
        let status = SecItemUpdate(query(service: service, account: account) as CFDictionary, attributes as CFDictionary)
        guard status == errSecSuccess else { throw KeychainError.status(status, "update \(service)/\(account)") }
    }

    static func delete(service: String, account: String) throws {
        let status = SecItemDelete(query(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status, "delete \(service)/\(account)") }
    }
}

// MARK: - Private-key encryption

/// Encrypts passkey private keys with AES-256-GCM master keys kept in the Keychain.
///
/// - Synced passkeys use a synced master key, account `synced-<UUID>`. Each key has its own account, so two
///   devices that create one at the same time before syncing don't overwrite each other: both keys survive,
///   and each passkey records the ID of the key that sealed it. New passkeys use the lowest ID, so devices
///   converge on one key once they've synced.
/// - Device-only passkeys use a device-only master key, account `device`.
enum KeyVault {
    private static let service = "PasskeyTest.masterKey"
    /// Device-only master key from the first encrypted builds, before key IDs existed.
    private static let legacyService = "PasskeyTest"
    private static let legacyAccount = "private-key-master-key"
    static let deviceKeyID = "device"

    private static let lock = NSLock()
    private static var cache: [String: SymmetricKey] = [:]

    enum VaultError: Error, CustomStringConvertible {
        case missingMasterKey(String)
        case badMasterKey(String)

        var description: String {
            switch self {
            case .missingMasterKey(let id):
                return "Master key \(id) isn't in the Keychain. If it's a synced key, iCloud Keychain may not have delivered it to this device yet."
            case .badMasterKey(let id):
                return "Master key \(id) in the Keychain isn't 32 bytes."
            }
        }
    }

    /// AES-256-GCM, combined form: nonce (12) || ciphertext || tag (16). The credential ID is authenticated
    /// data, so a sealed key can't be moved onto another passkey.
    static func seal(_ privateKey: Data, credentialID: Data, synced: Bool) throws -> (sealed: Data, keyID: String) {
        let keyID = try currentKeyID(synced: synced)
        let box = try AES.GCM.seal(privateKey, using: masterKey(id: keyID), authenticating: credentialID)
        return (box.combined!, keyID)   // combined is non-nil with the default 12-byte nonce.
    }

    /// `keyID` nil means a passkey sealed before key IDs existed, with the legacy device-only key.
    static func open(_ sealed: Data, credentialID: Data, keyID: String?) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: masterKey(id: keyID ?? legacyKeyID), authenticating: credentialID)
    }

    private static let legacyKeyID = "legacy"

    private static func currentKeyID(synced: Bool) throws -> String {
        lock.lock(); defer { lock.unlock() }
        if !synced { return deviceKeyID }
        let existing = try Keychain.items(service: service).filter(\.synced).map(\.account).filter { $0.hasPrefix("synced-") }
        if let lowest = existing.min() { return lowest }
        let id = "synced-\(UUID().uuidString)"
        try create(id: id, synced: true)
        return id
    }

    private static func masterKey(id: String) throws -> SymmetricKey {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[id] { return cached }
        let data: Data?
        switch id {
        case legacyKeyID:
            data = try Keychain.read(service: legacyService, account: legacyAccount)
        case deviceKeyID:
            if let existing = try Keychain.read(service: service, account: deviceKeyID) {
                data = existing
            } else {
                return try create(id: deviceKeyID, synced: false)
            }
        default:
            data = try Keychain.read(service: service, account: id)
        }
        guard let data else { throw VaultError.missingMasterKey(id) }
        guard data.count == 32 else { throw VaultError.badMasterKey(id) }
        let key = SymmetricKey(data: data)
        cache[id] = key
        return key
    }

    /// Call with `lock` held.
    @discardableResult
    private static func create(id: String, synced: Bool) throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        do {
            try Keychain.add(service: service, account: id, data: key.withUnsafeBytes { Data($0) }, synced: synced,
                             label: "Passkey Test master key (\(synced ? "iCloud Keychain" : "this device"))")
        } catch Keychain.KeychainError.status(errSecDuplicateItem, _) {
            // The other process (app or extension) created it at the same moment: use theirs.
            guard let data = try Keychain.read(service: service, account: id), data.count == 32 else { throw VaultError.badMasterKey(id) }
            cache[id] = SymmetricKey(data: data)
            return cache[id]!
        }
        Log.info("Created AES-256 master key \(id) in the Keychain (\(synced ? "synced with iCloud Keychain" : "this device only"))")
        cache[id] = key
        return key
    }
}
