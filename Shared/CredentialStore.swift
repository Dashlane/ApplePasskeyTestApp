import AuthenticationServices
import Foundation

/// Must match the App Group in both targets' entitlements.
/// App Group shared by the app and the extension. Set by APP_GROUP in Config/*.xcconfig and exposed through
/// each target's Info.plist, so nothing account-specific is hard-coded.
let appGroupIdentifier: String = Bundle.main.object(forInfoDictionaryKey: "PasskeyTestAppGroup") as? String
    ?? "group.com.example.passkeytest"

struct StoredCredential: Codable, Identifiable, Hashable {
    let credentialID: Data
    let rpID: String
    let userName: String
    let userHandle: Data
    let algorithm: PasskeyAlgorithm
    /// The private key sealed with AES-256-GCM by `KeyVault`. Decrypted only when signing.
    var sealedPrivateKey: Data?
    /// ID of the `KeyVault` master key that sealed it. nil: the first device-only key, before IDs existed.
    var masterKeyID: String?
    /// Plain private key from builds before encryption. Sealed when the passkey moves to the Keychain.
    var privateKey: Data?
    let cosePublicKey: Data
    let createdAt: Date
    /// Whether the Keychain item syncs with iCloud Keychain. Read from the item, not stored in it.
    var synced: Bool?

    var id: Data { credentialID }
    var isSynced: Bool { synced ?? false }

    init(credentialID: Data, rpID: String, userName: String, userHandle: Data, algorithm: PasskeyAlgorithm,
         privateKey: Data, cosePublicKey: Data, createdAt: Date, synced: Bool) throws {
        self.credentialID = credentialID
        self.rpID = rpID
        self.userName = userName
        self.userHandle = userHandle
        self.algorithm = algorithm
        let sealed = try KeyVault.seal(privateKey, credentialID: credentialID, synced: synced)
        self.sealedPrivateKey = sealed.sealed
        self.masterKeyID = sealed.keyID
        self.cosePublicKey = cosePublicKey
        self.createdAt = createdAt
        self.synced = synced
    }

    /// The plain private key, for signing. Don't keep it around.
    func decryptPrivateKey() throws -> Data {
        if let sealedPrivateKey { return try KeyVault.open(sealedPrivateKey, credentialID: credentialID, keyID: masterKeyID) }
        if let privateKey { return privateKey }
        throw CryptoEngineError.security("Passkey \(credentialID.hex) has no private key")
    }

    /// Sealed with the master key for `synced`, with any plain key removed. Used when moving to the Keychain.
    func resealed(synced: Bool) throws -> StoredCredential {
        var copy = self
        let sealed = try KeyVault.seal(decryptPrivateKey(), credentialID: credentialID, synced: synced)
        copy.sealedPrivateKey = sealed.sealed
        copy.masterKeyID = sealed.keyID
        copy.privateKey = nil
        copy.synced = synced
        return copy
    }

    var identity: ASPasskeyCredentialIdentity {
        ASPasskeyCredentialIdentity(relyingPartyIdentifier: rpID,
                                    userName: userName,
                                    credentialID: credentialID,
                                    userHandle: userHandle,
                                    recordIdentifier: credentialID.base64EncodedString())
    }
}

/// Passkeys are Keychain items, one per passkey, shared by the app and the extension. Synced ones travel to
/// the user's other devices through iCloud Keychain. Passkeys from older builds, in credentials.json in the
/// App Group container, move into the Keychain the first time the store is used.
final class CredentialStore {
    static let shared = CredentialStore()

    private static let service = "PasskeyTest.passkey"
    private let legacyFileURL: URL?
    private let lock = NSLock()

    private init() {
        legacyFileURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("credentials.json")
    }

    func all() -> [StoredCredential] {
        migrateLegacyFile()
        do {
            return try Keychain.items(service: Self.service).compactMap { item in
                do {
                    guard let data = try Keychain.read(service: Self.service, account: item.account) else { return nil }
                    var credential = try JSONDecoder().decode(StoredCredential.self, from: data)
                    credential.synced = item.synced
                    return credential
                } catch {
                    Log.error("Skipping unreadable passkey item \(item.account): \(error)")
                    return nil
                }
            }
        } catch {
            Log.error("Reading passkeys from the Keychain failed: \(error)")
            return []
        }
    }

    func credential(id: Data) -> StoredCredential? {
        all().first { $0.credentialID == id }
    }

    func credentials(forRP rpID: String) -> [StoredCredential] {
        all().filter { $0.rpID == rpID }
    }

    /// `identitiesSynced` runs (on a background queue) once iOS's passkey list has been updated, or the update failed.
    func add(_ credential: StoredCredential, identitiesSynced: (() -> Void)? = nil) throws {
        // Same RP + user handle replaces the old passkey, like platform authenticators do.
        for old in all() where old.rpID == credential.rpID && old.userHandle == credential.userHandle {
            try Keychain.delete(service: Self.service, account: Self.account(for: old.credentialID))
            Log.info("Replaced passkey \(old.credentialID.hex) for the same user")
        }
        try write(credential)
        Log.info("Saved passkey \(credential.credentialID.hex) to the Keychain (\(credential.isSynced ? "synced with iCloud Keychain" : "this device only"))")
        refreshIdentityStore(completion: identitiesSynced)
    }

    func delete(ids: Set<Data>) throws {
        for id in ids {
            try Keychain.delete(service: Self.service, account: Self.account(for: id))
        }
        Log.info("Deleted \(ids.count) passkey(s). Synced ones are deleted on the other devices too.")
        refreshIdentityStore()
    }

    /// Tells iOS which passkeys we hold so they show up in the QuickType bar and passkey sheets.
    /// iCloud Keychain doesn't notify us when passkeys arrive from other devices, so the app calls this whenever it becomes active.
    func refreshIdentityStore(completion: (() -> Void)? = nil) {
        let identities: [any ASCredentialIdentity] = all().map { $0.identity }
        ASCredentialIdentityStore.shared.getState { state in
            guard state.isEnabled else {
                Log.error("Identity store not updated: Passkey Test is not enabled in Settings › AutoFill & Passwords")
                completion?()
                return
            }
            ASCredentialIdentityStore.shared.replaceCredentialIdentities(identities) { success, error in
                if let error {
                    Log.error("Identity store sync failed: \(error)")
                } else {
                    Log.info("Identity store sync: success=\(success), \(identities.count) identities")
                }
                completion?()
            }
        }
    }

    // MARK: - Private

    private static func account(for credentialID: Data) -> String {
        credentialID.base64EncodedString()
    }

    private func write(_ credential: StoredCredential) throws {
        var stored = credential
        stored.synced = nil   // The item's own attribute says whether it syncs.
        try Keychain.add(service: Self.service,
                         account: Self.account(for: credential.credentialID),
                         data: JSONEncoder().encode(stored),
                         synced: credential.isSynced,
                         label: "Passkey Test: \(credential.rpID) (\(credential.userName))")
    }

    /// Moves passkeys from credentials.json (older builds) into the Keychain, synced or not according to the
    /// current setting, then deletes the file. Anything that fails stays in the file and is retried next time.
    private func migrateLegacyFile() {
        lock.lock(); defer { lock.unlock() }
        guard let url = legacyFileURL, let data = try? Data(contentsOf: url) else { return }
        let legacy = (try? JSONDecoder().decode([StoredCredential].self, from: data)) ?? []
        let synced = SharedSettings.syncWithICloud
        var remaining: [StoredCredential] = []
        for credential in legacy {
            do {
                try write(credential.resealed(synced: synced))
            } catch Keychain.KeychainError.status(errSecDuplicateItem, _) {
                // Already moved by the other process.
            } catch {
                Log.error("Couldn't move passkey \(credential.credentialID.hex) to the Keychain: \(error)")
                remaining.append(credential)
            }
        }
        do {
            if remaining.isEmpty {
                try FileManager.default.removeItem(at: url)
            } else {
                try JSONEncoder().encode(remaining).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            Log.info("Moved \(legacy.count - remaining.count) passkey(s) from credentials.json to the Keychain (\(synced ? "synced" : "this device only")). \(remaining.count) left in the file.")
        } catch {
            Log.error("Updating credentials.json after moving passkeys failed: \(error)")
        }
    }
}
