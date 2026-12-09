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
    /// Plain private key material. This is a test tool: keys sit unencrypted in the App Group container.
    let privateKey: Data
    let cosePublicKey: Data
    let createdAt: Date

    var id: Data { credentialID }

    var identity: ASPasskeyCredentialIdentity {
        ASPasskeyCredentialIdentity(relyingPartyIdentifier: rpID,
                                    userName: userName,
                                    credentialID: credentialID,
                                    userHandle: userHandle,
                                    recordIdentifier: credentialID.base64EncodedString())
    }
}

/// JSON file in the shared App Group container, read by both the app and the extension.
final class CredentialStore {
    static let shared = CredentialStore()

    private let fileURL: URL

    private init() {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            fileURL = container.appendingPathComponent("credentials.json")
        } else {
            // Don't crash: a crash inside the extension just shows up as "operation cancelled" in Safari.
            Log.error("App Group \(appGroupIdentifier) container is nil. The entitlement is missing or not provisioned for this target. Falling back to a private temp folder, so the app and extension won't share passkeys.")
            fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("credentials.json")
        }
    }

    func all() -> [StoredCredential] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([StoredCredential].self, from: data)) ?? []
    }

    func credential(id: Data) -> StoredCredential? {
        all().first { $0.credentialID == id }
    }

    func credentials(forRP rpID: String) -> [StoredCredential] {
        all().filter { $0.rpID == rpID }
    }

    /// `identitiesSynced` runs (on a background queue) once iOS's passkey list has been updated, or the update failed.
    func add(_ credential: StoredCredential, identitiesSynced: (() -> Void)? = nil) throws {
        var credentials = all()
        // Same RP + user handle replaces the old passkey, like platform authenticators do.
        credentials.removeAll { $0.rpID == credential.rpID && $0.userHandle == credential.userHandle }
        credentials.append(credential)
        try save(credentials, identitiesSynced: identitiesSynced)
    }

    func delete(ids: Set<Data>) throws {
        try save(all().filter { !ids.contains($0.credentialID) })
    }

    private func save(_ credentials: [StoredCredential], identitiesSynced: (() -> Void)? = nil) throws {
        do {
            let data = try JSONEncoder().encode(credentials)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Log.info("Saved \(credentials.count) passkey(s) to \(fileURL.lastPathComponent)")
        } catch {
            Log.error("Saving passkeys failed: \(error)")
            throw error
        }
        syncIdentityStore(credentials, completion: identitiesSynced)
    }

    /// Tells iOS which passkeys we hold so they show up in the QuickType bar and passkey sheets.
    private func syncIdentityStore(_ credentials: [StoredCredential], completion: (() -> Void)? = nil) {
        let identities: [any ASCredentialIdentity] = credentials.map { $0.identity }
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
}
