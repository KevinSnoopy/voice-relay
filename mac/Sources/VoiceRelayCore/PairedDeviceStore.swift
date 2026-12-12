import Foundation
import CryptoKit

public struct PairedDevice: Codable, Equatable, Identifiable {
    public var deviceID: String
    public var publicKey: Data
    public var name: String
    public var addedAt: Date
    public var lastSeen: Date?

    public var id: String { deviceID }

    /// `A1B2-C3D4-E5F6-7890`: short SHA-256 prefix shown in the UI.
    public var publicKeyFingerprint: String {
        let hex = RelayCrypto.sha256(publicKey).prefix(8).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return String(hex[start..<hex.index(start, offsetBy: 4)])
        }.joined(separator: "-")
    }
}

/// Allowlist of phones that may use v2 AUTH. Records live in the Keychain;
/// revoking one makes the next AUTH fail immediately (no reconnect grace).
public final class PairedDeviceStore {
    private var devices: [String: PairedDevice] = [:]
    private let persist: Bool
    private let lock = NSLock()
    private let saveLock = NSLock()
    private var lastTouchPersistedAt = Date.distantPast
    private static let account = "paired-device-records-v2"

    public init(persist: Bool = true) {
        self.persist = persist
        if persist { load() }
    }

    public static func deviceID(forPublicKey key: Data) -> String {
        RelayCrypto.sha256(key).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    public func enroll(publicKey: Data, name: String, now: Date = Date()) -> PairedDevice {
        let id = Self.deviceID(forPublicKey: publicKey)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = PairedDevice(
            deviceID: id,
            publicKey: publicKey,
            name: trimmed.isEmpty ? "手机" : String(trimmed.prefix(64)),
            addedAt: now,
            lastSeen: nil
        )
        lock.lock()
        devices[id] = device
        lock.unlock()
        save()
        return device
    }

    public func verify(deviceID: String, signature: Data, challenge: Data, mid: String) -> Bool {
        lock.lock()
        let device = devices[deviceID]
        lock.unlock()
        guard let device,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: device.publicKey) else {
            return false
        }
        return key.isValidSignature(signature, for: RelayCrypto.authMessage(mid: mid, challenge: challenge))
    }

    public func touch(deviceID: String, now: Date = Date()) {
        lock.lock()
        var device = devices[deviceID]
        device?.lastSeen = now
        devices[deviceID] = device
        // Authentication is a hot path; do not rewrite the Keychain on every
        // reconnect. lastSeen is diagnostic only and can lag by a minute.
        let shouldPersist = now.timeIntervalSince(lastTouchPersistedAt) >= 60
        if shouldPersist { lastTouchPersistedAt = now }
        lock.unlock()
        if shouldPersist { save() }
    }

    public func revoke(_ deviceID: String) {
        lock.lock()
        devices.removeValue(forKey: deviceID)
        lock.unlock()
        save()
    }

    public func contains(_ deviceID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return devices[deviceID] != nil
    }

    public var all: [PairedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return devices.values.sorted { $0.addedAt > $1.addedAt }
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return devices.count
    }

    private func load() {
        guard let blob = Keychain.load(account: Self.account),
              let decoded = try? JSONDecoder().decode([String: PairedDevice].self, from: blob) else { return }
        devices = decoded
    }

    private func save() {
        guard persist else { return }
        // Serialize snapshot+write. Taking the snapshot outside this lock can
        // let an older snapshot overwrite a newer revoke (resurrecting a device
        // after restart).
        saveLock.lock()
        defer { saveLock.unlock() }
        lock.lock()
        let snapshot = devices
        lock.unlock()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        Keychain.save(data, account: Self.account)
    }
}