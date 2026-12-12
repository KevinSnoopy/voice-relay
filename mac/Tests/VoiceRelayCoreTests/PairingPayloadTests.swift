import XCTest
@testable import VoiceRelayCore

final class PairingPayloadTests: XCTestCase {
    func testQRPayloadStaysSmallEnoughToScan() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vr-qr-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let tls = try TLSIdentity.loadOrCreate(directory: dir)
        var settings = AppSettings()
        settings.port = 8787
        let server = RelayServer(
            settings: settings,
            asr: UnavailableASREngine(reason: "test"),
            pairing: PairingStore(fixedCode: "123456", persist: false),
            tlsIdentity: tls
        )

        let encoded = server.pairingJSON()
        // Inlining every interface address produced 883 chars (QR v19 at 230 pt),
        // which phones could not reliably scan.
        XCTAssertLessThan(encoded.count, 500)

        var b64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        let data = try XCTUnwrap(Data(base64Encoded: b64))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(obj["addrs"])
        XCTAssertEqual(obj["v"] as? Int, 2)
        XCTAssertEqual(obj["tlsPort"] as? Int, 8787)
        XCTAssertFalse((obj["ip"] as? String ?? "").isEmpty)
    }
}
