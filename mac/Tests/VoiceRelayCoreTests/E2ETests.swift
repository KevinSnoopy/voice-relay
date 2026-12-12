import XCTest
import Network
@testable import VoiceRelayCore

/// End-to-end loopback tests over the real TCP server: HELLO → AUTH →
/// STREAM_START → AUDIO → STREAM_STOP → RESULT, with a mock ASR and a
/// recording injector so nothing touches the real accessibility APIs.
final class E2ETests: XCTestCase {
    // MARK: - Mocks

    private final class MockASR: ASREngine {
        var state: ASRState = .ready
        var modelLabel = "MockASR"
        var nextText = "你好世界"

        func transcribe(_ samples: [Float], sampleRate: Int) throws -> ASRResult {
            ASRResult(text: nextText, asrMs: 3, audioSeconds: Double(samples.count) / Double(sampleRate))
        }
    }

    /// Mock ASR that is slow on purpose, so a cancel can arrive while the
    /// recognition is still running (v1.1).
    private final class SlowASR: ASREngine {
        var state: ASRState = .ready
        var modelLabel = "SlowASR"
        var nextText = "你好世界"
        var delay: TimeInterval = 0.4

        func transcribe(_ samples: [Float], sampleRate: Int) throws -> ASRResult {
            Thread.sleep(forTimeInterval: delay)
            return ASRResult(text: nextText, asrMs: 3, audioSeconds: Double(samples.count) / Double(sampleRate))
        }
    }

    private final class RecordingInjector: TextInjecting {
        private let lock = NSLock()
        private var stored: [String] = []

        var texts: [String] {
            lock.lock(); defer { lock.unlock() }
            return stored
        }

        func inject(_ text: String) -> InjectOutcome {
            lock.lock(); stored.append(text); lock.unlock()
            return InjectOutcome(ok: true, path: .ax, verified: true)
        }
    }

    private final class TestClient {
        let readyExp = XCTestExpectation(description: "tcp ready")
        private let connection: NWConnection
        private let queue = DispatchQueue(label: "e2e.client")
        private var decoder = FrameDecoder()
        private let lock = NSLock()
        private var frames: [MessageType: [Frame]] = [:]
        private var waiters: [MessageType: [XCTestExpectation]] = [:]

        init(port: UInt16) {
            self.connection = NWConnection(
                host: "127.0.0.1",
                port: NWEndpoint.Port(rawValue: port)!,
                using: .tcp
            )
        }

        func connect() {
            connection.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    self?.readyExp.fulfill()
                }
            }
            connection.start(queue: queue)
            receive()
        }

        func waitReady(timeout: TimeInterval = 5) {
            _ = XCTWaiter().wait(for: [readyExp], timeout: timeout)
        }

        func send(_ frame: Frame) {
            connection.send(content: frame.encoded(), completion: .contentProcessed { _ in })
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                if let data, !data.isEmpty, let incoming = try? self.decoder.append(data) {
                    var toFulfill: [XCTestExpectation] = []
                    self.lock.lock()
                    for frame in incoming {
                        self.frames[frame.type, default: []].append(frame)
                        if var list = self.waiters[frame.type], !list.isEmpty {
                            toFulfill.append(list.removeFirst())
                            self.waiters[frame.type] = list
                        }
                    }
                    self.lock.unlock()
                    toFulfill.forEach { $0.fulfill() }
                }
                if isComplete || error != nil { return }
                self.receive()
            }
        }

        func wait(_ type: MessageType, timeout: TimeInterval = 8) throws -> Frame {
            if let frame = pop(type) { return frame }
            let exp = XCTestExpectation(description: "frame \(type.rawValue)")
            exp.assertForOverFulfill = false
            lock.lock()
            waiters[type, default: []].append(exp)
            let arrivedEarly = (frames[type]?.isEmpty == false)
            lock.unlock()
            if arrivedEarly {
                exp.fulfill()
            }
            let outcome = XCTWaiter().wait(for: [exp], timeout: timeout)
            guard outcome == .completed, let frame = pop(type) else {
                throw NSError(domain: "E2E", code: 1, userInfo: [NSLocalizedDescriptionKey: "timeout waiting for frame \(type)"])
            }
            return frame
        }

        private func pop(_ type: MessageType) -> Frame? {
            lock.lock(); defer { lock.unlock() }
            guard var list = frames[type], !list.isEmpty else { return nil }
            let frame = list.removeFirst()
            frames[type] = list
            return frame
        }

        func close() {
            connection.cancel()
        }
    }

    // MARK: - Helpers

    private struct Scenario {
        let server: RelayServer
        let injector: RecordingInjector
        let settings: AppSettings
    }

    private func startScenario(asr: ASREngine = MockASR()) throws -> Scenario {
        var settings = AppSettings()
        settings.port = Int.random(in: 21000..<40000)
        settings.legacyPort = settings.port + 1
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let injector = RecordingInjector()
        let server = RelayServer(
            settings: settings,
            asr: asr,
            pairing: pairing,
            log: RelayLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("vr-e2e-\(UUID().uuidString)")),
            injector: injector
        )
        try server.start()
        Thread.sleep(forTimeInterval: 0.25)
        return Scenario(server: server, injector: injector, settings: settings)
    }

    private func authenticatedClient(settings: AppSettings) throws -> TestClient {
        let client = TestClient(port: UInt16(settings.legacyPort))
        client.connect()
        client.waitReady()

        let hello = HelloMessage(client: "e2e", mid: "phone-e2e", name: "测试手机")
        client.send(Frame(type: .hello, payload: try JSONMessage.encode(hello)))
        let ackFrame = try client.wait(.helloAck)
        let ack = try JSONMessage.decode(HelloAckMessage.self, from: ackFrame.payload)
        XCTAssertEqual(ack.v, 1)

        guard let challenge = Data(base64Encoded: ack.challenge) else {
            throw NSError(domain: "E2E", code: 2, userInfo: [NSLocalizedDescriptionKey: "missing challenge"])
        }
        let key = RelayCrypto.hkdfSHA256(
            ikm: Data("123456".utf8),
            salt: Data(ack.mid.utf8),
            info: Data("VoiceRelay-Pairing-v1".utf8)
        )
        let mac = RelayCrypto.hmacSHA256(key: key, message: challenge)
        client.send(Frame(type: .auth, payload: mac))
        _ = try client.wait(.authOK)
        return client
    }

    private func audioPayload(samples: [Float], seq: UInt16 = 0, timestamp: UInt32 = 40) -> Data {
        var data = Data()
        var sequence = seq.littleEndian
        withUnsafeBytes(of: &sequence) { data.append(contentsOf: $0) }
        var stamp = timestamp.littleEndian
        withUnsafeBytes(of: &stamp) { data.append(contentsOf: $0) }
        data.append(PCM16.encode(samples))
        return data
    }

    // MARK: - Tests

    func testLoopbackAudioToInjectedText() throws {
        let scenario = try startScenario()
        defer { scenario.server.stop() }
        let client = try authenticatedClient(settings: scenario.settings)
        defer { client.close() }

        client.send(Frame(type: .streamStart, payload: try JSONMessage.encode(StreamStartMessage())))
        let samples = [Float](repeating: 0.1, count: 3200) // 200 ms
        client.send(Frame(type: .audio, payload: audioPayload(samples: samples)))
        client.send(Frame(type: .streamStop, payload: try JSONMessage.encode(StreamStopMessage(n: 1))))

        let resultFrame = try client.wait(.result, timeout: 10)
        let result = try JSONMessage.decode(ResultMessage.self, from: resultFrame.payload)
        XCTAssertTrue(result.ok, "reason=\(result.reason ?? "-")")
        XCTAssertEqual(result.text, "你好世界")
        XCTAssertEqual(result.path, "ax")
        XCTAssertEqual(result.len, 4)
        XCTAssertEqual(scenario.injector.texts, ["你好世界"])
    }

    func testLoopbackConfirmModeDoesNotInject() throws {
        let scenario = try startScenario()
        defer { scenario.server.stop() }
        let client = try authenticatedClient(settings: scenario.settings)
        defer { client.close() }

        client.send(Frame(type: .streamStart, payload: try JSONMessage.encode(StreamStartMessage())))
        client.send(Frame(type: .audio, payload: audioPayload(samples: [Float](repeating: 0.05, count: 1600))))
        client.send(Frame(
            type: .streamStop,
            payload: try JSONMessage.encode(StreamStopMessage(n: 1, inject: false))
        ))

        let resultFrame = try client.wait(.result, timeout: 10)
        let result = try JSONMessage.decode(ResultMessage.self, from: resultFrame.payload)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.path, "confirm")
        XCTAssertEqual(result.text, "你好世界")
        XCTAssertTrue(scenario.injector.texts.isEmpty, "confirm mode must not inject before CMD 0x10")

        // The phone confirms by sending CMD 0x10 with the reviewed text.
        var command = Data([0x10])
        var counter = UInt32(1).littleEndian
        withUnsafeBytes(of: &counter) { command.append(contentsOf: $0) }
        command.append(try JSONMessage.encode(CommandArgs(text: "你好世界")))
        client.send(Frame(type: .command, payload: command))
        let ackFrame = try client.wait(.commandAck, timeout: 10)
        let ack = try JSONMessage.decode(CommandAckMessage.self, from: ackFrame.payload)
        XCTAssertTrue(ack.ok, "code=\(ack.code ?? "-")")
        XCTAssertEqual(scenario.injector.texts, ["你好世界"])
    }

    /// Cancelling while the recognition is still running must drop the
    /// utterance: the text must never reach the user's cursor (v1.1).
    func testCancelDuringRecognitionDoesNotInject() throws {
        let scenario = try startScenario(asr: SlowASR())
        defer { scenario.server.stop() }
        let client = try authenticatedClient(settings: scenario.settings)
        defer { client.close() }

        client.send(Frame(type: .streamStart, payload: try JSONMessage.encode(StreamStartMessage())))
        client.send(Frame(type: .audio, payload: audioPayload(samples: [Float](repeating: 0.05, count: 1600))))
        client.send(Frame(type: .streamStop, payload: try JSONMessage.encode(StreamStopMessage(n: 1))))

        // The Mac answers the cancel right away so the phone can leave the
        // waiting state, then the slow ASR finishes and must be ignored.
        Thread.sleep(forTimeInterval: 0.1)
        var command = Data([0x07])
        var counter = UInt32(1).littleEndian
        withUnsafeBytes(of: &counter) { command.append(contentsOf: $0) }
        command.append(try JSONMessage.encode(CommandArgs()))
        client.send(Frame(type: .command, payload: command))

        // Give the slow ASR time to finish; nothing may be injected.
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(scenario.injector.texts.isEmpty, "cancelled recognition must not inject")

        // The phone is told the utterance was dropped.
        let resultFrame = try client.wait(.result, timeout: 10)
        let result = try JSONMessage.decode(ResultMessage.self, from: resultFrame.payload)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.reason, "cancelled")
    }

    func testWrongPairingCodeIsRejected() throws {
        let scenario = try startScenario()
        defer { scenario.server.stop() }
        let client = TestClient(port: UInt16(scenario.settings.legacyPort))
        client.connect()
        client.waitReady()
        defer { client.close() }

        let hello = HelloMessage(client: "e2e", mid: "phone-bad", name: "冒名手机")
        client.send(Frame(type: .hello, payload: try JSONMessage.encode(hello)))
        let ackFrame = try client.wait(.helloAck)
        let ack = try JSONMessage.decode(HelloAckMessage.self, from: ackFrame.payload)
        let challenge = Data(base64Encoded: ack.challenge) ?? Data()
        let wrongKey = RelayCrypto.hkdfSHA256(
            ikm: Data("000000".utf8),
            salt: Data(ack.mid.utf8),
            info: Data("VoiceRelay-Pairing-v1".utf8)
        )
        client.send(Frame(type: .auth, payload: RelayCrypto.hmacSHA256(key: wrongKey, message: challenge)))
        let errorFrame = try client.wait(.error, timeout: 8)
        let error = try JSONMessage.decode(ErrorMessage.self, from: errorFrame.payload)
        XCTAssertEqual(error.code, ErrorCode.authFailed)
    }
}