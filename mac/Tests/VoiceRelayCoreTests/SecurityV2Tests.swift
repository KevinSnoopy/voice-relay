import XCTest
import Network
import CryptoKit
import Security
@testable import VoiceRelayCore

final class SecurityV2Tests: XCTestCase {
    // MARK: - Address rules

    func testPrivateSourceClassification() {
        for value in ["127.0.0.1", "10.1.2.3", "172.20.0.1", "192.168.2.18",
                      "169.254.10.2", "100.64.0.1", "::1", "[::1]", "fe80::1%en0",
                      "fd12:3456::1", "::ffff:192.168.1.2", "localhost"] {
            XCTAssertTrue(AddressClassifier.isPrivate(value), value)
        }
        for value in ["8.8.8.8", "1.1.1.1", "2408:8207:1234::1", "2001:4860:4860::8888"] {
            XCTAssertFalse(AddressClassifier.isPrivate(value), value)
        }
    }

    func testIPv6ScopeAndDisplay() {
        XCTAssertEqual(AddressClassifier.scope(for: "2408:8207::1"), .global)
        XCTAssertEqual(AddressClassifier.scope(for: "fd12:3456::1"), .uniqueLocal)
        XCTAssertEqual(AddressClassifier.scope(for: "fe80::1%en0"), .linkLocal)
        XCTAssertEqual(AddressClassifier.scope(for: "::1"), .loopback)
        let gua = LocalAddress(ip: "2408:8207::1", family: .ipv6, scope: .global)
        XCTAssertTrue(gua.isPublicIPv6)
        XCTAssertEqual(gua.display(port: 8787), "[2408:8207::1]:8787")
        XCTAssertEqual(gua.jsonObject["family"] as? String, "ipv6")
    }

    func testHostPortSplitting() {
        XCTAssertEqual(AddressClassifier.splitHostPort("[::1]:8787")?.host, "::1")
        XCTAssertEqual(AddressClassifier.splitHostPort("[::1]:8787")?.port, 8787)
        XCTAssertEqual(AddressClassifier.splitHostPort("fe80::1%en0")?.host, "fe80::1")
        XCTAssertNil(AddressClassifier.splitHostPort("fe80::1%en0")?.port)
        XCTAssertEqual(AddressClassifier.splitHostPort("192.168.1.2:9000")?.port, 9000)
        // `::1:8787` is a valid IPv6 address; treating the tail as a port would
        // be ambiguous, so only brackets may carry a port.
        XCTAssertEqual(AddressClassifier.splitHostPort("::1:8787")?.host, "::1:8787")
        XCTAssertNil(AddressClassifier.splitHostPort("::1:8787")?.port)
        XCTAssertNil(AddressClassifier.splitHostPort("[::1]8787"))
    }

    func testLocalAddressesKeepBareIPv6() {
        for address in LocalAddressEnumerator.all() where address.family == .ipv6 {
            XCTAssertFalse(address.ip.hasPrefix("["), address.ip)
            if address.scope == .linkLocal {
                XCTAssertTrue(address.ip.contains("%"), address.ip)
            }
        }
    }

    // MARK: - Rate limit

    func testAuthGuardBansAfterTenFailures() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let guardrail = AuthGuard(now: { clock })
        for _ in 0..<9 { XCTAssertFalse(guardrail.recordFailure("8.8.8.8")) }
        XCTAssertFalse(guardrail.isBanned("8.8.8.8"))
        XCTAssertTrue(guardrail.recordFailure("8.8.8.8"))
        XCTAssertTrue(guardrail.isBanned("8.8.8.8"))
        XCTAssertFalse(guardrail.isBanned("9.9.9.9"))
        clock += 601
        XCTAssertFalse(guardrail.isBanned("8.8.8.8"))
    }

    func testAuthGuardWindowDropsOldFailures() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let guardrail = AuthGuard(now: { clock })
        for _ in 0..<9 { guardrail.recordFailure("10.0.0.9") }
        clock += 61
        guardrail.recordFailure("10.0.0.9")
        XCTAssertFalse(guardrail.isBanned("10.0.0.9"))
        guardrail.recordSuccess("10.0.0.9")
        XCTAssertFalse(guardrail.isBanned("10.0.0.9"))
    }

    /// A rotating-address flood is the only path that triggers eviction; it used
    /// to mutate the tracking dictionaries while iterating their keys view.
    func testAuthGuardSurvivesSourceFlood() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let guardrail = AuthGuard(now: { clock })
        for index in 0..<4_200 {
            guardrail.recordFailure("10.\(index / 256).\(index % 256).1")
        }
        // Past the window the guard must behave like a fresh instance.
        clock += 61
        XCTAssertFalse(guardrail.isBanned("10.0.0.1"))
        for _ in 0..<9 { XCTAssertFalse(guardrail.recordFailure("10.0.0.1")) }
        XCTAssertTrue(guardrail.recordFailure("10.0.0.1"))
        XCTAssertTrue(guardrail.isBanned("10.0.0.1"))
    }

    // MARK: - One-time QR secret

    private func pairProof(secret: String, mid: String, devicePub: Data, challenge: Data) -> Data {
        let raw = Data(base64Encoded: base64urlToStandard(secret)) ?? Data()
        return RelayCrypto.hmacSHA256(
            key: RelayCrypto.sha256(raw),
            message: RelayCrypto.pairMessage(mid: mid, devicePub: devicePub, challenge: challenge)
        )
    }

    private func base64urlToStandard(_ value: String) -> String {
        var text = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return text
    }

    func testPendingSecretIsSingleUseAndBound() {
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let device = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let challenge = Data(repeating: 7, count: 32)
        let secret = pairing.issuePendingSecret()
        let proof = pairProof(secret: secret, mid: pairing.mid, devicePub: device, challenge: challenge)

        XCTAssertFalse(pairing.verifyPair(devicePub: device, proof: proof, challenge: Data(repeating: 8, count: 32)))
        XCTAssertTrue(pairing.verifyPair(devicePub: device, proof: proof, challenge: challenge))
        XCTAssertFalse(pairing.verifyPair(devicePub: device, proof: proof, challenge: challenge), "reuse must fail")
    }

    func testPendingSecretRejectsWrongProofAndWrongMid() {
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let device = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let challenge = Data(repeating: 1, count: 32)
        let secret = pairing.issuePendingSecret()
        XCTAssertFalse(pairing.verifyPair(devicePub: device, proof: Data(repeating: 0, count: 32), challenge: challenge))
        let otherMidProof = pairProof(secret: secret, mid: "other-mac", devicePub: device, challenge: challenge)
        XCTAssertFalse(pairing.verifyPair(devicePub: device, proof: otherMidProof, challenge: challenge))
        let good = pairProof(secret: secret, mid: pairing.mid, devicePub: device, challenge: challenge)
        XCTAssertTrue(pairing.verifyPair(devicePub: device, proof: good, challenge: challenge))
    }

    func testPendingSecretExpires() {
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let device = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let challenge = Data(repeating: 2, count: 32)
        let secret = pairing.issuePendingSecret(ttl: -1)
        let proof = pairProof(secret: secret, mid: pairing.mid, devicePub: device, challenge: challenge)
        XCTAssertFalse(pairing.verifyPair(devicePub: device, proof: proof, challenge: challenge))
    }

    func testPendingSecretOnlyOneConcurrentPairWins() {
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let device = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let challenge = Data(repeating: 4, count: 32)
        let secret = pairing.issuePendingSecret()
        let proof = pairProof(secret: secret, mid: pairing.mid, devicePub: device, challenge: challenge)

        let lock = NSLock()
        var successes = 0
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            if pairing.verifyPair(devicePub: device, proof: proof, challenge: challenge) {
                lock.lock()
                successes += 1
                lock.unlock()
            }
        }
        XCTAssertEqual(successes, 1, "a QR secret may enroll exactly one device")
    }

    // MARK: - Device records

    func testPairedDeviceStoreVerifyAndRevoke() throws {
        let store = PairedDeviceStore(persist: false)
        let key = Curve25519.Signing.PrivateKey()
        let device = store.enroll(publicKey: key.publicKey.rawRepresentation, name: "iPhone")
        XCTAssertEqual(device.deviceID, PairedDeviceStore.deviceID(forPublicKey: key.publicKey.rawRepresentation))
        XCTAssertEqual(store.count, 1)

        let challenge = Data(repeating: 3, count: 32)
        let message = RelayCrypto.authMessage(mid: "mac-1", challenge: challenge)
        let signature = try key.signature(for: message)
        XCTAssertTrue(store.verify(deviceID: device.deviceID, signature: signature, challenge: challenge, mid: "mac-1"))
        XCTAssertFalse(store.verify(deviceID: device.deviceID, signature: signature, challenge: Data(repeating: 4, count: 32), mid: "mac-1"))

        store.revoke(device.deviceID)
        XCTAssertFalse(store.verify(deviceID: device.deviceID, signature: signature, challenge: challenge, mid: "mac-1"))
    }

    func testTLSIdentityPersistsFingerprint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vr-tls-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try TLSIdentity.loadOrCreate(directory: directory)
        let second = try TLSIdentity.loadOrCreate(directory: directory)
        XCTAssertEqual(first.fingerprint, second.fingerprint)
        XCTAssertEqual(first.fingerprint.count, 64)
        XCTAssertFalse(first.certificateDER.isEmpty)
    }

    // MARK: - TLS integration

    private static let sharedIdentity: TLSIdentity = {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vr-tls-shared")
        return try! TLSIdentity.loadOrCreate(directory: directory)
    }()

    private final class TLSClient {
        let connection: NWConnection
        let queue = DispatchQueue(label: "vr.tls.client")
        private var decoder = FrameDecoder()
        private let lock = NSLock()
        private var frames: [MessageType: [Frame]] = [:]
        private var waiters: [MessageType: [XCTestExpectation]] = [:]
        let readyExp = XCTestExpectation(description: "tls ready")
        let closedExp = XCTestExpectation(description: "tls closed")
        private(set) var handshakeFailed = false

        init(port: UInt16, fingerprint: String) {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, "voicerelay.local")
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                      let leaf = chain.first else {
                    complete(false)
                    return
                }
                let der = SecCertificateCopyData(leaf) as Data
                complete(TLSIdentity.fingerprint(of: der) == fingerprint)
            }, queue)
            let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            self.connection = NWConnection(
                host: "127.0.0.1",
                port: NWEndpoint.Port(rawValue: port)!,
                using: parameters
            )
            readyExp.assertForOverFulfill = false
            closedExp.assertForOverFulfill = false
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.readyExp.fulfill()
                    self.receive()
                case .failed:
                    self.handshakeFailed = true
                    self.readyExp.fulfill()
                    self.closedExp.fulfill()
                case .cancelled:
                    self.closedExp.fulfill()
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        func waitReady(timeout: TimeInterval = 6) -> Bool {
            XCTWaiter().wait(for: [readyExp], timeout: timeout) == .completed && !handshakeFailed
        }

        func send(_ frame: Frame) {
            connection.send(content: frame.encoded(), completion: .contentProcessed { _ in })
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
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
                if complete || error != nil {
                    self.closedExp.fulfill()
                    return
                }
                self.receive()
            }
        }

        func wait(_ type: MessageType, timeout: TimeInterval = 6) throws -> Frame {
            if let frame = pop(type) { return frame }
            let exp = XCTestExpectation(description: "frame \(type.rawValue)")
            exp.assertForOverFulfill = false
            lock.lock()
            waiters[type, default: []].append(exp)
            lock.unlock()
            guard XCTWaiter().wait(for: [exp], timeout: timeout) == .completed, let frame = pop(type) else {
                throw NSError(domain: "TLSClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "timeout \(type)"])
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

        func close() { connection.cancel() }
    }


    private final class PlainClient {
        let connection: NWConnection
        private let queue = DispatchQueue(label: "vr.plain.client")
        private var decoder = FrameDecoder()
        private let lock = NSLock()
        private var frames: [MessageType: [Frame]] = [:]
        private var waiters: [MessageType: [XCTestExpectation]] = [:]
        let readyExp = XCTestExpectation(description: "plain ready")
        let closedExp = XCTestExpectation(description: "plain closed")

        init(port: UInt16) {
            self.connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            readyExp.assertForOverFulfill = false
            closedExp.assertForOverFulfill = false
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.readyExp.fulfill()
                    self.receive()
                case .failed, .cancelled:
                    self.closedExp.fulfill()
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        func waitReady(timeout: TimeInterval = 6) {
            _ = XCTWaiter().wait(for: [readyExp], timeout: timeout)
        }

        func send(_ frame: Frame) {
            connection.send(content: frame.encoded(), completion: .contentProcessed { _ in })
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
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
                if complete || error != nil {
                    self.closedExp.fulfill()
                    return
                }
                self.receive()
            }
        }

        func wait(_ type: MessageType, timeout: TimeInterval = 6) throws -> Frame {
            if let frame = pop(type) { return frame }
            let exp = XCTestExpectation(description: "plain frame \(type.rawValue)")
            exp.assertForOverFulfill = false
            lock.lock()
            waiters[type, default: []].append(exp)
            lock.unlock()
            guard XCTWaiter().wait(for: [exp], timeout: timeout) == .completed, let frame = pop(type) else {
                throw NSError(domain: "PlainClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "timeout \(type)"])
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

        func close() { connection.cancel() }
    }

    private struct TLSScenario {
        let server: RelayServer
        let settings: AppSettings
        let pairing: PairingStore
        let devices: PairedDeviceStore
        let injector: RecordingInjector
        let qr: [String: Any]
        let identity: TLSIdentity
    }

    private final class RecordingInjector: TextInjecting {
        private let lock = NSLock()
        private var stored: [String] = []
        var texts: [String] { lock.lock(); defer { lock.unlock() }; return stored }
        func inject(_ text: String) -> InjectOutcome {
            lock.lock(); stored.append(text); lock.unlock()
            return InjectOutcome(ok: true, path: .ax, verified: true)
        }
    }

    private final class MockASR: ASREngine {
        var state: ASRState = .ready
        var modelLabel = "MockASR"
        func transcribe(_ samples: [Float], sampleRate: Int) throws -> ASRResult {
            ASRResult(text: "你好世界", asrMs: 1, audioSeconds: 0.1)
        }
    }

    private func startTLSScenario(
        remoteAccess: Bool = false,
        sourceIsPrivate: Bool = true,
        authTimeout: TimeInterval = 5,
        maxConnections: Int = 8,
        legacyListener: Bool = false
    ) throws -> TLSScenario {
        var settings = AppSettings()
        settings.port = Int.random(in: 41000..<60000)
        settings.legacyPort = settings.port + 1
        settings.remoteAccessEnabled = remoteAccess
        let pairing = PairingStore(fixedCode: "123456", persist: false)
        let devices = PairedDeviceStore(persist: false)
        let injector = RecordingInjector()
        let server = RelayServer(
            settings: settings,
            asr: MockASR(),
            pairing: pairing,
            log: RelayLog(directory: FileManager.default.temporaryDirectory.appendingPathComponent("vr-tls-\(UUID().uuidString)")),
            injector: injector,
            devices: devices,
            tlsIdentity: SecurityV2Tests.sharedIdentity,
            legacyListenerEnabled: legacyListener,
            authTimeout: authTimeout,
            authGuard: AuthGuard(config: .init(maxConnections: maxConnections)),
            sourceClassifier: { _ in sourceIsPrivate }
        )
        try server.start()
        Thread.sleep(forTimeInterval: 0.25)
        let qr = try decodeQR(server.pairingJSON())
        return TLSScenario(server: server, settings: settings, pairing: pairing, devices: devices,
                           injector: injector, qr: qr, identity: SecurityV2Tests.sharedIdentity)
    }

    private func decodeQR(_ payload: String) throws -> [String: Any] {
        let normalized = base64urlToStandard(payload)
        guard let data = Data(base64Encoded: normalized),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "QR", code: 1)
        }
        return json
    }

    private func hello(_ client: TLSClient, version: Int = 2) throws -> HelloAckMessage {
        client.send(Frame(type: .hello, payload: try JSONMessage.encode(
            HelloMessage(v: version, client: "test", mid: "phone-mid", name: "测试手机")
        )))
        let frame = try client.wait(.helloAck)
        return try JSONMessage.decode(HelloAckMessage.self, from: frame.payload)
    }

    private func pair(_ client: TLSClient, qr: [String: Any], ack: HelloAckMessage,
                      key: Curve25519.Signing.PrivateKey) throws -> String {
        let secret = qr["secret"] as! String
        let challenge = Data(base64Encoded: ack.challenge)!
        let proof = pairProof(secret: secret, mid: ack.mid,
                              devicePub: key.publicKey.rawRepresentation, challenge: challenge)
        client.send(Frame(type: .pair, payload: try JSONMessage.encode(PairMessage(
            devicePub: key.publicKey.rawRepresentation.base64EncodedString(),
            name: "测试手机",
            proof: proof.base64EncodedString()
        ))))
        let frame = try client.wait(.pairOK)
        return try JSONMessage.decode(PairOKMessage.self, from: frame.payload).deviceID
    }

    private func auth(_ client: TLSClient, ack: HelloAckMessage, deviceID: String,
                      key: Curve25519.Signing.PrivateKey) throws {
        let challenge = Data(base64Encoded: ack.challenge)!
        let signature = try key.signature(for: RelayCrypto.authMessage(mid: ack.mid, challenge: challenge))
        client.send(Frame(type: .auth, payload: try JSONMessage.encode(AuthV2Message(
            deviceID: deviceID, sig: signature.base64EncodedString()
        ))))
        _ = try client.wait(.authOK)
    }

    private func tlsClient(for scenario: TLSScenario) -> TLSClient {
        TLSClient(port: UInt16(scenario.settings.port), fingerprint: scenario.identity.fingerprint)
    }

    // MARK: - Integration cases

    func testTLSv2PairAuthAndCommand() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertTrue(client.waitReady())
        let ack = try hello(client)
        XCTAssertEqual(ack.v, 2)
        XCTAssertEqual(ack.auth, "sig")

        let key = Curve25519.Signing.PrivateKey()
        let deviceID = try pair(client, qr: scenario.qr, ack: ack, key: key)
        XCTAssertEqual(scenario.devices.count, 1)
        try auth(client, ack: ack, deviceID: deviceID, key: key)

        var command = Data([0x10])
        var counter = UInt32(1).littleEndian
        withUnsafeBytes(of: &counter) { command.append(contentsOf: $0) }
        command.append(try JSONMessage.encode(CommandArgs(text: "来自手机")))
        client.send(Frame(type: .command, payload: command))
        let ackFrame = try client.wait(.commandAck)
        let commandAck = try JSONMessage.decode(CommandAckMessage.self, from: ackFrame.payload)
        XCTAssertTrue(commandAck.ok)
        XCTAssertEqual(scenario.injector.texts, ["来自手机"])
    }

    func testPairSecretCannotBeReused() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let first = tlsClient(for: scenario)
        defer { first.close() }
        XCTAssertTrue(first.waitReady())
        let firstAck = try hello(first)
        let key = Curve25519.Signing.PrivateKey()
        _ = try pair(first, qr: scenario.qr, ack: firstAck, key: key)

        let second = tlsClient(for: scenario)
        defer { second.close() }
        XCTAssertTrue(second.waitReady())
        let secondAck = try hello(second)
        let secret = scenario.qr["secret"] as! String
        let challenge = Data(base64Encoded: secondAck.challenge)!
        let proof = pairProof(secret: secret, mid: secondAck.mid,
                              devicePub: key.publicKey.rawRepresentation, challenge: challenge)
        second.send(Frame(type: .pair, payload: try JSONMessage.encode(PairMessage(
            devicePub: key.publicKey.rawRepresentation.base64EncodedString(),
            name: "重复扫码",
            proof: proof.base64EncodedString()
        ))))
        let frame = try second.wait(.pairErr)
        let error = try JSONMessage.decode(ErrorMessage.self, from: frame.payload)
        XCTAssertEqual(error.code, ErrorCode.authFailed)
    }

    func testFingerprintMismatchAbortsTLS() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let client = TLSClient(port: UInt16(scenario.settings.port),
                               fingerprint: String(repeating: "0", count: 64))
        defer { client.close() }
        XCTAssertFalse(client.waitReady(timeout: 5))
        XCTAssertThrowsError(try client.wait(.helloAck, timeout: 1))
    }

    func testReplayOldAuthSignatureFails() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let key = Curve25519.Signing.PrivateKey()
        let first = tlsClient(for: scenario)
        XCTAssertTrue(first.waitReady())
        let firstAck = try hello(first)
        let deviceID = try pair(first, qr: scenario.qr, ack: firstAck, key: key)
        try auth(first, ack: firstAck, deviceID: deviceID, key: key)
        let oldChallenge = Data(base64Encoded: firstAck.challenge)!
        let oldSignature = try key.signature(for: RelayCrypto.authMessage(mid: firstAck.mid, challenge: oldChallenge))
        first.close()

        let second = tlsClient(for: scenario)
        defer { second.close() }
        XCTAssertTrue(second.waitReady())
        _ = try hello(second)
        second.send(Frame(type: .auth, payload: try JSONMessage.encode(AuthV2Message(
            deviceID: deviceID, sig: oldSignature.base64EncodedString()
        ))))
        let frame = try second.wait(.error)
        let error = try JSONMessage.decode(ErrorMessage.self, from: frame.payload)
        XCTAssertEqual(error.code, ErrorCode.authFailed)
    }

    func testRevokedDeviceCannotAuthenticate() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let key = Curve25519.Signing.PrivateKey()
        let first = tlsClient(for: scenario)
        XCTAssertTrue(first.waitReady())
        let firstAck = try hello(first)
        let deviceID = try pair(first, qr: scenario.qr, ack: firstAck, key: key)
        try auth(first, ack: firstAck, deviceID: deviceID, key: key)
        first.close()

        scenario.devices.revoke(deviceID)
        let second = tlsClient(for: scenario)
        defer { second.close() }
        XCTAssertTrue(second.waitReady())
        let ack = try hello(second)
        let challenge = Data(base64Encoded: ack.challenge)!
        let signature = try key.signature(for: RelayCrypto.authMessage(mid: ack.mid, challenge: challenge))
        second.send(Frame(type: .auth, payload: try JSONMessage.encode(AuthV2Message(
            deviceID: deviceID, sig: signature.base64EncodedString()
        ))))
        let frame = try second.wait(.error)
        let error = try JSONMessage.decode(ErrorMessage.self, from: frame.payload)
        XCTAssertEqual(error.code, ErrorCode.authFailed)
    }


    func testPublicSourceV2DeviceCanAuthenticate() throws {
        let scenario = try startTLSScenario(remoteAccess: true, sourceIsPrivate: false)
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertTrue(client.waitReady())
        let ack = try hello(client)
        let key = Curve25519.Signing.PrivateKey()
        let deviceID = try pair(client, qr: scenario.qr, ack: ack, key: key)
        try auth(client, ack: ack, deviceID: deviceID, key: key)
        XCTAssertTrue(scenario.server.snapshot.connected)
    }

    func testTenFailedAuthsBanTheSource() throws {
        let scenario = try startTLSScenario(authTimeout: 3)
        defer { scenario.server.stop() }
        let key = Curve25519.Signing.PrivateKey()
        // Enroll a device, then sign with the wrong key on every attempt.
        scenario.devices.enroll(publicKey: key.publicKey.rawRepresentation, name: "真手机")
        let wrongKey = Curve25519.Signing.PrivateKey()
        for _ in 0..<10 {
            let client = tlsClient(for: scenario)
            XCTAssertTrue(client.waitReady())
            let ack = try hello(client)
            let challenge = Data(base64Encoded: ack.challenge)!
            let signature = try wrongKey.signature(for: RelayCrypto.authMessage(mid: ack.mid, challenge: challenge))
            client.send(Frame(type: .auth, payload: try JSONMessage.encode(AuthV2Message(
                deviceID: PairedDeviceStore.deviceID(forPublicKey: key.publicKey.rawRepresentation),
                sig: signature.base64EncodedString()
            ))))
            let frame = try client.wait(.error)
            XCTAssertEqual(try JSONMessage.decode(ErrorMessage.self, from: frame.payload).code, ErrorCode.authFailed)
            client.close()
        }
        let blocked = tlsClient(for: scenario)
        defer { blocked.close() }
        XCTAssertFalse(blocked.waitReady(timeout: 3))
        XCTAssertThrowsError(try blocked.wait(.helloAck, timeout: 1))
    }


    func testV2HelloOnPlaintextLegacyPortIsRejected() throws {
        let scenario = try startTLSScenario(legacyListener: true)
        defer { scenario.server.stop() }
        let client = PlainClient(port: UInt16(scenario.settings.legacyPort))
        defer { client.close() }
        client.waitReady()
        client.send(Frame(type: .hello, payload: try JSONMessage.encode(
            HelloMessage(v: 2, client: "test", mid: "phone-mid", name: "测试手机")
        )))
        let frame = try client.wait(.error)
        let error = try JSONMessage.decode(ErrorMessage.self, from: frame.payload)
        XCTAssertEqual(error.code, ErrorCode.protocolMismatch)
        XCTAssertThrowsError(try client.wait(.helloAck, timeout: 1))
    }

    func testUnauthenticatedCommandIsNotProcessed() throws {
        let scenario = try startTLSScenario()
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertTrue(client.waitReady())
        _ = try hello(client)

        var command = Data([0x10])
        var counter = UInt32(1).littleEndian
        withUnsafeBytes(of: &counter) { command.append(contentsOf: $0) }
        command.append(try JSONMessage.encode(CommandArgs(text: "不该出现")))
        client.send(Frame(type: .command, payload: command))
        // The connection must close instead of acknowledging the command.
        XCTAssertEqual(XCTWaiter().wait(for: [client.closedExp], timeout: 3), .completed)
        XCTAssertTrue(scenario.injector.texts.isEmpty)
    }

    func testPublicSourceV1AuthRejected() throws {
        let scenario = try startTLSScenario(remoteAccess: true, sourceIsPrivate: false)
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertTrue(client.waitReady())
        let ack = try hello(client, version: 1)
        XCTAssertEqual(ack.v, 1)
        let challenge = Data(base64Encoded: ack.challenge)!
        let key = RelayCrypto.hkdfSHA256(
            ikm: Data("123456".utf8), salt: Data(ack.mid.utf8),
            info: Data("VoiceRelay-Pairing-v1".utf8)
        )
        client.send(Frame(type: .auth, payload: RelayCrypto.hmacSHA256(key: key, message: challenge)))
        let frame = try client.wait(.error)
        let error = try JSONMessage.decode(ErrorMessage.self, from: frame.payload)
        XCTAssertEqual(error.code, ErrorCode.authFailed)
    }

    func testPublicSourceDroppedWhenRemoteAccessOff() throws {
        let scenario = try startTLSScenario(remoteAccess: false, sourceIsPrivate: false)
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertFalse(client.waitReady(timeout: 4))
        XCTAssertThrowsError(try client.wait(.helloAck, timeout: 1))
        XCTAssertFalse(scenario.server.snapshot.connected)
    }

    func testAuthTimesOut() throws {
        let scenario = try startTLSScenario(authTimeout: 0.5)
        defer { scenario.server.stop() }
        let client = tlsClient(for: scenario)
        defer { client.close() }
        XCTAssertTrue(client.waitReady())
        _ = try hello(client)
        XCTAssertEqual(XCTWaiter().wait(for: [client.closedExp], timeout: 4), .completed)
        XCTAssertFalse(scenario.server.snapshot.connected)
    }

    func testConnectionCapRejectsExtraTLS() throws {
        let scenario = try startTLSScenario(authTimeout: 15, maxConnections: 1)
        defer { scenario.server.stop() }
        let first = tlsClient(for: scenario)
        defer { first.close() }
        XCTAssertTrue(first.waitReady())
        let second = tlsClient(for: scenario)
        defer { second.close() }
        XCTAssertFalse(second.waitReady(timeout: 4))
        XCTAssertThrowsError(try second.wait(.helloAck, timeout: 1))
    }
}