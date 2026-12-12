import Foundation

/// Per-source authentication rate limit. Deliberately independent from the
/// server queue so it can be unit-tested with an injected clock.
public final class AuthGuard {
    public struct Config: Equatable {
        public var window: TimeInterval
        public var maxFailures: Int
        public var banDuration: TimeInterval
        public var maxConnections: Int

        public init(
            window: TimeInterval = 60,
            maxFailures: Int = 10,
            banDuration: TimeInterval = 600,
            maxConnections: Int = 8
        ) {
            self.window = window
            self.maxFailures = maxFailures
            self.banDuration = banDuration
            self.maxConnections = maxConnections
        }
    }

    public let config: Config
    private let now: () -> Date
    private let lock = NSLock()
    private var failures: [String: [Date]] = [:]
    private var bannedUntil: [String: Date] = [:]
    /// Upper bound on tracked sources so a public attacker rotating addresses
    /// cannot grow these dictionaries without limit.
    private let maxTrackedSources = 4096

    public init(config: Config = Config(), now: @escaping () -> Date = Date.init) {
        self.config = config
        self.now = now
    }

    public func isBanned(_ source: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = bannedUntil[source] else { return false }
        if until <= now() {
            bannedUntil.removeValue(forKey: source)
            return false
        }
        return true
    }

    /// Records one failed authentication. Returns true when this failure
    /// crossed the threshold and the source is now banned.
    @discardableResult
    public func recordFailure(_ source: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let current = now()
        pruneIfNeeded(current)
        var recent = (failures[source] ?? []).filter { current.timeIntervalSince($0) <= config.window }
        recent.append(current)
        if recent.count >= config.maxFailures {
            failures.removeValue(forKey: source)
            bannedUntil[source] = current.addingTimeInterval(config.banDuration)
            pruneIfNeeded(current)
            return true
        }
        failures[source] = recent
        return false
    }

    public func recordSuccess(_ source: String) {
        lock.lock()
        defer { lock.unlock() }
        failures.removeValue(forKey: source)
    }

    public func ban(_ source: String) {
        lock.lock()
        defer { lock.unlock() }
        let current = now()
        bannedUntil[source] = current.addingTimeInterval(config.banDuration)
        pruneIfNeeded(current)
    }

    /// Drops expired bans and stale failure windows. If live entries still
    /// exceed the cap, evict arbitrary oldest keys (dictionary order is stable
    /// enough for a safety valve; no correctness depends on which source wins).
    private func pruneIfNeeded(_ current: Date) {
        guard failures.count + bannedUntil.count > maxTrackedSources else { return }
        bannedUntil = bannedUntil.filter { $0.value > current }
        failures = failures.filter { entries in
            guard let last = entries.value.last else { return false }
            return current.timeIntervalSince(last) <= config.window
        }
        let overflow = failures.count + bannedUntil.count - maxTrackedSources
        if overflow > 0 {
            // Expired bans were already removed above; evict live bans before
            // dropping failure windows so the rate limiter stays useful for the
            // sources that remain tracked.
            // Snapshot the keys: mutating a dictionary while iterating its
            // `keys` view is undefined behaviour and can trap mid-loop.
            for key in Array(bannedUntil.keys).prefix(overflow) {
                bannedUntil.removeValue(forKey: key)
            }
            let remaining = failures.count + bannedUntil.count - maxTrackedSources
            if remaining > 0 {
                for key in Array(failures.keys).prefix(remaining) {
                    failures.removeValue(forKey: key)
                }
            }
        }
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        failures.removeAll()
        bannedUntil.removeAll()
    }
}