import Foundation
import Security
import CryptoKit
import Network

public enum TLSIdentityError: Error, CustomStringConvertible {
    case openssl(String)
    case importFailed(OSStatus)
    case missingIdentity

    public var description: String {
        switch self {
        case .openssl(let detail): return "openssl failed: \(detail)"
        case .importFailed(let status): return "SecPKCS12Import failed: \(status)"
        case .missingIdentity: return "PKCS#12 has no identity"
        }
    }
}

/// Self-signed P-256 server identity for `voicerelay.local`.
/// The private key never leaves this Mac; the phone pins the SHA-256 of the DER
/// certificate from the QR payload and refuses any other certificate.
public final class TLSIdentity {
    public let identity: SecIdentity
    public let certificateDER: Data
    /// Lowercase hex SHA-256 of the DER certificate.
    public let fingerprint: String

    public init(identity: SecIdentity) throws {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else {
            throw TLSIdentityError.missingIdentity
        }
        self.identity = identity
        self.certificateDER = SecCertificateCopyData(certificate) as Data
        self.fingerprint = TLSIdentity.fingerprint(of: certificateDER)
    }

    public static func fingerprint(of der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// `A1B2 C3D4 …` for human comparison in the UI.
    public var displayFingerprint: String {
        stride(from: 0, to: min(fingerprint.count, 32), by: 4).map { offset in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            let end = fingerprint.index(start, offsetBy: 4)
            return String(fingerprint[start..<end]).uppercased()
        }.joined(separator: " ")
    }

    public static var defaultDirectory: URL {
        ASRModelLocator.supportDirectory.appendingPathComponent("tls", isDirectory: true)
    }

    private static let passphrase = "voicerelay-local-tls"

    /// Loads the persisted identity or creates one with the system LibreSSL
    /// (ecparam + req + pkcs12; no `-pkeyopt`, which LibreSSL does not guarantee).
    public static func loadOrCreate(directory: URL = defaultDirectory) throws -> TLSIdentity {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let p12URL = directory.appendingPathComponent("identity.p12")
        if let data = try? Data(contentsOf: p12URL), let identity = try? importPKCS12(data) {
            return try TLSIdentity(identity: identity)
        }

        let keyURL = directory.appendingPathComponent("key.pem")
        let certURL = directory.appendingPathComponent("cert.pem")
        try? fm.removeItem(at: p12URL)
        try? fm.removeItem(at: keyURL)
        try? fm.removeItem(at: certURL)

        try runOpenSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", keyURL.path])
        try runOpenSSL(["req", "-new", "-x509", "-key", keyURL.path, "-out", certURL.path,
                        "-days", "3650", "-subj", "/CN=voicerelay.local"])
        try runOpenSSL(["pkcs12", "-export", "-inkey", keyURL.path, "-in", certURL.path,
                        "-out", p12URL.path, "-passout", "pass:\(passphrase)", "-name", "VoiceRelay"])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p12URL.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: certURL.path)

        guard let data = try? Data(contentsOf: p12URL) else { throw TLSIdentityError.missingIdentity }
        return try TLSIdentity(identity: importPKCS12(data))
    }

    private static func importPKCS12(_ data: Data) throws -> SecIdentity {
        let options = [kSecImportExportPassphrase as String: passphrase] as CFDictionary
        var rawItems: CFArray?
        let status = SecPKCS12Import(data as CFData, options, &rawItems)
        guard status == errSecSuccess else { throw TLSIdentityError.importFailed(status) }
        guard let items = rawItems as? [[String: Any]],
              let value = items.first?[kSecImportItemIdentity as String] else {
            throw TLSIdentityError.missingIdentity
        }
        return value as! SecIdentity
    }

    private static func runOpenSSL(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = Pipe()
        do {
            try process.run()
        } catch {
            throw TLSIdentityError.openssl(String(describing: error))
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw TLSIdentityError.openssl(detail.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// TLS 1.3-only listener parameters carrying this identity.
    public func makeParameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secIdentity)
        }
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false
        return parameters
    }
}