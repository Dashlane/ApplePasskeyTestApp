import Foundation

/// Groups algorithms in the picker.
enum AlgorithmFamily: String, CaseIterable, Identifiable {
    case ecdsa = "ECDSA"
    case eddsa = "EdDSA"
    case rsa = "RSA"
    case pqc = "Post-quantum (ML-DSA)"

    var id: String { rawValue }
}

/// Every COSE signature algorithm usable in WebAuthn. The raw value is the COSE algorithm identifier
/// (IANA "COSE Algorithms" registry), which is what goes into `pubKeyCredParams` and the credential public key.
enum PasskeyAlgorithm: Int, CaseIterable, Identifiable, Codable {
    // ECDSA
    case es256 = -7
    case esp256 = -9
    case es384 = -35
    case esp384 = -51
    case es512 = -36
    case esp512 = -52
    case es256k = -47
    // EdDSA
    case eddsa = -8
    case ed25519 = -19
    case ed448 = -53
    // RSA
    case rs256 = -257
    case rs384 = -258
    case rs512 = -259
    case ps256 = -37
    case ps384 = -38
    case ps512 = -39
    case rs1 = -65535
    // Post-quantum
    case mldsa44 = -48
    case mldsa65 = -49
    case mldsa87 = -50

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .es256: return "ES256"
        case .esp256: return "ESP256"
        case .es384: return "ES384"
        case .esp384: return "ESP384"
        case .es512: return "ES512"
        case .esp512: return "ESP512"
        case .es256k: return "ES256K"
        case .eddsa: return "EdDSA"
        case .ed25519: return "Ed25519"
        case .ed448: return "Ed448"
        case .rs256: return "RS256"
        case .rs384: return "RS384"
        case .rs512: return "RS512"
        case .ps256: return "PS256"
        case .ps384: return "PS384"
        case .ps512: return "PS512"
        case .rs1: return "RS1"
        case .mldsa44: return "ML-DSA-44"
        case .mldsa65: return "ML-DSA-65"
        case .mldsa87: return "ML-DSA-87"
        }
    }

    var detail: String {
        switch self {
        case .es256: return "P-256 + SHA-256"
        case .esp256: return "P-256 + SHA-256 (fully specified)"
        case .es384: return "P-384 + SHA-384"
        case .esp384: return "P-384 + SHA-384 (fully specified)"
        case .es512: return "P-521 + SHA-512"
        case .esp512: return "P-521 + SHA-512 (fully specified)"
        case .es256k: return "secp256k1 + SHA-256"
        case .eddsa: return "Ed25519 (generic EdDSA ID)"
        case .ed25519: return "Ed25519 (fully specified)"
        case .ed448: return "Ed448"
        case .rs256: return "RSA-2048 PKCS#1 v1.5 + SHA-256"
        case .rs384: return "RSA-2048 PKCS#1 v1.5 + SHA-384"
        case .rs512: return "RSA-2048 PKCS#1 v1.5 + SHA-512"
        case .ps256: return "RSA-2048 PSS + SHA-256"
        case .ps384: return "RSA-2048 PSS + SHA-384"
        case .ps512: return "RSA-2048 PSS + SHA-512"
        case .rs1: return "RSA-2048 PKCS#1 v1.5 + SHA-1 (deprecated)"
        case .mldsa44: return "FIPS 204, security category 2"
        case .mldsa65: return "FIPS 204, security category 3"
        case .mldsa87: return "FIPS 204, security category 5"
        }
    }

    var family: AlgorithmFamily {
        switch self {
        case .es256, .esp256, .es384, .esp384, .es512, .esp512, .es256k: return .ecdsa
        case .eddsa, .ed25519, .ed448: return .eddsa
        case .rs256, .rs384, .rs512, .ps256, .ps384, .ps512, .rs1: return .rsa
        case .mldsa44, .mldsa65, .mldsa87: return .pqc
        }
    }

    /// `nil` when this build/device can create keys for the algorithm.
    /// Every algorithm is now available: CryptoKit/Security for the common ones, OpenSSL for ES256K, Ed448 and ML-DSA.
    var unavailableReason: String? { nil }

    var isAvailable: Bool { unavailableReason == nil }

    /// "ES384 (-35)"
    var label: String { "\(name) (\(rawValue))" }

    static func label(forCOSE id: Int) -> String {
        PasskeyAlgorithm(rawValue: id)?.label ?? "unknown (\(id))"
    }
}
