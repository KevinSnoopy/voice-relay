import Foundation
import Darwin

/// IPv4/IPv6 helpers shared by the QR payload, mDNS and the public-source gate.
/// A host string is always stored *bare* (no brackets); bracketed values are
/// only produced for display.
public struct LocalAddress: Equatable, Sendable {
    public enum Family: String, Sendable {
        case ipv4
        case ipv6
    }

    public enum Scope: String, Sendable {
        case global
        case uniqueLocal
        case linkLocal
        case loopback
        case unspecified
    }

    public var ip: String
    public var family: Family
    public var scope: Scope
    /// Interface name, e.g. "en0". Link-local IPv6 keeps it as `%en0` in `ip`.
    public var interface: String?

    public init(ip: String, family: Family, scope: Scope, interface: String? = nil) {
        self.ip = ip
        self.family = family
        self.scope = scope
        self.interface = interface
    }

    public var isPublicIPv6: Bool { family == .ipv6 && scope == .global }

    /// Display form: `[addr]:port` for IPv6, `addr:port` for IPv4.
    public func display(port: Int) -> String {
        family == .ipv6 ? "[\(ip)]:\(port)" : "\(ip):\(port)"
    }

    /// `addrs` entry consumed by the phone.
    public var jsonObject: [String: Any] {
        var value: [String: Any] = ["ip": ip, "family": family.rawValue, "scope": scope.rawValue]
        if let interface { value["if"] = interface }
        return value
    }
}

public enum AddressClassifier {
    /// True when the address cannot be reached from the public Internet:
    /// loopback, RFC1918, link-local, CGNAT, ULA and IPv6 loopback.
    public static func isPrivate(_ raw: String) -> Bool {
        let host = normalizeHost(raw)
        if host.isEmpty { return false }
        if host == "localhost" { return true }
        if host.contains(":") {
            guard let bytes = ipv6Bytes(host) else { return false }
            if bytes.allSatisfy({ $0 == 0 }) { return true }                       // ::
            if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return true } // ::1
            if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return true }      // fe80::/10
            if (bytes[0] & 0xfe) == 0xfc { return true }                          // fc00::/7
            if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
                return isPrivateIPv4(bytes[12], bytes[13], bytes[14], bytes[15]) // ::ffff:a.b.c.d
            }
            return false
        }
        guard let bytes = ipv4Bytes(host) else { return false }
        return isPrivateIPv4(bytes.0, bytes.1, bytes.2, bytes.3)
    }

    public static func scope(for raw: String) -> LocalAddress.Scope {
        let host = normalizeHost(raw)
        if host.contains(":") {
            guard let bytes = ipv6Bytes(host) else { return .global }
            if bytes.allSatisfy({ $0 == 0 }) { return .unspecified }
            if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return .loopback }
            if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return .linkLocal }
            if (bytes[0] & 0xfe) == 0xfc { return .uniqueLocal }
            return .global
        }
        guard let bytes = ipv4Bytes(host) else { return .global }
        if bytes.0 == 127 { return .loopback }
        if bytes.0 == 0 { return .unspecified }
        return .global
    }

    public static func normalizeHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if let zone = value.firstIndex(of: "%") {
            value = String(value[..<zone])
        }
        return value
    }

    private static func isPrivateIPv4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        if a == 10 || a == 127 || a == 0 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 169 && b == 254 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        _ = c; _ = d
        return false
    }

    private static func ipv4Bytes(_ host: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        var addr = in_addr()
        guard inet_pton(AF_INET, host, &addr) == 1 else { return nil }
        let value = UInt32(bigEndian: addr.s_addr)
        return (UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff))
    }

    private static func ipv6Bytes(_ host: String) -> [UInt8]? {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    /// Splits `[::1]:8787`, `fe80::1%en0`, `::1:8787` (ambiguous, rejected) and
    /// plain hosts. Returns nil for ambiguous values so callers never guess.
    public static func splitHostPort(_ raw: String) -> (host: String, port: Int?)? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else { return nil }
            let host = String(value[value.index(after: value.startIndex)..<close])
            guard !host.isEmpty else { return nil }
            let rest = value[value.index(after: close)...]
            if rest.isEmpty { return (normalizeHost(host), nil) }
            guard rest.hasPrefix(":") else { return nil }
            let portText = rest.dropFirst()
            guard let port = Int(portText), (1...65535).contains(port) else { return nil }
            return (normalizeHost(host), port)
        }
        let colonCount = value.filter { $0 == ":" }.count
        if colonCount > 1 {
            // Bare IPv6 has no unambiguous host/port split; require brackets for a port.
            guard ipv6Bytes(normalizeHost(value)) != nil else { return nil }
            return (normalizeHost(value), nil)
        }
        if colonCount == 1 {
            let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port) else { return nil }
            return (normalizeHost(String(parts[0])), port)
        }
        return (normalizeHost(value), nil)
    }
}

public enum LocalAddressEnumerator {
    /// Enumerates en*/bridge* interfaces, GUA first, then ULA, IPv4, link-local.
    public static func all() -> [LocalAddress] {
        var result: [LocalAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            defer { pointer = interface.ifa_next }
            guard let addr = interface.ifa_addr else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            guard (interface.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            switch Int32(addr.pointee.sa_family) {
            case AF_INET:
                guard let host = numericHost(addr), !host.hasPrefix("127.") else { continue }
                result.append(LocalAddress(ip: host, family: .ipv4, scope: .global, interface: name))
            case AF_INET6:
                guard var host = numericHost(addr) else { continue }
                if host.hasPrefix("fe80") || host.hasPrefix("FE80") {
                    let scopeID = UInt32(addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_scope_id })
                    var zoneBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    let zone = if_indextoname(scopeID, &zoneBuffer).map { String(cString: $0) } ?? name
                    if !host.contains("%") { host += "%\(zone)" }
                }
                let scope = AddressClassifier.scope(for: host)
                if scope == .loopback || scope == .unspecified { continue }
                result.append(LocalAddress(ip: host, family: .ipv6, scope: scope, interface: name))
            default:
                continue
            }
        }
        return result.sorted { rank($0) < rank($1) }
    }

    public static func gua() -> [LocalAddress] { all().filter(\.isPublicIPv6) }

    private static func rank(_ address: LocalAddress) -> Int {
        switch (address.family, address.scope) {
        case (.ipv6, .global): return 0
        case (.ipv6, .uniqueLocal): return 1
        case (.ipv4, _): return 2
        case (.ipv6, .linkLocal): return 3
        default: return 4
        }
    }

    private static func numericHost(_ addr: UnsafePointer<sockaddr>) -> String? {
        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let length = socklen_t(addr.pointee.sa_len)
        guard getnameinfo(addr, length, &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: hostname)
    }
}