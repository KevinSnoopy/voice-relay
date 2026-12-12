import XCTest
@testable import VoiceRelayCore

final class SettingsCompatibilityTests: XCTestCase {
    func testLegacyJSONKeepsKnownValuesAndDefaultsNewFields() throws {
        let legacy: [String: Any] = [
            "port": 9123,
            "backend": "B",
            "maxRecordSeconds": 90,
            "asrLanguage": "en",
            "sceneOverrides": ["com.apple.dt.xcode": "programmer"],
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        let defaults = AppSettings()

        XCTAssertEqual(decoded.port, 9123)
        XCTAssertEqual(decoded.backend, "B")
        XCTAssertEqual(decoded.maxRecordSeconds, 90)
        XCTAssertEqual(decoded.asrLanguage, "en")
        XCTAssertEqual(decoded.sceneOverrides, ["com.apple.dt.xcode": "programmer"])
        // Fields introduced after the saved JSON must keep their defaults
        // instead of failing the whole decode.
        XCTAssertEqual(decoded.legacyPort, defaults.legacyPort)
        XCTAssertEqual(decoded.remoteAccessEnabled, defaults.remoteAccessEnabled)
        XCTAssertEqual(decoded.screenShareAutoStopMinutes, defaults.screenShareAutoStopMinutes)
    }

    func testEncodeDecodeRoundTripKeepsAllFields() throws {
        var settings = AppSettings()
        settings.port = 9001
        settings.legacyPort = 9002
        settings.remoteAccessEnabled = true
        settings.backend = "B"
        settings.sceneOverrides = ["com.example.app": "polish"]
        settings.screenShareBlacklist = ["com.example.secret"]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
    }
}
