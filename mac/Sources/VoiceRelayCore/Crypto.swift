import Foundation
import CryptoKit

public enum RelayCrypto {
    public static func randomBytes(_ count: Int) -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        if status == errSecSuccess { return data }
        // Never fall back to zeroed keys. SystemRandomNumberGenerator is backed
        // by the platform CSPRNG (arc4random on Apple platforms).
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let symmetricKey = SymmetricKey(data: key)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: symmetricKey))
    }

    /// RFC 5869 HKDF-SHA256.
    public static func hkdfSHA256(ikm: Data, salt: Data, info: Data, outputCount: Int = 32) -> Data {
        let effectiveSalt = salt.isEmpty ? Data(repeating: 0, count: 32) : salt
        let prk = hmacSHA256(key: effectiveSalt, message: ikm)
        var output = Data()
        var previous = Data()
        var counter: UInt8 = 1
        while output.count < outputCount {
            previous = hmacSHA256(key: prk, message: previous + info + Data([counter]))
            output.append(previous)
            counter = counter &+ 1
        }
        return output.prefix(outputCount)
    }

    public static func timingSafeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(lhs, rhs) { difference |= a ^ b }
        return difference == 0
    }

    public static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    /// Exact bytes signed by the phone in v2 AUTH.
    public static func authMessage(mid: String, challenge: Data) -> Data {
        Data("VoiceRelay-Auth-v2|\(mid)|".utf8) + challenge
    }

    /// Exact bytes covered by the one-time QR proof.
    public static func pairMessage(mid: String, devicePub: Data, challenge: Data) -> Data {
        Data("VoiceRelay-Pair-v2|\(mid)|\(devicePub.base64EncodedString())|".utf8) + challenge
    }
}

public enum Keychain {
    private static let service = "com.voicerelay.pairing"

    /// Account names used in the Keychain. Long-term device keys and the AI
    /// provider key are secrets and must never live in UserDefaults or JSON files.
    public static let pairedDeviceKeysAccount = "paired-device-keys"
    public static let aiProviderAccount = "ai-provider-key"

    @discardableResult
    public static func save(_ data: Data, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status != errSecSuccess {
            RelayLog.shared.event("keychain_save_failed", ["account": account, "status": Int(status)])
            return false
        }
        return true
    }

    public static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    public static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
