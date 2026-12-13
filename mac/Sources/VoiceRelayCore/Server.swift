import Foundation
import Network
import AppKit

public struct RelaySnapshot: Equatable {
    public var connected: Bool
    public var clientName: String?
    public var level: Int
    public var backend: String
    public var model: String
    public var port: Int
    public var lastError: String?
    public var virtualDevice: String?

    public init(
        connected: Bool = false,
        clientName: String? = nil,
        level: Int = 0,
        backend: String = "A",
        model: String = "未加载",
        port: Int = 8787,
        lastError: String? = nil,
        virtualDevice: String? = nil
    ) {
        self.connected = connected
        self.clientName = clientName
        self.level = level
        self.backend = backend
        self.model = model
        self.port = port
        self.lastError = lastError
        self.virtualDevice = virtualDevice
    }
}

public struct DeliveredText {
    public static let imeUnconfirmedReason = "ime_unconfirmed"

    public var text: String
    public var ok: Bool
    public var path: String
    public var reason: String?
    public var appName: String
    public var bundleId: String
    public var totalMs: Int
    public var asrMs: Int
    public var injectMs: Int
    public var charCount: Int

    public var isConfirmedDelivery: Bool { ok && path != "ime" }

    public var statusLabel: String {
        if path == "ime" { return "已发送到输入法 · 未确认" }
        return ok ? "已上屏" : "未送达"
    }

    public var displayText: String {
        path == "ime" ? "已发送到输入法，等待上屏结果" : text
    }
}

public protocol RelayServerDelegate: AnyObject {
    func relayServer(_ server: RelayServer, didChange snapshot: RelaySnapshot)
    func relayServer(_ server: RelayServer, didDeliver result: DeliveredText)
    func relayServer(_ server: RelayServer, didFail code: Int, message: String)
    func relayServer(_ server: RelayServer, didControlFeedback result: CommandResult)
    func relayServer(_ server: RelayServer, didReceiveAudio level: Int)
}

public extension RelayServerDelegate {
    func relayServer(_ server: RelayServer, didReceiveAudio level: Int) {}
    func relayServer(_ server: RelayServer, didControlFeedback result: CommandResult) {}
}

public enum RelayServerError: Error, CustomStringConvertible {
    case invalidPort(Int)
    case listenerFailed(String)

    public var description: String {
        switch self {
        case .invalidPort(let p): return "invalid port \(p)"
        case .listenerFailed(let detail): return "listener failed: \(detail)"
        }
    }
}

public final class RelayServer {
    public weak var delegate: RelayServerDelegate?

    public private(set) var snapshot = RelaySnapshot()
    public let pairing: PairingStore
    public let devices: PairedDeviceStore
    public let tlsIdentity: TLSIdentity?
    public private(set) var lastText: String = ""

    private var settings: AppSettings
    private let settingsLock = NSLock()
    private let asr: ASREngine
    private let log: RelayLog
    private let queue = DispatchQueue(label: "com.voicerelay.server")
    private let asrQueue = DispatchQueue(label: "com.voicerelay.asr", qos: .userInitiated)
    private let injectQueue = DispatchQueue(label: "com.voicerelay.inject", qos: .userInitiated)
    private let injector: TextInjecting
    private let controller: AppController
    private let virtualSink = VirtualMicSink()
    private var activeBackend: String
    private let textConfigLock = NSLock()
    private var textConfig: TextProcessingConfig
    private let authGuard: AuthGuard
    private let authTimeout: TimeInterval
    private let legacyListenerEnabled: Bool
    /// Test seam: return true when the source is private. Production uses
    /// `AddressClassifier.isPrivate`.
    private let sourceClassifier: ((String) -> Bool)?

    private var listener: NWListener?
    private var legacyListener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var started = false
    private var stateTimer: DispatchSourceTimer?

    public init(
        settings: AppSettings,
        asr: ASREngine,
        pairing: PairingStore,
        log: RelayLog = .shared,
        injector: TextInjecting? = nil,
        devices: PairedDeviceStore? = nil,
        tlsIdentity: TLSIdentity? = nil,
        legacyListenerEnabled: Bool = true,
        authTimeout: TimeInterval = 5,
        authGuard: AuthGuard = AuthGuard(),
        sourceClassifier: ((String) -> Bool)? = nil
    ) {
        self.settings = settings
        self.screenPort = RelayProtocol.screenPort(forControlPort: settings.port)
        self.asr = asr
        self.pairing = pairing
        self.log = log
        self.devices = devices ?? PairedDeviceStore(persist: false)
        self.tlsIdentity = tlsIdentity
        self.legacyListenerEnabled = legacyListenerEnabled
        self.authTimeout = authTimeout
        self.authGuard = authGuard
        self.sourceClassifier = sourceClassifier
        self.controller = AppController(settings: settings)
        self.injector = injector ?? TextInjector(allowPasteFallback: settings.allowPasteInjection)
        self.textConfig = TextProcessingConfig(
            baseURL: settings.aiBaseURL,
            model: settings.aiModel,
            apiKey: Keychain.load(account: Keychain.aiProviderAccount).flatMap { String(data: $0, encoding: .utf8) } ?? "",
            targetLanguage: settings.aiTargetLanguage,
            sceneOverrides: settings.sceneOverrides
        )
        let device = VirtualMicSink.findPreferredDevice()
        self.activeBackend = (settings.backend == "B" && device == nil) ? "A" : settings.backend
        self.snapshot.backend = activeBackend
        self.snapshot.model = asr.modelLabel
        self.snapshot.port = settings.port
        self.snapshot.virtualDevice = device?.name
    }

    /// Applies AI provider settings changed from the menu bar UI. The API key
    /// itself lives in the Keychain, never in UserDefaults.
    public func configureTextProcessing(_ config: TextProcessingConfig) {
        textConfigLock.lock()
        textConfig = config
        textConfigLock.unlock()
        log.event("text_processing_configured", ["base": config.baseURL, "model": config.model, "configured": config.isConfigured])
    }

    private var currentTextConfig: TextProcessingConfig {
        textConfigLock.lock()
        defer { textConfigLock.unlock() }
        return textConfig
    }

    /// UI-driven backend switch. Returns false when B is requested without a virtual device.
    @discardableResult
    public func selectBackend(_ value: String) -> Bool {
        let normalized = value.uppercased()
        guard normalized == "A" || normalized == "B" else { return false }
        if normalized == "B" && VirtualMicSink.findPreferredDevice() == nil { return false }
        queue.async { [weak self] in
            guard let self else { return }
            for client in self.clients.values { self.releaseStream(of: client) }
            self.activeBackend = normalized
            self.snapshot.backend = normalized
            self.publish()
        }
        return true
    }

    public var localIPv4Address: String? {
        Self.localAddresses().first(where: { $0.family == .ipv4 })?.ip
    }

    public var localAddressList: [LocalAddress] { Self.localAddresses() }
    public var publicIPv6Addresses: [LocalAddress] { Self.localAddresses().filter(\.isPublicIPv6) }
    public var tlsFingerprint: String? { tlsIdentity?.fingerprint }
    public var legacyPort: Int { snapshotSettings().legacyPort }
    public var port: Int { snapshotSettings().port }
    public let screenPort: Int

    /// Applies settings changed from the menu bar without dropping connections.
    /// Ports still require a restart; the remote-access gate takes effect now.
    public func apply(_ newSettings: AppSettings) {
        queue.async { [weak self] in
            guard let self else { return }
            self.settingsLock.lock()
            self.settings = newSettings
            self.settingsLock.unlock()
            self.snapshot.port = newSettings.port
            self.publish()
        }
    }

    private func snapshotSettings() -> AppSettings {
        settingsLock.lock()
        defer { settingsLock.unlock() }
        return settings
    }

    public func refreshDevices() {
        queue.async { [weak self] in
            guard let self else { return }
            self.snapshot.virtualDevice = VirtualMicSink.findPreferredDevice()?.name
            self.publish()
        }
    }

    public func start() throws {
        guard !started else { return }
        var startedAny = false
        let config = snapshotSettings()

        if let tlsIdentity {
            guard let port = NWEndpoint.Port(rawValue: UInt16(config.port)) else {
                throw RelayServerError.invalidPort(config.port)
            }
            let listener = try NWListener(using: tlsIdentity.makeParameters(), on: port)
            listener.service = NWListener.Service(
                name: serviceName,
                type: "_voicerelay._tcp",
                txtRecord: Self.txtRecord(
                    version: 2,
                    mid: pairing.mid,
                    port: config.port,
                    name: Host.current().localizedName ?? "Mac",
                    fingerprint: tlsIdentity.fingerprint,
                    legacyPort: config.legacyPort
                )
            )
            configure(listener: listener, secure: true)
            self.listener = listener
            listener.start(queue: queue)
            startedAny = true
        }

        // v1 phones keep working on the LAN through a plaintext listener that
        // never accepts a public source. The TLS port stays the only public one.
        if legacyListenerEnabled, config.legacyPort != config.port,
           let legacyPort = NWEndpoint.Port(rawValue: UInt16(config.legacyPort)) {
            do {
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                parameters.includePeerToPeer = false
                let listener = try NWListener(using: parameters, on: legacyPort)
                // Advertise the legacy endpoint under a distinct instance name so
                // old phones can still discover a plaintext port via Bonjour.
                listener.service = NWListener.Service(
                    name: "\(serviceName) (旧版)",
                    type: "_voicerelay._tcp",
                    txtRecord: Self.txtRecord(
                        version: 1,
                        mid: pairing.mid,
                        port: config.legacyPort,
                        name: Host.current().localizedName ?? "Mac",
                        fingerprint: "",
                        legacyPort: config.legacyPort
                    )
                )
                configure(listener: listener, secure: false)
                self.legacyListener = listener
                listener.start(queue: queue)
                startedAny = true
            } catch {
                log.event("legacy_listener_failed", ["port": config.legacyPort, "error": String(describing: error)])
            }
        }

        guard startedAny else {
            throw RelayServerError.listenerFailed("TLS 身份不可用且旧版端口无法监听")
        }
        started = true
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for client in self.clients.values where client.authed {
                self.sendState(to: client)
            }
        }
        timer.resume()
        stateTimer = timer
        snapshot.port = config.port
        publish()
    }

    private func configure(listener: NWListener, secure: Bool) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.log.event(secure ? "server_ready" : "legacy_ready", ["port": secure ? self.settings.port : self.settings.legacyPort])
                self.publish()
            case .failed(let error):
                self.log.event(secure ? "server_failed" : "legacy_failed", ["error": String(describing: error)])
                self.snapshot.lastError = String(describing: error)
                self.publish()
            case .cancelled:
                self.log.event(secure ? "server_cancelled" : "legacy_cancelled")
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection, secure: secure)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stateTimer?.cancel()
            self.stateTimer = nil
            self.listener?.cancel()
            self.listener = nil
            self.legacyListener?.cancel()
            self.legacyListener = nil
            for client in self.clients.values {
                client.authTimer?.cancel()
                client.connection.cancel()
            }
            self.clients.removeAll()
            self.started = false
            self.snapshot.connected = false
            self.publish()
        }
    }

    public func refreshASRState() {
        queue.async { [weak self] in
            guard let self else { return }
            self.snapshot.model = self.asr.modelLabel
            self.publish()
        }
    }

    public func pairingJSON() -> String {
        let config = snapshotSettings()
        let secret = pairing.ensurePendingSecret()
        let addrs = Self.localAddresses()
        let lanIPv4 = addrs.first(where: { $0.family == .ipv4 && $0.scope != .loopback && $0.scope != .linkLocal })?.ip
        let routableIPv6 = addrs.first(where: { $0.family == .ipv6 && $0.scope != .linkLocal && $0.scope != .loopback })?.ip
        // Keep the QR small enough to scan: the previous payload inlined every
        // interface address (883 chars / QR v19 at 230 pt). A single LAN IPv4
        // is enough; manual entry covers IPv6-only or remote cases.
        let payload: [String: Any] = [
            "v": 2,
            "ip": lanIPv4 ?? routableIPv6 ?? "127.0.0.1",
            // Legacy v1 phones read `ip`/`port`/`tok` and connect in plaintext
            // to the LAN-only listener; v2 phones use tlsPort + pinned `fp`.
            "port": config.legacyPort,
            "tok": pairing.code,
            "exp": Int(secret.expiresAt.timeIntervalSince1970),
            "mid": pairing.mid,
            "name": Host.current().localizedName ?? "Mac",
            "tlsPort": config.port,
            "fp": tlsIdentity?.fingerprint ?? "",
            "secret": secret.secret,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Rotates the one-time secret when a pairing sheet is opened.
    public func beginPairingSession() {
        _ = pairing.issuePendingSecret()
    }

    // MARK: - Connection lifecycle

    private func accept(_ connection: NWConnection, secure: Bool) {
        let source = Self.remoteHost(connection.endpoint)
            ?? Self.remoteHost(connection.currentPath?.remoteEndpoint)
            ?? "unknown"
        let isPrivate = sourceClassifier?(source) ?? AddressClassifier.isPrivate(source)
        let remoteAccessEnabled = snapshotSettings().remoteAccessEnabled

        guard isPrivate || (secure && remoteAccessEnabled) else {
            log.event("client_rejected_public", ["source": source, "secure": secure, "remote": remoteAccessEnabled])
            connection.cancel()
            return
        }
        guard !authGuard.isBanned(source) else {
            log.event("client_banned", ["source": source])
            connection.cancel()
            return
        }
        guard clients.count < authGuard.config.maxConnections else {
            log.event("client_rejected_capacity", ["source": source, "count": clients.count])
            connection.cancel()
            return
        }

        let client = Client(connection: connection, source: source, isPrivate: isPrivate, secure: secure)
        clients[ObjectIdentifier(client)] = client
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + authTimeout)
        timer.setEventHandler { [weak self, weak client] in
            guard let self, let client, !client.authed else { return }
            self.log.event("auth_timeout", ["source": client.source, "secure": client.secure])
            self.close(client)
        }
        timer.resume()
        client.authTimer = timer

        log.event("client_connected", ["id": client.id.uuidString, "source": source, "secure": secure])
        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .ready:
                self.receive(on: client)
            case .failed(let error):
                self.log.event("client_failed", ["error": String(describing: error)])
                self.drop(client)
            case .cancelled:
                self.drop(client)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive(on client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak client] data, _, isComplete, error in
            guard let self, let client else { return }
            if let data, !data.isEmpty {
                do {
                    let frames = try client.decoder.append(data)
                    for frame in frames { self.handle(frame, from: client) }
                } catch {
                    self.log.event("protocol_error", ["error": String(describing: error)])
                    self.sendError(client, code: ErrorCode.protocolMismatch, message: "协议错误")
                    self.flushClose(client)
                    return
                }
            }
            if isComplete || error != nil {
                self.drop(client)
                return
            }
            self.receive(on: client)
        }
    }

    private func drop(_ client: Client) {
        guard clients.removeValue(forKey: ObjectIdentifier(client)) != nil else { return }
        client.authTimer?.cancel()
        client.authTimer = nil
        releaseStream(of: client)
        log.event("client_disconnected", ["id": client.id.uuidString])
        let anyAuthed = clients.values.contains { $0.authed }
        if !anyAuthed {
            snapshot.connected = false
            snapshot.clientName = nil
            snapshot.level = 0
            publish()
        }
    }

    private func close(_ client: Client) {
        client.connection.cancel()
        drop(client)
    }

    /// Stops whatever stream the client is running and releases the backend it
    /// owned. Backend switch, a new STREAM_START, CMD cancel and disconnect all
    /// need this sequence; a missed `virtualSink.stop()` leaks the virtual
    /// device into the next recording.
    private func releaseStream(of client: Client) {
        guard let stream = client.takeStream() else { return }
        stream.levelTimer?.cancel()
        if stream.backend == "B" { virtualSink.stop() }
    }

    /// Sends ERROR frames are queued; give the transport a moment to flush
    /// before tearing the connection down, otherwise clients see a bare EOF.
    private func flushClose(_ client: Client, delay: TimeInterval = 0.25) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.close(client)
        }
    }

    // MARK: - Frame dispatch

    private func handle(_ frame: Frame, from client: Client) {
        let preAuth: Set<MessageType> = [.hello, .auth, .pair, .ping]
        if !client.authed && !preAuth.contains(frame.type) {
            log.event("unauthenticated_frame", ["type": frame.type.rawValue, "source": client.source])
            close(client)
            return
        }
        switch frame.type {
        case .hello:
            handleHello(frame, client)
        case .auth:
            handleAuth(frame, client)
        case .pair:
            handlePair(frame, client)
        case .streamStart:
            handleStreamStart(frame, client)
        case .audio:
            handleAudio(frame, client)
        case .streamStop:
            handleStreamStop(frame, client)
        case .command:
            handleCommand(frame, client)
        case .ping:
            send(Frame(type: .pong, payload: frame.payload), to: client)
        default:
            log.event("unexpected_frame", ["type": frame.type.rawValue])
        }
    }

    private func handleHello(_ frame: Frame, _ client: Client) {
        guard !client.authed else { return }
        guard let hello = try? JSONMessage.decode(HelloMessage.self, from: frame.payload) else {
            sendError(client, code: ErrorCode.protocolMismatch, message: "无法解析 HELLO")
            flushClose(client)
            return
        }
        guard hello.v == 1 || hello.v == 2 else {
            sendError(client, code: ErrorCode.protocolMismatch, message: "协议版本不兼容")
            flushClose(client)
            return
        }
        guard hello.v == 1 || client.secure else {
            sendError(client, code: ErrorCode.protocolMismatch, message: "设备签名认证必须使用 TLS 端口")
            flushClose(client)
            return
        }
        client.hello = hello
        client.challenge = RelayCrypto.randomBytes(32)
        let ack = HelloAckMessage(
            v: hello.v,
            name: Host.current().localizedName ?? "Mac",
            mid: pairing.mid,
            backend: snapshot.backend,
            perms: Permissions.summary,
            challenge: client.challenge.base64EncodedString(),
            model: asr.state == .ready ? "已加载" : "未加载",
            auth: hello.v >= 2 ? "sig" : nil,
            requestIds: true,
            screenPort: screenPort
        )
        sendJSON(ack, type: .helloAck, to: client)
        log.event("hello", ["client": hello.client, "name": hello.name, "v": hello.v, "source": client.source])
    }

    private func handleAuth(_ frame: Frame, _ client: Client) {
        guard let hello = client.hello, !client.challenge.isEmpty else {
            sendError(client, code: ErrorCode.authFailed, message: "缺少 HELLO")
            flushClose(client)
            return
        }
        if hello.v >= 2,
           frame.payload.first == UInt8(ascii: "{"),
           let auth = try? JSONMessage.decode(AuthV2Message.self, from: frame.payload),
           let signature = Data(base64Encoded: auth.sig) {
            guard client.secure else {
                failAuthentication(client, message: "设备签名认证必须使用 TLS")
                return
            }
            guard devices.verify(deviceID: auth.deviceID, signature: signature,
                                 challenge: client.challenge, mid: pairing.mid) else {
                failAuthentication(client, message: "设备未登记或签名无效")
                return
            }
            devices.touch(deviceID: auth.deviceID)
            log.event("auth_ok_v2", ["device": String(auth.deviceID.prefix(8)), "source": client.source])
            completeAuthentication(client, hello: hello)
            return
        }

        // v1 HMAC is legacy-only: it is never accepted from a public source.
        guard client.isPrivate else {
            log.event("auth_v1_public_rejected", ["source": client.source])
            failAuthentication(client, message: "公网来源必须使用设备签名")
            return
        }
        let mac = frame.payload
        guard mac.count == 32 else {
            failAuthentication(client, message: "认证失败")
            return
        }
        guard pairing.verify(deviceMid: hello.mid, challenge: client.challenge, mac: mac) else {
            failAuthentication(client, message: "配对码不正确")
            return
        }
        completeAuthentication(client, hello: hello)
    }

    private func completeAuthentication(_ client: Client, hello: HelloMessage) {
        client.authed = true
        client.authTimer?.cancel()
        client.authTimer = nil
        authGuard.recordSuccess(client.source)
        client.sessionId = UUID().uuidString
        sendJSON(AuthOKMessage(session: client.sessionId), type: .authOK, to: client)
        snapshot.connected = true
        snapshot.clientName = hello.name
        snapshot.lastError = nil
        publish()
        log.event("auth_ok", ["mid": hello.mid, "session": client.sessionId])
        sendState(to: client, probeFields: true)
    }

    private func failAuthentication(_ client: Client, message: String) {
        let banned = authGuard.recordFailure(client.source)
        log.event("auth_failed", ["source": client.source, "banned": banned])
        sendError(client, code: ErrorCode.authFailed, message: message)
        flushClose(client)
    }

    private func handlePair(_ frame: Frame, _ client: Client) {
        guard client.secure else {
            sendJSON(ErrorMessage(code: ErrorCode.authFailed, message: "配对必须使用 TLS"),
                     type: .pairErr, to: client)
            return
        }
        guard let hello = client.hello, hello.v >= 2, !client.challenge.isEmpty else {
            sendJSON(ErrorMessage(code: ErrorCode.protocolMismatch, message: "配对前需要 HELLO"),
                     type: .pairErr, to: client)
            return
        }
        guard let message = try? JSONMessage.decode(PairMessage.self, from: frame.payload),
              let devicePub = Data(base64Encoded: message.devicePub), devicePub.count == 32,
              let proof = Data(base64Encoded: message.proof) else {
            sendJSON(ErrorMessage(code: ErrorCode.authFailed, message: "PAIR 无效"),
                     type: .pairErr, to: client)
            return
        }
        guard pairing.verifyPair(devicePub: devicePub, proof: proof, challenge: client.challenge) else {
            let banned = authGuard.recordFailure(client.source)
            log.event("pair_failed", ["source": client.source, "banned": banned])
            sendJSON(ErrorMessage(code: ErrorCode.authFailed, message: "二维码已过期或已使用"),
                     type: .pairErr, to: client)
            if banned { flushClose(client) }
            return
        }
        let device = devices.enroll(publicKey: devicePub, name: message.name)
        sendJSON(PairOKMessage(deviceID: device.deviceID), type: .pairOK, to: client)
        log.event("pair_ok", ["device": String(device.deviceID.prefix(8)), "source": client.source])
    }

    private func handleStreamStart(_ frame: Frame, _ client: Client) {
        guard client.authed else { return }
        guard let start = try? JSONMessage.decode(StreamStartMessage.self, from: frame.payload) else {
            sendError(client, code: ErrorCode.protocolMismatch, message: "STREAM_START 无效")
            return
        }
        guard start.sr == 16000, start.ch == 1, start.codec == "pcm16" || start.codec == "opus" else {
            sendError(client, code: ErrorCode.protocolMismatch, message: "仅支持 16k 单声道 pcm16/opus")
            return
        }
        let decoder: OpusStreamDecoder?
        if start.codec == "opus" {
            do {
                decoder = try OpusStreamDecoder()
            } catch {
                sendError(client, code: ErrorCode.asrNotReady, message: "Opus 解码器不可用")
                return
            }
        } else {
            decoder = nil
        }
        // Release the previous stream first: its teardown stops the virtual
        // sink on backend B, so starting B before this point would immediately
        // kill the sink that this stream is about to use.
        releaseStream(of: client)
        var backend = activeBackend
        if backend == "B", !startVirtualSink(client) {
            backend = "A"
        }
        let stream = StreamState(codec: start.codec, backend: backend)
        stream.opusDecoder = decoder
        stream.partialEnabled = start.partial ?? false
        client.stream = stream
        log.event("stream_start", ["codec": start.codec, "backend": backend])
        sendLevel(0, to: client)
    }

    /// Starts backend B, falling back to A (and telling the phone) when the
    /// virtual device is missing or refuses to start.
    private func startVirtualSink(_ client: Client) -> Bool {
        guard let device = VirtualMicSink.findPreferredDevice() else {
            fallBackToBackendA(client, reason: "虚拟声卡缺失，已回落后端 A")
            return false
        }
        do {
            try virtualSink.start(device: device)
            return true
        } catch {
            fallBackToBackendA(client, reason: "虚拟声卡启动失败，已回落后端 A")
            return false
        }
    }

    private func fallBackToBackendA(_ client: Client, reason: String) {
        activeBackend = "A"
        snapshot.backend = "A"
        sendError(client, code: ErrorCode.backendUnavailable, message: reason)
        publish()
    }

    private func handleAudio(_ frame: Frame, _ client: Client) {
        guard client.authed, let stream = client.stream else { return }
        guard frame.payload.count >= 6 else { return }
        let payload = frame.payload
        let timestamp = UInt32(payload[payload.startIndex + 2])
            | (UInt32(payload[payload.startIndex + 3]) << 8)
            | (UInt32(payload[payload.startIndex + 4]) << 16)
            | (UInt32(payload[payload.startIndex + 5]) << 24)

        if let last = stream.lastTimestamp, timestamp <= last {
            stream.replayDrops += 1
            return
        }
        stream.lastTimestamp = timestamp
        let audioData = payload.subdata(in: (payload.startIndex + 6)..<payload.endIndex)

        let samples: [Float]
        if stream.codec == "opus" {
            do {
                samples = try stream.opusDecoder!.decode(audioData)
            } catch {
                stream.decodeErrors += 1
                return
            }
        } else {
            samples = PCM16.decode(audioData)
        }
        guard !samples.isEmpty else { return }
        stream.packetCount += 1
        stream.totalSamples += samples.count
        if stream.backend == "B" {
            virtualSink.write(samples)
        } else {
            stream.samples.append(contentsOf: samples)
            if stream.totalSamples > 16000 * 65 {
                if !stream.overflowNotified {
                    stream.overflowNotified = true
                    sendError(client, code: ErrorCode.audioOverflow, message: "音频超过最长录音")
                }
                let overflow = stream.totalSamples - 16000 * 60
                if overflow > 0 { stream.samples.removeFirst(min(overflow, stream.samples.count)) }
                stream.totalSamples = stream.samples.count
            }
        }

        var level: Float = 0
        for sample in samples { level += sample * sample }
        level = sqrt(level / Float(samples.count))
        let mapped = Int(max(0, min(100, level * 320)))
        let now = Date()
        if now.timeIntervalSince(stream.lastLevelSent) >= 0.05 {
            stream.lastLevelSent = now
            sendLevel(mapped, to: client)
            if !stream.receivedAudio {
                stream.receivedAudio = true
                delegate?.relayServer(self, didReceiveAudio: mapped)
            }
            if snapshot.level != mapped {
                snapshot.level = mapped
                publish()
            }
        }
        maybeSendPartial(stream: stream, client: client, level: mapped)
    }

    /// Live preview: periodically re-decode the accumulated audio and push the
    /// partial transcript in a LEVEL message. Throttled so it never competes
    /// with the final STREAM_STOP transcription for long. `level` is passed in
    /// because `snapshot` is owned by the server queue, not the ASR queue.
    private func maybeSendPartial(stream: StreamState, client: Client, level: Int) {
        guard stream.partialEnabled, stream.backend == "A" else { return }
        guard asr.state == .ready else { return }
        let total = stream.samples.count
        guard total >= 16000 / 2, total - stream.partialCoveredSamples >= 16000 / 2 else { return }
        guard Date().timeIntervalSince(stream.lastPartialAt) >= 1.0 else { return }
        guard stream.beginPartial() else { return }
        stream.lastPartialAt = Date()
        stream.partialCoveredSamples = total
        // Keep the preview window bounded so long takes stay responsive.
        let window = Array(stream.samples.suffix(16000 * 20))
        asrQueue.async { [weak self, weak client] in
            guard let self, let client else { return }
            defer { stream.endPartial() }
            guard client.stream === stream, stream.partialEnabled else { return }
            guard let result = try? self.asr.transcribe(window, sampleRate: 16000) else { return }
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != stream.lastPartial else { return }
            stream.lastPartial = text
            self.sendJSON(LevelMessage(level: level, partial: text), type: .level, to: client)
        }
    }

    private func handleStreamStop(_ frame: Frame, _ client: Client) {
        guard client.authed, let stream = client.takeStream() else { return }
        stream.levelTimer?.cancel()
        let samples = stream.samples
        // Tag this utterance so a cancel that arrives while recognition is
        // running can still suppress the injection (v1.1).
        let stopMessage = (try? JSONMessage.decode(StreamStopMessage.self, from: frame.payload))
        let requestId = stopMessage?.requestId
        let utteranceId = client.beginUtterance(requestId: requestId)
        let started = Date()
        log.event("stream_stop", [
            "packets": stream.packetCount,
            "audio_ms": Int(Double(samples.count) / 16000.0 * 1000),
            "expected": stopMessage?.n ?? -1,
            "backend": stream.backend,
        ])

        if stream.backend == "B" {
            virtualSink.stop()
            let total = elapsedMs(since: started)
            log.event("ime_submitted", ["total_ms": total])
            sendResult(
                client,
                text: "",
                ok: false,
                reason: DeliveredText.imeUnconfirmedReason,
                totalMs: total,
                asrMs: 0,
                injectMs: 0,
                path: "ime",
                requestId: requestId
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let front = self.controller.frontApp()
                self.delegate?.relayServer(self, didDeliver: DeliveredText(
                    text: "",
                    ok: false,
                    path: "ime",
                    reason: DeliveredText.imeUnconfirmedReason,
                    appName: front?.name ?? "未知",
                    bundleId: front?.bundleId ?? "",
                    totalMs: total,
                    asrMs: 0,
                    injectMs: 0,
                    charCount: 0
                ))
            }
            return
        }

        guard !samples.isEmpty else {
            sendResult(client, text: "", ok: false, reason: "empty_audio", totalMs: 0, asrMs: 0, injectMs: 0, path: nil, requestId: requestId)
            return
        }
        guard asr.state == .ready else {
            sendError(client, code: ErrorCode.asrNotReady, message: "识别引擎未就绪")
            sendResult(client, text: "", ok: false, reason: "asr_not_ready", totalMs: 0, asrMs: 0, injectMs: 0, path: nil, requestId: requestId)
            return
        }

        let mode = TextMode(rawValue: stopMessage?.mode ?? "raw") ?? .raw
        let shouldInject = stopMessage?.inject ?? true
        let targetLanguage = stopMessage?.lang
        let config = currentTextConfig

        asrQueue.async { [weak self, weak client] in
            guard let self, let client else { return }
            // Clear the active utterance on every exit path so a later cancel
            // can never target a finished recognition. The cancelled-set entry
            // is removed later, after the injection stage has had its chance
            // to observe it.
            defer { client.finishUtterance(utteranceId) }
            do {
                let recognition = try self.asr.transcribe(samples, sampleRate: 16000)
                self.log.event("asr_done", [
                    "asr_ms": recognition.asrMs,
                    "audio_ms": Int(recognition.audioSeconds * 1000),
                    "text_len": recognition.text.count,
                ])
                // The user may cancel while the engine was busy.
                if client.isCancelled(utteranceId) {
                    self.log.event("utterance_cancelled", ["stage": "asr"])
                    client.consumeCancellation(utteranceId)
                    return
                }
                if mode == .command {
                    self.handleVoiceCommand(recognition.text, asrMs: recognition.asrMs, started: started, client: client, requestId: requestId)
                    return
                }
                let processed = TextPipeline.process(
                    recognition.text,
                    mode: mode,
                    targetLanguage: targetLanguage,
                    config: config,
                    frontBundleId: self.controller.frontApp()?.bundleId
                )
                if processed.mode != .raw {
                    self.log.event("text_processed", [
                        "mode": processed.mode.rawValue,
                        "applied": processed.applied,
                        "reason": processed.reason ?? "-",
                    ])
                }
                // Check again: cancelling during text processing must still
                // prevent the injection.
                if client.isCancelled(utteranceId) {
                    self.log.event("utterance_cancelled", ["stage": "process"])
                    client.consumeCancellation(utteranceId)
                    return
                }
                self.deliver(
                    text: processed.text,
                    raw: recognition.text,
                    mode: processed.mode,
                    asrMs: recognition.asrMs,
                    started: started,
                    client: client,
                    inject: shouldInject,
                    utteranceId: utteranceId,
                    requestId: requestId
                )
            } catch {
                self.log.event("asr_error", ["error": String(describing: error)])
                self.sendError(client, code: ErrorCode.asrNotReady, message: "识别失败")
                self.sendResult(client, text: "", ok: false, reason: "asr_failed", totalMs: 0, asrMs: 0, injectMs: 0, path: nil, requestId: requestId)
            }
        }
    }

    private func handleVoiceCommand(_ raw: String, asrMs: Int, started: Date, client: Client, requestId: Int?) {
        guard let command = VoiceCommandMatcher.match(raw) else {
            let total = elapsedMs(since: started)
            log.event("voice_command_unmatched", ["text_len": raw.count])
            sendResult(
                client,
                text: raw,
                ok: false,
                reason: "command_not_recognized",
                totalMs: total,
                asrMs: asrMs,
                injectMs: 0,
                path: "command",
                raw: raw,
                mode: TextMode.command.rawValue,
                requestId: requestId
            )
            return
        }
        let result: CommandResult
        switch command {
        case .switchApp(let query): result = controller.switchApp(matching: query)
        case .nextApp: result = controller.switchToAdjacentApp(backwards: false)
        case .previousApp: result = controller.switchToAdjacentApp(backwards: true)
        case .nextWindow: result = controller.switchToNextWindow()
        case .activateFocus: result = controller.activateInputCursor()
        case .undo: result = controller.undo()
        case .returnKey: result = controller.pressReturn()
        case .backspace(let count): result = controller.backspace(count: count)
        case .selectAll: result = controller.selectAll()
        }
        let total = elapsedMs(since: started)
        let detail = result.ok ? (result.detail ?? "已执行") : "命令未执行：\(result.code)"
        if result.ok, command.changesFocus {
            NotificationCenter.default.post(name: .voiceRelayFocusDidChange, object: nil)
        }
        log.event("voice_command", ["ok": result.ok, "code": result.code, "total_ms": total])
        sendResult(
            client,
            text: detail,
            ok: result.ok,
            reason: result.ok ? nil : result.code,
            totalMs: total,
            asrMs: asrMs,
            injectMs: 0,
            path: "command",
            raw: raw,
            mode: TextMode.command.rawValue,
            requestId: requestId
        )
        if result.ok {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.relayServer(self, didControlFeedback: result)
            }
        }
    }

    private func deliver(text: String, raw: String?, mode: TextMode, asrMs: Int, started: Date, client: Client, inject: Bool, utteranceId: Int = 0, requestId: Int? = nil) {
        guard !text.isEmpty else {
            sendResult(client, text: "", ok: false, reason: "empty_text", totalMs: elapsedMs(since: started), asrMs: asrMs, injectMs: 0, path: nil, requestId: requestId)
            return
        }
        if !inject {
            // Confirm mode: the phone shows the text first and sends an explicit
            // injectText command after the user approves it.
            let total = elapsedMs(since: started)
            log.event("deliver_confirm", ["total_ms": total, "text_len": text.count, "mode": mode.rawValue])
            sendResult(
                client,
                text: text,
                ok: true,
                reason: nil,
                totalMs: total,
                asrMs: asrMs,
                injectMs: 0,
                path: "confirm",
                raw: raw == text ? nil : raw,
                mode: mode == .raw ? nil : mode.rawValue,
                requestId: requestId
            )
            return
        }
        // Never block the main thread on AX readback; injection can take up to ~2 s.
        injectQueue.async { [weak self, weak client] in
            guard let self, let client else { return }
            // Last chance to honour a cancel before touching the user's cursor.
            if utteranceId != 0, client.isCancelled(utteranceId) {
                self.log.event("utterance_cancelled", ["stage": "inject"])
                client.consumeCancellation(utteranceId)
                return
            }
            let injectStarted = Date()
            let outcome = self.injector.inject(text)
            let injectMs = self.elapsedMs(since: injectStarted)
            DispatchQueue.main.async { [weak self, weak client] in
                guard let self, let client else { return }
                let front = self.controller.frontApp()
                let total = self.elapsedMs(since: started)
                if !outcome.ok {
                    let code: Int
                    switch outcome.reason {
                    case "secure_input": code = ErrorCode.secureInput
                    case "no_accessibility", "no_focus": code = ErrorCode.noFocus
                    default: code = ErrorCode.unsupportedTarget
                    }
                    self.sendError(client, code: code, message: outcome.reason ?? "注入失败")
                }
                if outcome.ok { self.lastText = text }
                self.sendResult(
                    client,
                    text: text,
                    ok: outcome.ok,
                    reason: outcome.reason,
                    totalMs: total,
                    asrMs: asrMs,
                    injectMs: injectMs,
                    path: outcome.path.rawValue,
                    raw: raw == text ? nil : raw,
                    mode: mode == .raw ? nil : mode.rawValue,
                    requestId: requestId
                )
                self.log.event("inject_done", [
                    "ok": outcome.ok,
                    "path": outcome.path.rawValue,
                    "inject_ms": injectMs,
                    "total_ms": total,
                    "front_app": front?.bundleId ?? "-",
                    "text_len": text.count,
                    "verified": outcome.verified,
                    "focus_stable": outcome.focusStable,
                ])
                let delivered = DeliveredText(
                    text: text,
                    ok: outcome.ok,
                    path: outcome.path.rawValue,
                    reason: outcome.reason,
                    appName: front?.name ?? "未知",
                    bundleId: front?.bundleId ?? "",
                    totalMs: total,
                    asrMs: asrMs,
                    injectMs: injectMs,
                    charCount: text.count
                )
                self.delegate?.relayServer(self, didDeliver: delivered)
                // The utterance is fully handled; drop any cancel marker.
                if utteranceId != 0 { client.consumeCancellation(utteranceId) }
            }
        }
    }

    private func handleCommand(_ frame: Frame, _ client: Client) {
        guard client.authed else { return }
        let payload = frame.payload
        guard payload.count >= 5 else { return }
        let subRaw = payload[payload.startIndex]
        let counter = UInt32(payload[payload.startIndex + 1])
            | (UInt32(payload[payload.startIndex + 2]) << 8)
            | (UInt32(payload[payload.startIndex + 3]) << 16)
            | (UInt32(payload[payload.startIndex + 4]) << 24)
        if counter <= client.lastCommandCounter {
            log.event("command_replay_rejected", ["sub": subRaw, "counter": counter])
            return
        }
        client.lastCommandCounter = counter
        guard let subtype = CommandSubtype(rawValue: subRaw) else {
            sendAck(client, sub: subRaw, counter: counter, result: CommandResult(ok: false, code: "unknown"))
            return
        }
        let argsData = payload.subdata(in: (payload.startIndex + 5)..<payload.endIndex)
        let args = (try? JSONMessage.decode(CommandArgs.self, from: argsData)) ?? CommandArgs()

        let result: CommandResult
        switch subtype {
        case .switchApp:
            guard let bundleId = args.bundleId, !bundleId.isEmpty else {
                result = CommandResult(ok: false, code: "missing_bundle")
                break
            }
            result = controller.switchApp(bundleId: bundleId)
            sendStateSoon(to: client, after: 0.15, probeFields: true)
        case .nextApp:
            result = controller.switchToAdjacentApp(backwards: false)
            sendStateSoon(to: client, probeFields: true)
        case .previousApp:
            result = controller.switchToAdjacentApp(backwards: true)
            sendStateSoon(to: client, probeFields: true)
        case .nextWindow:
            result = controller.switchToNextWindow()
            sendStateSoon(to: client, after: 0.15, probeFields: true)
        case .activateFocus:
            result = controller.activateInputCursor()
            sendStateSoon(to: client, after: 0.15, probeFields: true)
        case .focusNext:
            result = controller.focusNext(backwards: false)
            sendStateSoon(to: client, after: 0.15, probeFields: true)
        case .focusPrevious:
            result = controller.focusNext(backwards: true)
            sendStateSoon(to: client, after: 0.15, probeFields: true)
        case .returnKey:
            result = controller.pressReturn()
            if result.ok { sendStateSoon(to: client, after: 0.25) }
        case .shiftReturn:
            result = controller.shiftReturn()
            if result.ok { sendStateSoon(to: client, after: 0.25) }
        case .backspace:
            result = controller.backspace(count: args.count ?? 1)
        case .switchBackend:
            let requested = (args.backend ?? "A").uppercased()
            if requested != "A" && requested != "B" {
                result = CommandResult(ok: false, code: "bad_backend")
            } else if requested == "B" && VirtualMicSink.findPreferredDevice() == nil {
                result = CommandResult(ok: false, code: "backend_unavailable", detail: "未安装虚拟声卡")
            } else {
                releaseStream(of: client)
                activeBackend = requested
                snapshot.backend = requested
                publish()
                sendState(to: client)
                result = CommandResult(ok: true, code: "ok", detail: requested)
            }
        case .cancel:
            releaseStream(of: client)
            // Cancel the utterance even when the stream already stopped and
            // recognition is still running (v1.1).
            if let cancelled = client.cancelActiveUtterance() {
                // Tell the phone the recognition was dropped so it can leave
                // the waiting state immediately instead of timing out.
                sendResult(
                    client,
                    text: "",
                    ok: false,
                    reason: "cancelled",
                    totalMs: 0,
                    asrMs: 0,
                    injectMs: 0,
                    path: nil,
                    requestId: cancelled.requestId
                )
            }
            result = CommandResult(ok: true, code: "ok")
        case .copyLast:
            if lastText.isEmpty {
                result = CommandResult(ok: false, code: "no_text")
            } else {
                result = controller.copy(lastText)
            }
        case .injectText:
            let text = (args.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                result = CommandResult(ok: false, code: "empty_text")
                break
            }
            let outcome = injectQueue.sync { injector.inject(text) }
            if outcome.ok { lastText = text }
            result = CommandResult(
                ok: outcome.ok,
                code: outcome.ok ? outcome.path.rawValue : (outcome.reason ?? "inject_failed"),
                detail: outcome.ok ? "已输入到 Mac 当前光标" : nil
            )
            if outcome.ok {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let front = self.controller.frontApp()
                    self.delegate?.relayServer(self, didDeliver: DeliveredText(
                        text: text,
                        ok: true,
                        path: outcome.path.rawValue,
                        reason: nil,
                        appName: front?.name ?? "未知",
                        bundleId: front?.bundleId ?? "",
                        totalMs: 0,
                        asrMs: 0,
                        injectMs: 0,
                        charCount: text.count
                    ))
                }
            }
            log.event("inject_text", ["ok": outcome.ok, "path": outcome.path.rawValue, "len": text.count])
        case .clipboardSetText:
            let text = args.text ?? ""
            if text.isEmpty {
                result = CommandResult(ok: false, code: "empty_text")
            } else {
                result = controller.copy(text)
            }
        case .clipboardGetText:
            if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                result = CommandResult(ok: true, code: "ok", detail: String(text.prefix(4000)))
            } else {
                result = CommandResult(ok: false, code: "clipboard_empty")
            }
        case .selectAll:
            result = controller.selectAll()
        case .undo:
            result = controller.undo()
        }
        if result.ok && subtype.changesFocus {
            NotificationCenter.default.post(name: .voiceRelayFocusDidChange, object: nil)
        }
        if subtype.showsFeedback {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.relayServer(self, didControlFeedback: result)
            }
        }
        sendAck(client, sub: subRaw, counter: counter, result: result)
    }

    // MARK: - Sending

    private func send(_ frame: Frame, to client: Client) {
        client.connection.send(content: frame.encoded(), completion: .contentProcessed { _ in })
    }

    private func sendJSON<T: Encodable>(_ message: T, type: MessageType, to client: Client) {
        guard let data = try? JSONMessage.encode(message) else { return }
        let limit = type.isExtended ? Frame.maxPayload - 1 : Frame.maxPayload
        if data.count > limit {
            // Truncating JSON produces invalid JSON on the wire; drop the
            // message and report it instead so the phone shows a clear error.
            log.event("frame_payload_too_large", ["bytes": data.count, "type": String(describing: type)])
            if type != .error,
               let fallback = try? JSONMessage.encode(ErrorMessage(code: ErrorCode.messageTooLarge, message: "消息超过帧长度上限，已丢弃")),
               fallback.count <= Frame.maxPayload {
                send(Frame(type: .error, payload: fallback), to: client)
            }
            return
        }
        send(Frame(type: type, payload: data), to: client)
    }

    private func sendError(_ client: Client, code: Int, message: String) {
        sendJSON(ErrorMessage(code: code, message: message), type: .error, to: client)
        delegate?.relayServer(self, didFail: code, message: message)
    }

    private func sendLevel(_ level: Int, to client: Client) {
        sendJSON(LevelMessage(level: level), type: .level, to: client)
    }

    private func sendState(to client: Client, probeFields: Bool = false) {
        let target = controller.focusTarget(probeFields: probeFields)
        let state = StateMessage(
            app: target.appName,
            bundleId: target.bundleId,
            backend: snapshot.backend,
            model: asr.state == .ready ? "已加载" : "未加载",
            connected: client.authed,
            port: snapshotSettings().port,
            focus: target.detail,
            editable: target.editable,
            focusReason: target.reason,
            fieldCount: target.fieldCount,
            focusedIndex: target.focusedIndex
        )
        sendJSON(state, type: .state, to: client)
    }

    /// ⌘Tab activation completes asynchronously; read the front app once it settles.
    private func sendStateSoon(to client: Client, after delay: TimeInterval = 0.45, probeFields: Bool = false) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, client.authed else { return }
            self.sendState(to: client, probeFields: probeFields)
        }
    }

    private func sendAck(_ client: Client, sub: UInt8, counter: UInt32, result: CommandResult) {
        sendJSON(
            CommandAckMessage(sub: Int(sub), ok: result.ok, code: result.code, detail: result.detail, counter: Int(counter)),
            type: .commandAck,
            to: client
        )
    }

    private func sendResult(
        _ client: Client,
        text: String,
        ok: Bool,
        reason: String?,
        totalMs: Int,
        asrMs: Int,
        injectMs: Int,
        path: String?,
        raw: String? = nil,
        mode: String? = nil,
        requestId: Int?
    ) {
        let result = ResultMessage(
            ok: ok,
            text: text,
            ms: totalMs,
            len: text.count,
            reason: reason,
            path: path,
            asrMs: asrMs,
            injectMs: injectMs,
            raw: raw,
            mode: mode,
            requestId: requestId
        )
        sendJSON(result, type: .result, to: client)
    }

    private func publish() {
        let value = snapshot
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.relayServer(self, didChange: value)
        }
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }

    private var serviceName: String {
        let host = Host.current().localizedName ?? "Mac"
        return "VoiceRelay-\(host)"
    }

    private static func txtRecord(version: Int, mid: String, port: Int, name: String, fingerprint: String, legacyPort: Int) -> Data {
        let entries = ["v": "\(version)", "mid": mid, "port": "\(port)", "name": name, "fp": fingerprint, "lp": "\(legacyPort)"]
        var data = Data()
        for (key, value) in entries.sorted(by: { $0.key < $1.key }) {
            let string = "\(key)=\(value)"
            let bytes = Array(string.utf8.prefix(255))
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        return data
    }

    private static func localAddresses() -> [LocalAddress] {
        LocalAddressEnumerator.all()
    }

    private static func remoteHost(_ endpoint: NWEndpoint?) -> String? {
        guard let endpoint else { return nil }
        if case let .hostPort(host, _) = endpoint {
            switch host {
            case .ipv4(let value): return "\(value)"
            case .ipv6(let value): return "\(value)"
            case .name(let value, _): return value
            @unknown default: return nil
            }
        }
        return nil
    }
}

// MARK: - Per-client state

private final class Client {
    let id = UUID()
    let connection: NWConnection
    let source: String
    let isPrivate: Bool
    let secure: Bool
    var decoder = FrameDecoder()
    var hello: HelloMessage?
    var challenge = Data()
    var authed = false
    var sessionId = ""
    var lastCommandCounter: UInt32 = 0
    var authTimer: DispatchSourceTimer?

    /// The server queue owns connection setup, but ASR/inject callbacks (and the
    /// cancel command) read these fields from other queues. Guard them with one
    /// lock instead of relying on queue confinement.
    private let stateLock = NSLock()
    private var storedStream: StreamState?
    private var activeUtteranceId = 0
    private var nextUtteranceId = 0
    private var cancelledUtterances = Set<Int>()

    init(connection: NWConnection, source: String, isPrivate: Bool, secure: Bool) {
        self.connection = connection
        self.source = source
        self.isPrivate = isPrivate
        self.secure = secure
    }

    var stream: StreamState? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return storedStream
        }
        set {
            stateLock.lock()
            storedStream = newValue
            stateLock.unlock()
        }
    }

    func takeStream() -> StreamState? {
        stateLock.lock()
        defer { stateLock.unlock() }
        let value = storedStream
        storedStream = nil
        return value
    }

    private var activeRequestId: Int?

    func beginUtterance(requestId: Int?) -> Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        nextUtteranceId += 1
        activeUtteranceId = nextUtteranceId
        activeRequestId = requestId
        return activeUtteranceId
    }

    func finishUtterance(_ id: Int) {
        stateLock.lock()
        if activeUtteranceId == id {
            activeUtteranceId = 0
            activeRequestId = nil
        }
        stateLock.unlock()
    }

    /// Marks the running utterance as cancelled and returns its id, or nil when
    /// nothing is running.
    func cancelActiveUtterance() -> (id: Int, requestId: Int?)? {
        stateLock.lock()
        defer { stateLock.unlock() }
        let id = activeUtteranceId
        guard id != 0 else { return nil }
        cancelledUtterances.insert(id)
        activeUtteranceId = 0
        let requestId = activeRequestId
        activeRequestId = nil
        return (id, requestId)
    }

    func isCancelled(_ id: Int) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cancelledUtterances.contains(id)
    }

    func consumeCancellation(_ id: Int) {
        stateLock.lock()
        cancelledUtterances.remove(id)
        stateLock.unlock()
    }
}

private final class StreamState {
    let codec: String
    let backend: String
    var samples: [Float] = []
    var totalSamples = 0
    var packetCount = 0
    var lastTimestamp: UInt32?
    var replayDrops = 0
    var decodeErrors = 0
    var opusDecoder: OpusStreamDecoder?
    var lastLevelSent = Date.distantPast
    var overflowNotified = false
    var levelTimer: DispatchSourceTimer?
    var receivedAudio = false
    var partialEnabled = false
    private let partialLock = NSLock()
    private var partialInFlight = false
    var lastPartialAt = Date.distantPast
    var partialCoveredSamples = 0
    var lastPartial = ""

    init(codec: String, backend: String = "A") {
        self.codec = codec
        self.backend = backend
    }

    /// Atomic check-and-set: the server queue starts previews while the ASR
    /// queue clears the flag, so a plain Bool would race.
    func beginPartial() -> Bool {
        partialLock.lock()
        defer { partialLock.unlock() }
        if partialInFlight { return false }
        partialInFlight = true
        return true
    }

    func endPartial() {
        partialLock.lock()
        partialInFlight = false
        partialLock.unlock()
    }
}

public struct CommandArgs: Codable {
    public var bundleId: String?
    public var count: Int?
    public var backend: String?
    public var text: String?

    public init(bundleId: String? = nil, count: Int? = nil, backend: String? = nil, text: String? = nil) {
        self.bundleId = bundleId
        self.count = count
        self.backend = backend
        self.text = text
    }
}

public struct TextProcessingConfig: Equatable {
    public var baseURL: String
    public var model: String
    public var apiKey: String
    public var targetLanguage: String
    public var sceneOverrides: [String: String]

    public init(
        baseURL: String = "",
        model: String = "gpt-4o-mini",
        apiKey: String = "",
        targetLanguage: String = "English",
        sceneOverrides: [String: String] = [:]
    ) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.targetLanguage = targetLanguage
        self.sceneOverrides = sceneOverrides
    }

    public var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty && !apiKey.isEmpty
    }
}
