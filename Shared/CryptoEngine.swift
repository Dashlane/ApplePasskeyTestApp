import CryptoKit
import Foundation
import OpenSSL
import Security

struct GeneratedKey {
    /// Opaque private key material, stored and handed back to `CryptoEngine.sign`.
    let privateKey: Data
    /// CBOR-encoded COSE_Key placed in the attested credential data.
    let cosePublicKey: Data
}

enum CryptoEngineError: LocalizedError {
    case unsupported(PasskeyAlgorithm)
    case security(String)
    case malformedRSAKey
    case openSSL(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let alg): return "\(alg.name) is not supported: \(alg.unavailableReason ?? "unknown reason")"
        case .security(let message): return message
        case .malformedRSAKey: return "Could not parse the RSA public key"
        case .openSSL(let message): return "OpenSSL: \(message)"
        }
    }
}

/// Key generation and signing for every supported algorithm.
/// WebAuthn signatures are always over `authenticatorData || clientDataHash`; the hash named by the
/// algorithm is applied here (CryptoKit's `signature(for:)` and the `...Message...` SecKey algorithms hash internally).
enum CryptoEngine {
    // COSE key parameters
    private static let ktyOKP = 1, ktyEC2 = 2, ktyRSA = 3, ktyAKP = 7
    private static let crvP256 = 1, crvP384 = 2, crvP521 = 3, crvEd448 = 7, crvEd25519 = 6, crvSecp256k1 = 8

    static func generate(_ alg: PasskeyAlgorithm) throws -> GeneratedKey {
        switch alg {
        case .es256, .esp256:
            let key = P256.Signing.PrivateKey()
            return GeneratedKey(privateKey: key.rawRepresentation,
                                cosePublicKey: ec2Key(alg, crv: crvP256, x963: key.publicKey.x963Representation))
        case .es384, .esp384:
            let key = P384.Signing.PrivateKey()
            return GeneratedKey(privateKey: key.rawRepresentation,
                                cosePublicKey: ec2Key(alg, crv: crvP384, x963: key.publicKey.x963Representation))
        case .es512, .esp512:
            let key = P521.Signing.PrivateKey()
            return GeneratedKey(privateKey: key.rawRepresentation,
                                cosePublicKey: ec2Key(alg, crv: crvP521, x963: key.publicKey.x963Representation))
        case .eddsa, .ed25519:
            let key = Curve25519.Signing.PrivateKey()
            let cose = CBOR.map([
                (.int(1), .int(ktyOKP)),
                (.int(3), .int(alg.rawValue)),
                (.int(-1), .int(crvEd25519)),
                (.int(-2), .bytes(key.publicKey.rawRepresentation)),
            ]).encoded
            return GeneratedKey(privateKey: key.rawRepresentation, cosePublicKey: cose)
        case .rs256, .rs384, .rs512, .ps256, .ps384, .ps512, .rs1:
            return try generateRSA(alg)
        case .es256k:
            let key = try OpenSSLSigner.generate(.secp256k1)
            return GeneratedKey(privateKey: key.privateKeyDER,
                                cosePublicKey: ec2Key(alg, crv: crvSecp256k1, x963: key.publicKey))
        case .ed448:
            let key = try OpenSSLSigner.generate(.ed448)
            let cose = CBOR.map([
                (.int(1), .int(ktyOKP)),
                (.int(3), .int(alg.rawValue)),
                (.int(-1), .int(crvEd448)),
                (.int(-2), .bytes(key.publicKey)),
            ]).encoded
            return GeneratedKey(privateKey: key.privateKeyDER, cosePublicKey: cose)
        case .mldsa44, .mldsa65, .mldsa87:
            // OpenSSL works on every supported iOS version, unlike CryptoKit's ML-DSA (iOS 26+, no ML-DSA-44).
            let key = try OpenSSLSigner.generate(OpenSSLSigner.KeyType(mldsa: alg))
            return GeneratedKey(privateKey: key.privateKeyDER, cosePublicKey: akpKey(alg, publicKey: key.publicKey))
        }
    }

    static func sign(_ alg: PasskeyAlgorithm, privateKey: Data, message: Data) throws -> Data {
        switch alg {
        case .es256, .esp256:
            return try P256.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: message).derRepresentation
        case .es384, .esp384:
            return try P384.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: message).derRepresentation
        case .es512, .esp512:
            return try P521.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: message).derRepresentation
        case .eddsa, .ed25519:
            return try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: message)
        case .rs256, .rs384, .rs512, .ps256, .ps384, .ps512, .rs1:
            return try signRSA(alg, privateKey: privateKey, message: message)
        case .es256k:
            return try OpenSSLSigner.sign(privateKeyDER: privateKey, digest: "SHA256", message: message)
        case .ed448, .mldsa44:
            return try OpenSSLSigner.sign(privateKeyDER: privateKey, digest: nil, message: message)
        case .mldsa65, .mldsa87:
            // Passkeys created by earlier builds stored a 32-byte CryptoKit seed instead of an OpenSSL DER key.
            if privateKey.count == 32 {
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    return try PostQuantum.sign(alg, privateKey: privateKey, message: message)
                }
                #endif
                throw CryptoEngineError.unsupported(alg)
            }
            return try OpenSSLSigner.sign(privateKeyDER: privateKey, digest: nil, message: message)
        }
    }

    // MARK: - COSE key builders

    /// `x963` is 0x04 || x || y.
    private static func ec2Key(_ alg: PasskeyAlgorithm, crv: Int, x963: Data) -> Data {
        let coordinateLength = (x963.count - 1) / 2
        let x = x963.subdata(in: 1..<(1 + coordinateLength))
        let y = x963.subdata(in: (1 + coordinateLength)..<x963.count)
        return CBOR.map([
            (.int(1), .int(ktyEC2)),
            (.int(3), .int(alg.rawValue)),
            (.int(-1), .int(crv)),
            (.int(-2), .bytes(x)),
            (.int(-3), .bytes(y)),
        ]).encoded
    }

    /// ML-DSA keys use the "AKP" key type (draft-ietf-cose-dilithium): kty 7, pub at label -1.
    private static func akpKey(_ alg: PasskeyAlgorithm, publicKey: Data) -> Data {
        CBOR.map([
            (.int(1), .int(ktyAKP)),
            (.int(3), .int(alg.rawValue)),
            (.int(-1), .bytes(publicKey)),
        ]).encoded
    }

    // MARK: - RSA

    private static func generateRSA(_ alg: PasskeyAlgorithm) throws -> GeneratedKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw securityError(error, "RSA key generation failed")
        }
        guard let privateData = SecKeyCopyExternalRepresentation(privateKey, &error) as Data? else {
            throw securityError(error, "RSA private key export failed")
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let publicData = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw securityError(error, "RSA public key export failed")
        }
        let (n, e) = try parsePKCS1PublicKey(publicData)
        let cose = CBOR.map([
            (.int(1), .int(ktyRSA)),
            (.int(3), .int(alg.rawValue)),
            (.int(-1), .bytes(n)),
            (.int(-2), .bytes(e)),
        ]).encoded
        return GeneratedKey(privateKey: privateData, cosePublicKey: cose)
    }

    private static func signRSA(_ alg: PasskeyAlgorithm, privateKey: Data, message: Data) throws -> Data {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(privateKey as CFData, attributes as CFDictionary, &error) else {
            throw securityError(error, "RSA private key import failed")
        }
        let secAlgorithm: SecKeyAlgorithm
        switch alg {
        case .rs256: secAlgorithm = .rsaSignatureMessagePKCS1v15SHA256
        case .rs384: secAlgorithm = .rsaSignatureMessagePKCS1v15SHA384
        case .rs512: secAlgorithm = .rsaSignatureMessagePKCS1v15SHA512
        case .ps256: secAlgorithm = .rsaSignatureMessagePSSSHA256
        case .ps384: secAlgorithm = .rsaSignatureMessagePSSSHA384
        case .ps512: secAlgorithm = .rsaSignatureMessagePSSSHA512
        case .rs1: secAlgorithm = .rsaSignatureMessagePKCS1v15SHA1
        default: throw CryptoEngineError.unsupported(alg)
        }
        guard let signature = SecKeyCreateSignature(key, secAlgorithm, message as CFData, &error) as Data? else {
            throw securityError(error, "RSA signing failed")
        }
        return signature
    }

    /// Parses PKCS#1 `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`.
    private static func parsePKCS1PublicKey(_ der: Data) throws -> (n: Data, e: Data) {
        var reader = DERReader(bytes: [UInt8](der))
        guard reader.readTag() == 0x30, reader.readLength() != nil else { throw CryptoEngineError.malformedRSAKey }
        guard let n = reader.readInteger(), let e = reader.readInteger() else { throw CryptoEngineError.malformedRSAKey }
        return (n, e)
    }

    private static func securityError(_ error: Unmanaged<CFError>?, _ fallback: String) -> Error {
        if let error { return error.takeRetainedValue() as Error }
        return CryptoEngineError.security(fallback)
    }
}

private struct DERReader {
    let bytes: [UInt8]
    var index = 0

    mutating func readTag() -> UInt8? {
        guard index < bytes.count else { return nil }
        defer { index += 1 }
        return bytes[index]
    }

    mutating func readLength() -> Int? {
        guard index < bytes.count else { return nil }
        let first = bytes[index]
        index += 1
        if first & 0x80 == 0 { return Int(first) }
        let count = Int(first & 0x7F)
        guard count > 0, count <= 4, index + count <= bytes.count else { return nil }
        var length = 0
        for _ in 0..<count {
            length = (length << 8) | Int(bytes[index])
            index += 1
        }
        return length
    }

    /// Returns the unsigned big-endian value with DER's leading sign byte removed.
    mutating func readInteger() -> Data? {
        guard readTag() == 0x02, let length = readLength(), index + length <= bytes.count else { return nil }
        var value = Array(bytes[index..<(index + length)])
        index += length
        while value.count > 1 && value[0] == 0 { value.removeFirst() }
        return Data(value)
    }
}

#if compiler(>=6.2)
/// Signs with ML-DSA passkeys created by earlier builds via CryptoKit (iOS 26 SDK), stored as a 32-byte seed.
@available(iOS 26.0, *)
private enum PostQuantum {
    static func sign(_ alg: PasskeyAlgorithm, privateKey: Data, message: Data) throws -> Data {
        switch alg {
        case .mldsa65:
            return try MLDSA65.PrivateKey(seedRepresentation: privateKey, publicKey: nil).signature(for: message)
        case .mldsa87:
            return try MLDSA87.PrivateKey(seedRepresentation: privateKey, publicKey: nil).signature(for: message)
        default:
            throw CryptoEngineError.unsupported(alg)
        }
    }
}
#endif

// MARK: - OpenSSL (ES256K, Ed448, ML-DSA)

/// Key generation and signing through OpenSSL's EVP API. This exact call sequence was tested against OpenSSL 3.5,
/// with the extracted public keys verified by the openssl CLI. Private keys are stored as DER (`i2d_PrivateKey`).
enum OpenSSLSigner {
    enum KeyType {
        case secp256k1, ed448, mldsa44, mldsa65, mldsa87

        init(mldsa alg: PasskeyAlgorithm) {
            switch alg {
            case .mldsa65: self = .mldsa65
            case .mldsa87: self = .mldsa87
            default: self = .mldsa44
            }
        }

        var name: String {
            switch self {
            case .secp256k1: return "EC"
            case .ed448: return "ED448"
            case .mldsa44: return "ML-DSA-44"
            case .mldsa65: return "ML-DSA-65"
            case .mldsa87: return "ML-DSA-87"
            }
        }
    }

    /// `publicKey` is 0x04||x||y for secp256k1, otherwise the raw public key.
    static func generate(_ type: KeyType) throws -> (privateKeyDER: Data, publicKey: Data) {
        guard let ctx = EVP_PKEY_CTX_new_from_name(nil, type.name, nil) else { throw failure("EVP_PKEY_CTX_new_from_name(\(type.name))") }
        defer { EVP_PKEY_CTX_free(ctx) }
        guard EVP_PKEY_keygen_init(ctx) == 1 else { throw failure("EVP_PKEY_keygen_init") }
        if type == .secp256k1 {
            guard EVP_PKEY_CTX_set_group_name(ctx, "secp256k1") == 1 else { throw failure("EVP_PKEY_CTX_set_group_name") }
        }
        var generated: OpaquePointer?
        guard EVP_PKEY_generate(ctx, &generated) == 1, let pkey = generated else { throw failure("EVP_PKEY_generate") }
        defer { EVP_PKEY_free(pkey) }

        // Private key -> DER: first call gets the length, second writes into our buffer.
        let length = i2d_PrivateKey(pkey, nil)
        guard length > 0 else { throw failure("i2d_PrivateKey (length)") }
        var der = [UInt8](repeating: 0, count: Int(length))
        let written = der.withUnsafeMutableBufferPointer { buffer -> Int32 in
            var cursor: UnsafeMutablePointer<UInt8>? = buffer.baseAddress
            return i2d_PrivateKey(pkey, &cursor)
        }
        guard written == length else { throw failure("i2d_PrivateKey") }

        var publicKey: [UInt8]
        if type == .secp256k1 {
            let capacity = 65
            publicKey = [UInt8](repeating: 0, count: capacity)
            var publicLength = 0
            guard EVP_PKEY_get_octet_string_param(pkey, "encoded-pub-key", &publicKey, capacity, &publicLength) == 1,
                  publicLength == 65 else { throw failure("EVP_PKEY_get_octet_string_param(encoded-pub-key)") }
        } else {
            var publicLength = 0
            guard EVP_PKEY_get_raw_public_key(pkey, nil, &publicLength) == 1 else { throw failure("EVP_PKEY_get_raw_public_key (length)") }
            publicKey = [UInt8](repeating: 0, count: publicLength)
            guard EVP_PKEY_get_raw_public_key(pkey, &publicKey, &publicLength) == 1 else { throw failure("EVP_PKEY_get_raw_public_key") }
            publicKey = Array(publicKey.prefix(publicLength))
        }
        return (Data(der), Data(publicKey))
    }

    /// `digest` is "SHA256" for ECDSA; nil for Ed448 and ML-DSA, which sign the message directly.
    static func sign(privateKeyDER: Data, digest: String?, message: Data) throws -> Data {
        let der = [UInt8](privateKeyDER)
        let loaded = der.withUnsafeBufferPointer { buffer -> OpaquePointer? in
            var cursor: UnsafePointer<UInt8>? = buffer.baseAddress
            return d2i_AutoPrivateKey(nil, &cursor, buffer.count)
        }
        guard let pkey = loaded else { throw failure("d2i_AutoPrivateKey") }
        defer { EVP_PKEY_free(pkey) }
        guard let md = EVP_MD_CTX_new() else { throw failure("EVP_MD_CTX_new") }
        defer { EVP_MD_CTX_free(md) }

        let initialized: Int32
        if let digest {
            initialized = EVP_DigestSignInit_ex(md, nil, digest, nil, nil, pkey, nil)
        } else {
            initialized = EVP_DigestSignInit_ex(md, nil, nil, nil, nil, pkey, nil)
        }
        guard initialized == 1 else { throw failure("EVP_DigestSignInit_ex") }

        let messageBytes = [UInt8](message)
        var signatureLength = 0
        guard EVP_DigestSign(md, nil, &signatureLength, messageBytes, messageBytes.count) == 1 else {
            throw failure("EVP_DigestSign (length)")
        }
        var signature = [UInt8](repeating: 0, count: signatureLength)
        guard EVP_DigestSign(md, &signature, &signatureLength, messageBytes, messageBytes.count) == 1 else {
            throw failure("EVP_DigestSign")
        }
        return Data(signature.prefix(signatureLength))
    }

    private static func failure(_ call: String) -> CryptoEngineError {
        var details: [String] = []
        var code = ERR_get_error()
        while code != 0 {
            let capacity = 256
            var buffer = [CChar](repeating: 0, count: capacity)
            ERR_error_string_n(code, &buffer, capacity)
            details.append(String(cString: buffer))
            code = ERR_get_error()
        }
        let message = details.isEmpty ? "\(call) failed" : "\(call) failed: \(details.joined(separator: "; "))"
        Log.error(message)
        return .openSSL(message)
    }
}
