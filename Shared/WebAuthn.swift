import CryptoKit
import Foundation
import Security

/// Builds the authenticator-side WebAuthn structures.
enum WebAuthn {
    /// The AAGUID set in the app, by default Passkey Test's own (9356e375-8492-4203-80d8-923ee6de54d4).
    static var aaguid: Data { withUnsafeBytes(of: SharedSettings.aaguid.uuid) { Data($0) } }

    /// Flags on every response. BE/BS are set like iOS's own and other synced passkey providers; they must be the same on
    /// registration and sign-in, or RPs may reject the sign-in. UV follows the app's "Set UV flag" switch,
    /// read at the moment of each registration or sign-in.
    static var defaultFlags: Flags { flags(userVerified: SharedSettings.setUserVerifiedFlag) }

    /// BE and BS are always set. UP is only left out for conditional create, when the user chose to.
    static func flags(userVerified: Bool, userPresent: Bool = true) -> Flags {
        var flags: Flags = [.backupEligible, .backedUp]
        if userPresent { flags.insert(.userPresent) }
        if userVerified { flags.insert(.userVerified) }
        return flags
    }

    struct Flags: OptionSet {
        let rawValue: UInt8
        static let userPresent = Flags(rawValue: 0x01)
        static let userVerified = Flags(rawValue: 0x04)
        static let backupEligible = Flags(rawValue: 0x08)
        static let backedUp = Flags(rawValue: 0x10)
        static let attestedCredentialData = Flags(rawValue: 0x40)
    }

    /// rpIdHash (32) || flags (1) || signCount (4) || [aaguid (16) || credIdLen (2) || credId || COSE key]
    static func authenticatorData(rpID: String,
                                  flags: Flags,
                                  signCount: UInt32 = 0,
                                  attested: (credentialID: Data, cosePublicKey: Data)? = nil) -> Data {
        var data = Data(SHA256.hash(data: Data(rpID.utf8)))
        var allFlags = flags
        if attested != nil { allFlags.insert(.attestedCredentialData) }
        data.append(allFlags.rawValue)
        data.append(contentsOf: withUnsafeBytes(of: signCount.bigEndian) { Array($0) })
        if let attested {
            data.append(aaguid)
            data.append(contentsOf: withUnsafeBytes(of: UInt16(attested.credentialID.count).bigEndian) { Array($0) })
            data.append(attested.credentialID)
            data.append(attested.cosePublicKey)
        }
        return data
    }

    /// `{ "fmt": "none", "attStmt": {}, "authData": <bytes> }`
    static func noneAttestationObject(authenticatorData: Data) -> Data {
        CBOR.map([
            (.text("fmt"), .text("none")),
            (.text("attStmt"), .map([])),
            (.text("authData"), .bytes(authenticatorData)),
        ]).encoded
    }

    static func randomCredentialID(length: Int = 16) -> Data {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return Data(bytes)
    }
}
