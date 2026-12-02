import Foundation

/// Pure decisions for screen-sharing privacy, kept out of the AppKit layer
/// so they can be unit-tested (docs/11 + doc1 §1.7).
public enum ScreenSharePolicy {
    /// Bundle-id prefix match, case-insensitive. Empty entries are ignored.
    public static func isBlacklisted(bundleId: String?, blacklist: [String]) -> Bool {
        guard let bundleId, !bundleId.isEmpty else { return false }
        let candidate = bundleId.lowercased()
        for entry in blacklist {
            let normalized = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { continue }
            if candidate == normalized || candidate.hasPrefix(normalized) {
                return true
            }
        }
        return false
    }

    /// The video track is muted when the user paused it or a privacy trigger
    /// (Secure Input / password field) is active.
    public static func shouldMute(userPaused: Bool, privacyPaused: Bool) -> Bool {
        userPaused || privacyPaused
    }

    /// 0 or negative disables the auto-stop limit.
    public static func shouldAutoStop(liveSeconds: TimeInterval, limitSeconds: Int) -> Bool {
        guard limitSeconds > 0, liveSeconds >= 0 else { return false }
        return liveSeconds >= TimeInterval(limitSeconds)
    }

    /// Splits a settings text field into a clean blacklist.
    public static func parseBlacklist(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" || $0 == ";" || $0 == "；" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Touchpad (innovation #5)

    /// Mouse control needs three explicit yeses: the Mac setting, a live
    /// authenticated screen session, and a known event type.
    public static func isControlAllowed(controlEnabled: Bool, sessionLive: Bool, authed: Bool) -> Bool {
        controlEnabled && sessionLive && authed
    }

    /// A single fake-mouse event may not jump more than this many points;
    /// protects against runaway deltas from a buggy or hostile client.
    public static func clampPointerDelta(_ value: Double, limit: Double = 240) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, -limit), limit)
    }

    public static func validControlType(_ raw: String) -> Bool {
        ["move", "click", "down", "up", "scroll"].contains(raw)
    }
}
/// Token bucket for touchpad events: at most `limitPerSecond` events in a
/// rolling one-second window. Protects against a buggy or hostile client
/// flooding CGEvent.
public struct ControlEventBudget {
    public let limitPerSecond: Int
    private var windowStart: Date
    private var used: Int

    public init(limitPerSecond: Int = 200, now: Date = Date()) {
        self.limitPerSecond = max(1, limitPerSecond)
        self.windowStart = now
        self.used = 0
    }

    public mutating func allow(at date: Date) -> Bool {
        if date.timeIntervalSince(windowStart) >= 1 {
            windowStart = date
            used = 0
        }
        guard used < limitPerSecond else { return false }
        used += 1
        return true
    }
}
