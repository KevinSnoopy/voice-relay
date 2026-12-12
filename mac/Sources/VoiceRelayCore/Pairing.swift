import Foundation

/// Pairing code and long-term device keys.
/// First connection derives a key from the 6-digit code; the key is stored in the
/// macOS Keychain and the pairing code rotates so a photographed QR cannot be reused.
///
/// `Server` calls `verify`/`verifyPair` on its serial queue while the menu-bar UI
/// reads `code`/`pairedDeviceIDs` on the main thread, so every mutable field is
/// guarded by a lock.
public final class PairingStore {
    public var code: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedCode
    }

    public let mid: String
    private let persist: Bool
    private var storedCode: String
    private var keys: [String: Data]
    private let stateLock = NSLock()
    private let pendingLock = NSLock()
    private var pendingSecretHash: Data?
    private var pendingExpiresAt: Date?
    private var cachedSecret: (secret: String, expiresAt: Date)?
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
            self.storedCode = fixedCode
        } else if persist, let stored = UserDefaults.standard.string(forKey: Self.codeKey) {
            self.storedCode = stored
        } else {
            self.storedCode = Self.generateCode()
            if persist { UserDefaults.standard.set(self.storedCode, forKey: Self.codeKey) }
        }

        self.keys = [:]
        if persist {
            loadStoredKeys()
        }
    }

    private static func generateCode() -> String {
        String(format: "%06d", Int.random(in: 0...999999))
    }

    public func rotateCode() {
        stateLock.lock()
        storedCode = Self.generateCode()
        let value = storedCode
        if persist { persistCode(value) }
        stateLock.unlock()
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
        stateLock.lock()
        defer { stateLock.unlock() }
        return keys[deviceMid]
    }

    /// Verifies AUTH. On success with the current pairing code, remembers the device key.
    public func verify(deviceMid: String, challenge: Data, mac: Data, presentedCode: String? = nil) -> Bool {
        stateLock.lock()
        let storedKey = keys[deviceMid]
        let currentCode = storedCode
        stateLock.unlock()

        let candidates: [Data]
        if let storedKey {
            candidates = [storedKey]
        } else if let presentedCode, presentedCode == currentCode {
            candidates = [derivedKey(from: presentedCode)]
        } else {
            candidates = [derivedKey(from: currentCode)]
        }
        for key in candidates {
            let expected = RelayCrypto.hmacSHA256(key: key, message: challenge)
            guard RelayCrypto.timingSafeEqual(expected, mac) else { continue }

            var rotated: String?
            stateLock.lock()
            if storedKey != nil {
                // A concurrent revoke wins over an in-flight verification.
                guard keys[deviceMid] != nil else {
                    stateLock.unlock()
                    return false
                }
            } else if keys[deviceMid] == nil {
                // Accept a newly presented code only if it is still the code we
                // validated before computing the HMAC. If another connection
                // rotated it meanwhile, this pairing must fail.
                guard storedCode == currentCode else {
                    stateLock.unlock()
                    return false
                }
                keys[deviceMid] = key
                // One-time pairing: the displayed code/QR stops working after
                // the first successful pairing. Known devices keep their keys.
                storedCode = Self.generateCode()
                rotated = storedCode
                // Persist while still holding the state lock so a concurrent
                // revoke cannot write an older allowlist after this write.
                if persist {
                    writeKeys(keys)
                    persistCode(storedCode)
                }
            }
            stateLock.unlock()

            if let rotated {
                onCodeRotated?(rotated)
            }
            return true
        }
        return false
    }

    public func revoke(deviceMid: String) {
        stateLock.lock()
        keys.removeValue(forKey: deviceMid)
        if persist { writeKeys(keys) }
        stateLock.unlock()
    }

    // MARK: - v2 one-time QR secret

    /// Generates a fresh 256-bit secret and returns its base64url form for the
    /// QR. Only SHA-256(secret) is kept; issuing a new secret invalidates the
    /// previous one, so two visible QR codes can never both pair.
    public func issuePendingSecret(ttl: TimeInterval = 120, now: Date = Date()) -> String {
        let value = Self.makeSecret(ttl: ttl, now: now)
        pendingLock.lock()
        installPendingLocked(value)
        pendingLock.unlock()
        return value.encoded
    }

    /// Reuses the current secret while it is still valid; rotates it when the
    /// QR expires so a displayed code never becomes silently unusable.
    public func ensurePendingSecret(ttl: TimeInterval = 120, now: Date = Date()) -> (secret: String, expiresAt: Date) {
        pendingLock.lock()
        if let cached = cachedSecret, let expiry = pendingExpiresAt, expiry > now {
            pendingLock.unlock()
            return (cached.secret, expiry)
        }
        let value = Self.makeSecret(ttl: ttl, now: now)
        installPendingLocked(value)
        pendingLock.unlock()
        return (value.encoded, value.expiry)
    }

    /// Makes `value` the only secret that can pair. Caller holds `pendingLock`.
    private func installPendingLocked(_ value: (encoded: String, raw: Data, expiry: Date)) {
        pendingSecretHash = RelayCrypto.sha256(value.raw)
        pendingExpiresAt = value.expiry
        cachedSecret = (value.encoded, value.expiry)
    }

    public var pendingExpiry: Date? {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pendingExpiresAt
    }

    private static func makeSecret(ttl: TimeInterval, now: Date) -> (encoded: String, raw: Data, expiry: Date) {
        let raw = RelayCrypto.randomBytes(32)
        let encoded = raw.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return (encoded, raw, now.addingTimeInterval(ttl))
    }

    /// Verifies `proof = HMAC-SHA256(SHA-256(secret), pairMessage)`.
    /// Consumes the secret on success; expired or reused secrets fail. The
    /// comparison and the consume happen under the same lock so two PAIR
    /// frames racing with the same QR cannot both enroll a device.
    public func verifyPair(devicePub: Data, proof: Data, challenge: Data, now: Date = Date()) -> Bool {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        guard let hash = pendingSecretHash, let expiry = pendingExpiresAt else { return false }
        guard expiry > now else {
            clearPendingSecretLocked()
            return false
        }
        let expected = RelayCrypto.hmacSHA256(
            key: hash,
            message: RelayCrypto.pairMessage(mid: mid, devicePub: devicePub, challenge: challenge)
        )
        guard RelayCrypto.timingSafeEqual(expected, proof) else { return false }
        clearPendingSecretLocked()
        return true
    }

    public func clearPendingSecret() {
        pendingLock.lock()
        clearPendingSecretLocked()
        pendingLock.unlock()
    }

    private func clearPendingSecretLocked() {
        pendingSecretHash = nil
        pendingExpiresAt = nil
        cachedSecret = nil
    }

    public var pairedDeviceCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return keys.count
    }

    public var pairedDeviceIDs: [String] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return keys.keys.sorted()
    }

    // MARK: - Persistence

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
        stateLock.lock()
        let snapshot = keys
        stateLock.unlock()
        writeKeys(snapshot)
    }

    private func writeKeys(_ snapshot: [String: Data]) {
        guard persist else { return }
        let encoded = snapshot.mapValues { $0.base64EncodedString() }
        guard let data = try? JSONEncoder().encode(encoded) else { return }
        Keychain.save(data, account: Keychain.pairedDeviceKeysAccount)
        try? FileManager.default.removeItem(at: Self.legacyKeysFile)
    }

    private func persistCode(_ value: String) {
        guard persist else { return }
        UserDefaults.standard.set(value, forKey: Self.codeKey)
    }
}
