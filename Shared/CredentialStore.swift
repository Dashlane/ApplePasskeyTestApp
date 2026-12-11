import AuthenticationServices
import Foundation

/// Must match the App Group in both targets' entitlements.
/// App Group shared by the app and the extension. Set by APP_GROUP in Config/*.xcconfig and exposed through
/// each target's Info.plist, so nothing account-specific is hard-coded.
let appGroupIdentifier: String = Bundle.main.object(forInfoDictionaryKey: "PasskeyTestAppGroup") as? String
    ?? "group.com.example.passkeytest"

/// Set when a website told us, through the WebAuthn Signals API, that it no longer accepts a passkey.
struct WebsiteDeletion: Codable, Hashable {
    let date: Date
    /// The signal that removed it, e.g. "signalUnknownCredential".
    let signal: String
}

struct StoredCredential: Codable, Identifiable, Hashable {
    let credentialID: Data
    let rpID: String
    /// Changed by the website's signalCurrentUserDetails.
    var userName: String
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
    /// Marked as deleted by the website (Signals API). Kept so it can be inspected or restored, but no longer
    /// offered to the system's passkey sheets.
    var deletedByWebsite: WebsiteDeletion?
    /// Created without UI by a conditional create (automatic passkey upgrade). nil in older passkeys.
    var createdConditionally: Bool?

    var id: Data { credentialID }
    var isSynced: Bool { synced ?? false }
    var isDeletedByWebsite: Bool { deletedByWebsite != nil }
    var isConditional: Bool { createdConditionally ?? false }

    init(credentialID: Data, rpID: String, userName: String, userHandle: Data, algorithm: PasskeyAlgorithm,
         privateKey: Data, cosePublicKey: Data, createdAt: Date, synced: Bool, conditional: Bool = false) throws {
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
        self.createdConditionally = conditional ? true : nil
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

    // MARK: - Change notifications

    /// Darwin notification posted by whichever process (app or extension) changes a passkey, so the app's list
    /// updates while it's on screen. Darwin notifications cross process boundaries on the same device.
    static let didChangeNotification = "\(appGroupIdentifier).passkeysChanged"

    private func postChange() {
        Log.info("Live update: posting \(Self.didChangeNotification)")
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(Self.didChangeNotification as CFString), nil, nil, true)
    }

    /// Cheap summary of the stored passkeys (accounts and modification dates, no data). It changes whenever a
    /// passkey is added, changed or deleted, including by iCloud Keychain, which sends no notification.
    func fingerprint() -> Set<Keychain.Item> {
        Set((try? Keychain.items(service: Self.service)) ?? [])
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
        postChange()
        refreshIdentityStore(completion: identitiesSynced)
    }

    func delete(ids: Set<Data>) throws {
        for id in ids {
            try Keychain.delete(service: Self.service, account: Self.account(for: id))
        }
        Log.info("Deleted \(ids.count) passkey(s). Synced ones are deleted on the other devices too.")
        postChange()
        refreshIdentityStore()
    }

    // MARK: - WebAuthn Signals API
    //
    // Websites call PublicKeyCredential.signal*() and the system passes them to the extension. Passkeys are never
    // deleted here: they're marked as deleted by the website, hidden from the system's passkey sheets, and stay
    // in the app (and our own picker) so a tester can see what happened and restore them.

    /// signalUnknownCredential: the website doesn't recognise this passkey.
    func handleUnknownCredential(rpID: String, credentialID: Data) {
        Log.info("Signal unknownCredential: rp=\(rpID) credentialID=\(credentialID.hex)")
        guard let credential = self.credential(id: credentialID) else {
            Log.info("Signal unknownCredential: no passkey \(credentialID.hex) in Passkey Test. Nothing to do.")
            return
        }
        guard credential.rpID == rpID else {
            Log.error("Signal unknownCredential: passkey \(credentialID.hex) belongs to \(credential.rpID), not \(rpID). Ignored.")
            return
        }
        guard !credential.isDeletedByWebsite else {
            Log.info("Signal unknownCredential: passkey \(credentialID.hex) (\(credential.userName)) was already marked as deleted.")
            return
        }
        var updated = credential
        updated.deletedByWebsite = WebsiteDeletion(date: Date(), signal: "signalUnknownCredential")
        if save(updated, change: "Marked passkey \(credentialID.hex) (\(credential.userName)) as deleted by \(rpID)") {
            refreshIdentityStore()
        }
    }

    /// signalAllAcceptedCredentials: the complete list of this user's passkeys the website accepts. Ours that
    /// aren't in it are marked as deleted; marked ones that are in it again are restored.
    func handleAllAcceptedCredentials(rpID: String, userHandle: Data, acceptedCredentialIDs: [Data]) {
        Log.info("Signal allAcceptedCredentials: rp=\(rpID) userHandle=\(userHandle.hex) accepted=\(acceptedCredentialIDs.map(\.hex))")
        let accepted = Set(acceptedCredentialIDs)
        let ours = credentials(forRP: rpID).filter { $0.userHandle == userHandle }
        if ours.isEmpty {
            Log.info("Signal allAcceptedCredentials: no passkeys for this user in Passkey Test. Nothing to do.")
            return
        }
        var changed = false
        for credential in ours {
            var updated = credential
            if !accepted.contains(credential.credentialID), !credential.isDeletedByWebsite {
                updated.deletedByWebsite = WebsiteDeletion(date: Date(), signal: "signalAllAcceptedCredentials")
                changed = save(updated, change: "Marked passkey \(credential.credentialID.hex) (\(credential.userName)) as deleted: not in \(rpID)'s accepted list") || changed
            } else if accepted.contains(credential.credentialID), credential.isDeletedByWebsite {
                updated.deletedByWebsite = nil
                changed = save(updated, change: "Restored passkey \(credential.credentialID.hex) (\(credential.userName)): back in \(rpID)'s accepted list") || changed
            } else {
                Log.info("Signal allAcceptedCredentials: passkey \(credential.credentialID.hex) unchanged (\(credential.isDeletedByWebsite ? "already marked as deleted" : "accepted"))")
            }
        }
        if changed { refreshIdentityStore() }
    }

    /// signalCurrentUserDetails: the user's name changed on the website.
    func handleUserNameUpdate(rpID: String, userHandle: Data, newName: String) {
        Log.info("Signal currentUserDetails: rp=\(rpID) userHandle=\(userHandle.hex) newName=\(newName)")
        let ours = credentials(forRP: rpID).filter { $0.userHandle == userHandle }
        if ours.isEmpty {
            Log.info("Signal currentUserDetails: no passkeys for this user in Passkey Test. Nothing to do.")
            return
        }
        var changed = false
        for credential in ours where credential.userName != newName {
            var updated = credential
            updated.userName = newName
            changed = save(updated, change: "Renamed passkey \(credential.credentialID.hex) from \(credential.userName) to \(newName)") || changed
        }
        if changed { refreshIdentityStore() } else { Log.info("Signal currentUserDetails: name already \(newName).") }
    }

    /// Undoes a website's deletion mark, from the app.
    func restore(id: Data) {
        guard var credential = self.credential(id: id), credential.isDeletedByWebsite else { return }
        credential.deletedByWebsite = nil
        if save(credential, change: "User restored passkey \(id.hex) (\(credential.userName)) deleted by \(credential.rpID)") {
            refreshIdentityStore()
        }
    }

    /// Tells iOS which passkeys we hold so they show up in the QuickType bar and passkey sheets.
    /// iCloud Keychain doesn't notify us when passkeys arrive from other devices, so the app calls this whenever it becomes active.
    /// Passkeys the website deleted aren't offered.
    func refreshIdentityStore(completion: (() -> Void)? = nil) {
        let identities: [any ASCredentialIdentity] = all().filter { !$0.isDeletedByWebsite }.map { $0.identity }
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

    private static func itemData(_ credential: StoredCredential) throws -> Data {
        var stored = credential
        stored.synced = nil   // The item's own attribute says whether it syncs.
        return try JSONEncoder().encode(stored)
    }

    private static func label(_ credential: StoredCredential) -> String {
        "Passkey Test: \(credential.rpID) (\(credential.userName))"
    }

    private func write(_ credential: StoredCredential) throws {
        try Keychain.add(service: Self.service,
                         account: Self.account(for: credential.credentialID),
                         data: Self.itemData(credential),
                         synced: credential.isSynced,
                         label: Self.label(credential))
    }

    /// Updates an existing passkey in place (keeping whether it syncs) and logs `change`. Returns whether it worked.
    private func save(_ credential: StoredCredential, change: String) -> Bool {
        do {
            try Keychain.update(service: Self.service,
                                account: Self.account(for: credential.credentialID),
                                data: Self.itemData(credential),
                                label: Self.label(credential))
            Log.info(change)
            postChange()
            return true
        } catch {
            Log.error("\(change) failed: \(error)")
            return false
        }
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
            if remaining.count < legacy.count { postChange() }
            Log.info("Moved \(legacy.count - remaining.count) passkey(s) from credentials.json to the Keychain (\(synced ? "synced" : "this device only")). \(remaining.count) left in the file.")
        } catch {
            Log.error("Updating credentials.json after moving passkeys failed: \(error)")
        }
    }
}
