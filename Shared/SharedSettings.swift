import Foundation
import os

/// Settings shared between the app (writes) and the extension (reads) through App Group defaults.
enum SharedSettings {
    private static let defaults = UserDefaults(suiteName: appGroupIdentifier)!
    private static let algorithmKey = "selectedAlgorithm"
    private static let honorRPKey = "honorRPAlgorithms"
    private static let userVerifiedKey = "setUserVerifiedFlag"
    private static let aaguidKey = "aaguid"
    private static let syncKey = "syncWithICloud"
    private static let conditionalCreateKey = "acceptConditionalCreate"
    private static let conditionalUserPresentKey = "conditionalCreateUserPresent"

    /// Passkey Test's own AAGUID, used unless the user sets another one in the app.
    static let defaultAAGUID = UUID(uuidString: "9356E375-8492-4203-80D8-923EE6DE54D4")!

    static var selectedAlgorithm: PasskeyAlgorithm {
        get {
            let raw = defaults.object(forKey: algorithmKey) as? Int
            if let raw, let alg = PasskeyAlgorithm(rawValue: raw), alg.isAvailable { return alg }
            return .es256
        }
        set { defaults.set(newValue.rawValue, forKey: algorithmKey) }
    }

    /// Off (default): always use `selectedAlgorithm`, whatever the RP's `pubKeyCredParams` say.
    /// On: if the RP doesn't list the selected algorithm, use the first RP algorithm we can do.
    static var honorRPAlgorithms: Bool {
        get { defaults.bool(forKey: honorRPKey) }
        set { defaults.set(newValue, forKey: honorRPKey) }
    }

    /// Whether authenticator data claims user verification (UV, bit 2) on registration and sign-in. On by default.
    /// Turning it off tests how a website handles userVerification "required" / "preferred" when UV is missing.
    static var setUserVerifiedFlag: Bool {
        get { defaults.object(forKey: userVerifiedKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: userVerifiedKey) }
    }

    /// New passkeys sync with iCloud Keychain (on, the default) or stay on this device. Existing passkeys keep their setting.
    static var syncWithICloud: Bool {
        get { defaults.object(forKey: syncKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: syncKey) }
    }

    /// Conditional create (WebAuthn mediation "conditional", automatic passkey upgrades). On: every conditional
    /// request creates a passkey without UI, with no saved-password checks. Off (default): every one is declined,
    /// as a password manager does when its conditions aren't met.
    static var acceptConditionalCreate: Bool {
        get { defaults.bool(forKey: conditionalCreateKey) }
        set { defaults.set(newValue, forKey: conditionalCreateKey) }
    }

    /// Whether passkeys made by conditional create claim user presence (UP). Off (default): UP = 0, which
    /// WebAuthn allows only for conditional create, since nobody tapped anything.
    static var conditionalCreateUserPresent: Bool {
        get { defaults.bool(forKey: conditionalUserPresentKey) }
        set { defaults.set(newValue, forKey: conditionalUserPresentKey) }
    }

    /// AAGUID written into the attested credential data of new passkeys. Lets you pose as another
    /// authenticator (for example to test a website's AAGUID allow list) or send all zeros.
    static var aaguid: UUID {
        get { (defaults.string(forKey: aaguidKey)).flatMap(parseAAGUID) ?? defaultAAGUID }
        set { defaults.set(newValue.uuidString, forKey: aaguidKey) }
    }

    /// Accepts the usual 8-4-4-4-12 form or 32 hex digits, in any case, with surrounding spaces or braces.
    static func parseAAGUID(_ text: String) -> UUID? {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "{}")))
        if let uuid = UUID(uuidString: trimmed) { return uuid }
        let hex = trimmed.replacingOccurrences(of: "-", with: "")
        guard hex.count == 32, hex.allSatisfy(\.isHexDigit) else { return nil }
        let chars = Array(hex)
        let parts = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(chars[$0]) }
        return UUID(uuidString: parts.joined(separator: "-"))
    }

    /// Picks the algorithm for a registration, given the RP's requested COSE IDs (in preference order).
    static func algorithmForRegistration(rpAlgorithms: [Int]) -> PasskeyAlgorithm {
        let selected = selectedAlgorithm
        guard honorRPAlgorithms, !rpAlgorithms.isEmpty, !rpAlgorithms.contains(selected.rawValue) else {
            return selected
        }
        return rpAlgorithms.lazy.compactMap { PasskeyAlgorithm(rawValue: $0) }.first { $0.isAvailable } ?? selected
    }
}

// MARK: - Logging

/// Writes to the unified system log and to `log.txt` in the App Group container, so the app can show
/// what the extension did. Writes are synchronous because iOS may kill the extension right after it completes.
enum Log {
    private static let source = Bundle.main.bundleURL.pathExtension == "appex" ? "ext" : "app"
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PasskeyTest", category: source)
    private static let queue = DispatchQueue(label: "PasskeyTest.Log")
    private static let maxBytes = 512 * 1024
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Lives in `Library/` because `xcrun devicectl` may only copy files from the container's standard
    /// subfolders, not its root.
    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("log.txt")
    }

    static func info(_ message: String) { write("INFO ", message) }
    static func error(_ message: String) { write("ERROR", message) }

    static func read() -> String {
        guard let url = fileURL else { return "App Group container \(appGroupIdentifier) is unavailable, so there is no log file." }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func clear() {
        queue.sync {
            if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func write(_ level: String, _ message: String) {
        logger.log("\(level, privacy: .public) \(message, privacy: .public)")
        let line = "\(formatter.string(from: Date())) [\(source)] \(level) \(message)\n"
        queue.sync { append(Data(line.utf8)) }
    }

    private static func append(_ data: Data) {
        guard let url = fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
