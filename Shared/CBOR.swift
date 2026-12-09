import Foundation

/// Minimal CBOR encoder: just what COSE keys and attestation objects need.
/// Map entries are emitted in CTAP2 canonical order (shorter encoded key first, then bytewise).
indirect enum CBOR {
    case int(Int)
    case bytes(Data)
    case text(String)
    case map([(CBOR, CBOR)])

    var encoded: Data {
        switch self {
        case .int(let value):
            if value >= 0 {
                return Self.header(major: 0, UInt64(value))
            } else {
                return Self.header(major: 1, UInt64(-1 - value))
            }
        case .bytes(let data):
            return Self.header(major: 2, UInt64(data.count)) + data
        case .text(let string):
            let utf8 = Data(string.utf8)
            return Self.header(major: 3, UInt64(utf8.count)) + utf8
        case .map(let entries):
            let encodedEntries = entries
                .map { (key: $0.0.encoded, value: $0.1.encoded) }
                .sorted { lhs, rhs in
                    if lhs.key.count != rhs.key.count { return lhs.key.count < rhs.key.count }
                    return lhs.key.lexicographicallyPrecedes(rhs.key)
                }
            var out = Self.header(major: 5, UInt64(entries.count))
            for entry in encodedEntries {
                out += entry.key
                out += entry.value
            }
            return out
        }
    }

    private static func header(major: UInt8, _ value: UInt64) -> Data {
        let m = major << 5
        switch value {
        case 0..<24:
            return Data([m | UInt8(value)])
        case 24...0xFF:
            return Data([m | 24, UInt8(value)])
        case 0x100...0xFFFF:
            return Data([m | 25]) + bigEndian(UInt16(value))
        case 0x1_0000...0xFFFF_FFFF:
            return Data([m | 26]) + bigEndian(UInt32(value))
        default:
            return Data([m | 27]) + bigEndian(value)
        }
    }

    private static func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
