import Foundation

/// Pairing code and long-term device keys.
/// First connection derives a key from the 6-digit code; the key is stored in the
/// macOS Keychain and the pairing code rotates so a photographed QR cannot be reused.
public final class PairingStore {
    public private(set) var code: String
    public let mid: String
    private let persist: Bool
    private var keys: [String: Data]
    /// Called (on the caller's thread) after a successful first pairing rotated the code.
    public var onCodeRotated: ((String) -> Void)?

    private static let midKey = "VoiceRelayMacMID"
    private static let codeKey = "VoiceRelayPairingCode"

    public init(fixedCode: String? = nil, persist: Bool = true) {
        self.persist = persist
        if let existing = UserDefaults.standard.string(forKey: Self.midKey) {
            self.mid = existing
        } else {
            let generated = RelayCrypto.randomBytes(8).map { String(format: "%02x", $0) }.joined()
            self.mid = generated
            if persist { UserDefaults.standard.set(generated, forKey: Self.midKey) }
        }
        if let fixedCode {
            self.code = fixedCode
        } else if persist, let stored = UserDefaults.standard.string(forKey: Self.codeKey) {
            self.code = stored
        } else {
            self.code = String(format: "%06d", Int.random(in: 0...999999))
            if persist { UserDefaults.standard.set(self.code, forKey: Self.codeKey) }
        }

        self.keys = [:]
        if persist {
            loadStoredKeys()
        }
    }

    public func rotateCode() {
        code = String(format: "%06d", Int.random(in: 0...999999))
        guard persist else { return }
        UserDefaults.standard.set(code, forKey: Self.codeKey)
        // Old code no longer authorizes new pairings; stored device keys stay valid.
    }

    public func derivedKey(from code: String) -> Data {
        RelayCrypto.hkdfSHA256(
            ikm: Data(code.utf8),
            salt: Data(mid.utf8),
            info: Data("VoiceRelay-Pairing-v1".utf8),
            outputCount: 32
        )
    }

    public func key(for deviceMid: String) -> Data? {
        keys[deviceMid]
    }

    /// Verifies AUTH. On success with the current pairing code, remembers the device key.
    public func verify(deviceMid: String, challenge: Data, mac: Data, presentedCode: String? = nil) -> Bool {
        let candidates: [Data]
        if let stored = keys[deviceMid] {
            candidates = [stored]
        } else if let presentedCode, presentedCode == code {
            candidates = [derivedKey(from: presentedCode)]
        } else {
            candidates = [derivedKey(from: code)]
        }
        for key in candidates {
            let expected = RelayCrypto.hmacSHA256(key: key, message: challenge)
            if RelayCrypto.timingSafeEqual(expected, mac) {
                if keys[deviceMid] == nil {
                    keys[deviceMid] = key
                    persistKeys()
                    // One-time pairing: the displayed code/QR stops working after
                    // the first successful pairing. Known devices keep their keys.
                    rotateCode()
                    onCodeRotated?(code)
                }
                return true
            }
        }
        return false
    }

    public func revoke(deviceMid: String) {
        keys.removeValue(forKey: deviceMid)
        persistKeys()
    }

    public var pairedDeviceCount: Int { keys.count }
    public var pairedDeviceIDs: [String] { keys.keys.sorted() }

    /// Legacy location from V1.0; migrated into the Keychain and removed.
    private static var legacyKeysFile: URL {
        ASRModelLocator.supportDirectory.appendingPathComponent("paired-devices.json")
    }

    private func loadStoredKeys() {
        if let blob = Keychain.load(account: Keychain.pairedDeviceKeysAccount),
           let decoded = try? JSONDecoder().decode([String: String].self, from: blob) {
            keys = decoded.compactMapValues { Data(base64Encoded: $0) }
            try? FileManager.default.removeItem(at: Self.legacyKeysFile)
            return
        }
        guard let blob = try? Data(contentsOf: Self.legacyKeysFile),
              let decoded = try? JSONDecoder().decode([String: String].self, from: blob) else { return }
        keys = decoded.compactMapValues { Data(base64Encoded: $0) }
        if !keys.isEmpty {
            persistKeys()
        }
        try? FileManager.default.removeItem(at: Self.legacyKeysFile)
    }

    private func persistKeys() {
        guard persist else { return }
        let encoded = keys.mapValues { $0.base64EncodedString() }
        guard let data = try? JSONEncoder().encode(encoded) else { return }
        Keychain.save(data, account: Keychain.pairedDeviceKeysAccount)
        try? FileManager.default.removeItem(at: Self.legacyKeysFile)
    }
}
