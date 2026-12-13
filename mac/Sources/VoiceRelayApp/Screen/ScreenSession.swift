import AppKit
import Carbon
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
#if canImport(WebRTC)
import WebRTC
#elseif canImport(LiveKitWebRTC)
import LiveKitWebRTC
#endif
import VoiceRelayCore

struct ScreenSharePreferences {
    var autoStopSeconds: Int = 600
    var blacklist: [String] = []
    var pauseOnSecureInput: Bool = true
    var controlEnabled: Bool = false
}

/// Per-phone screen sharing session: one WebRTC video track + one SCStream.
/// All control methods are expected to be called on the main thread; the
/// ScreenCaptureKit output callback runs on `sampleQueue`.
final class ScreenSession: NSObject, RTCPeerConnectionDelegate, SCStreamDelegate {
    private let factory: RTCPeerConnectionFactory
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private let track: RTCVideoTrack
    private let catalog = WindowCatalog()
    private let focusTracker = FocusTracker()
    private let sampleQueue = DispatchQueue(label: "com.voicerelay.screen.samples", qos: .userInitiated)

    private var peer: RTCPeerConnection?
    private var stream: SCStream?
    private var output: ScreenCaptureOutput?
    private var currentWindow: SCWindow?
    /// Captured content size in points, used to map a tap on the phone back to
    /// a screen position.
    private var captureContentSize: CGSize?
    private var follow = true
    private var width = 1600
    private var height = 1000
    private var fps = 30
    private var pollTimer: Timer?
    private var closed = false
    private var userPaused = false
    private var privacyPaused = false
    private var liveSince: Date?
    private var controlBudget = ControlEventBudget()

    var preferences: () -> ScreenSharePreferences = { ScreenSharePreferences() }

    /// Diagnostic events (capture geometry, failures). Wired by the server so
    /// the session does not have to know about the logging implementation.
    var log: ((String, [String: Any]) -> Void)?

    var send: (([String: Any]) -> Void)?
    var onActiveChange: ((Bool) -> Void)?

    override init() {
        // This prebuilt WebRTC.framework crashes inside VideoToolbox's H.264
        // encoder pool on the 2014 Intel GPU. Prefer VP8 (software) for the
        // screen track; the phone side supports VP8 decode.
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        encoderFactory.preferredCodec = RTCVideoCodecInfo(name: "VP8")
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        let factory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        self.factory = factory
        self.source = factory.videoSource()
        self.capturer = RTCVideoCapturer(delegate: source)
        self.track = factory.videoTrack(with: source, trackId: "screen-video")
        super.init()
    }

    var currentWindowID: CGWindowID? { currentWindow?.windowID }
    var isSharing: Bool { stream != nil }

    // MARK: - WebRTC setup

    func prepare(width: Int, height: Int, fps: Int, follow: Bool) {
        self.width = max(320, min(width, 1920))
        self.height = max(200, min(height, 1200))
        self.fps = max(5, min(fps, 30))
        self.follow = follow
        closed = false

        if peer != nil {
            sendState("connecting")
            return
        }

        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = []
        config.bundlePolicy = .maxBundle

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                // Same strings as kRTCMediaConstraintsOfferToReceiveAudio /
                // kRTCMediaConstraintsValueFalse in the WebRTC headers.
                "OfferToReceiveAudio": "false",
                "OfferToReceiveVideo": "false",
            ],
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )

        guard let peer = factory.makePeerConnection(with: config, constraints: constraints, delegate: self) else {
            sendError("offer_failed", "创建 PeerConnection 失败")
            return
        }
        self.peer = peer
        _ = peer.setBweMinBitrateBps(NSNumber(value: 2_000_000), currentBitrateBps: NSNumber(value: 4_000_000), maxBitrateBps: NSNumber(value: 6_000_000))
        peer.add(track, streamIds: ["screen"])
        source.adaptOutputFormat(toWidth: Int32(width), height: Int32(height), fps: Int32(fps))

        peer.offer(for: constraints) { [weak self] sdp, error in
            guard let self else { return }
            if let error {
                self.sendError("offer_failed", "生成 SDP 失败：\(error.localizedDescription)")
                return
            }
            guard let sdp else {
                self.sendError("offer_failed", "SDP 为空")
                return
            }
            peer.setLocalDescription(sdp) { [weak self] error in
                guard let self else { return }
                if let error {
                    self.sendError("offer_failed", "设置本地 SDP 失败：\(error.localizedDescription)")
                    return
                }
                self.send?(["op": "offer", "sdp": sdp.sdp])
                self.sendState("connecting")
                self.startFocusPolling()
                Task { await self.selectDefaultIfNeeded() }
            }
        }
    }

    func handleAnswer(_ sdp: String) {
        guard let peer else { return }
        let description = RTCSessionDescription(type: .answer, sdp: sdp)
        peer.setRemoteDescription(description) { [weak self] error in
            if let error {
                self?.sendError("answer_failed", "设置远端 SDP 失败：\(error.localizedDescription)")
            }
        }
    }

    func handleICE(candidate: String, sdpMid: String?, sdpMLineIndex: Int32?) {
        guard let peer else { return }
        let ice = RTCIceCandidate(sdp: candidate, sdpMLineIndex: sdpMLineIndex ?? 0, sdpMid: sdpMid)
        peer.add(ice)
    }

    // MARK: - Window selection / capture

    func listWindows() async -> [CatalogWindow] {
        (try? await catalog.list(focusedWindowID: (await focusTracker.focusedWindow(catalog: catalog))?.windowID)) ?? []
    }

    func selectWindow(id: CGWindowID, follow: Bool?) async {
        if let follow { self.follow = follow }
        guard let window = await catalog.window(id: id) else {
            sendError("window_missing", "窗口已关闭或不可共享")
            return
        }
        if ScreenSharePolicy.isBlacklisted(
            bundleId: window.owningApplication?.bundleIdentifier,
            blacklist: preferences().blacklist
        ) {
            sendError("blacklisted", "该应用在屏幕共享屏蔽列表中")
            sendState(currentWindow == nil ? "idle" : "blocked_blacklist")
            return
        }
        do {
            try await startCapture(window: window)
        } catch {
            sendError("capture_failed", "屏幕捕获失败：\(error.localizedDescription)")
        }
    }

    func setFollow(_ enabled: Bool) {
        follow = enabled
        sendState(stream == nil ? "idle" : "live")
        if enabled {
            Task { await selectDefaultIfNeeded(force: false) }
        }
    }

    /// One-click pause from the phone: keeps the capture alive, mutes the track
/// so the phone keeps the last frame.
    func setPaused(_ paused: Bool) {
        userPaused = paused
        applyPauseState()
    }

    private func applyPauseState() {
        let mute = ScreenSharePolicy.shouldMute(userPaused: userPaused, privacyPaused: privacyPaused)
        track.isEnabled = !mute
        guard stream != nil else { return }
        if mute {
            sendState(userPaused ? "paused" : "paused_secure")
        } else {
            sendState("live")
        }
    }

    func stop(reason: String? = nil) {
        closed = true
        pollTimer?.invalidate()
        pollTimer = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        stream = nil
        output = nil
        currentWindow = nil
        captureContentSize = nil
        liveSince = nil
        userPaused = false
        privacyPaused = false
        track.isEnabled = true
        peer?.close()
        peer = nil
        onActiveChange?(false)
        sendState("stopped", reason: reason)
    }

    /// Called after a phone control command switches app/window/focus.
    /// Deliberately forces a re-resolve even when the user had manually locked
    /// a window, so the preview always reflects the control result.
    func syncToFocus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.closed else { return }
            Task { await self.selectDefaultIfNeeded(force: true) }
        }
    }

    func selectDefaultIfNeeded(force: Bool = false) async {
        guard !closed else { return }
        if !force, currentWindow != nil { return }
        let focused = await focusTracker.focusedWindow(catalog: catalog)
        let window: SCWindow?
        if let focused {
            if ScreenSharePolicy.isBlacklisted(
                bundleId: focused.owningApplication?.bundleIdentifier,
                blacklist: preferences().blacklist
            ) {
                // Keep the last allowed frame instead of sharing a blocked app.
                sendState("blocked_blacklist")
                return
            }
            window = focused
        } else {
            window = await catalog.frontmost(focusedWindowID: nil)
        }
        guard let window else {
            sendState("no_window")
            return
        }
        if window.windowID == currentWindow?.windowID { return }
        await selectWindow(id: window.windowID, follow: nil)
    }

    private func startCapture(window: SCWindow) async throws {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        output = nil

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        // WebRTC's H.264 encoder expects a bi-planar YUV pixel buffer. Feeding
        // BGRA made VideoToolbox's encoder pool creation crash inside
        // CVPixelBufferPoolGetPixelBufferAttributes on this Intel Mac.
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        config.showsCursor = true
        config.capturesAudio = false
        config.queueDepth = 3
        config.scalesToFit = true

        let output = ScreenCaptureOutput(source: source, capturer: capturer)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()

        self.output = output
        self.stream = stream
        self.currentWindow = window
        let contentSize = Self.capturedContentSize(of: filter, window: window)
        self.captureContentSize = contentSize
        log?("screen_capture_started", [
            "window": Int(window.windowID),
            "content_size": "\(Int(contentSize.width))x\(Int(contentSize.height))",
            "window_frame": NSStringFromRect(window.frame),
            "image_size": "\(width)x\(height)",
        ])
        liveSince = Date()
        onActiveChange?(true)
        applyPauseState()
        sendWindowState()
    }

    private func startFocusPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, !self.closed else { return }
            let prefs = self.preferences()
            if prefs.pauseOnSecureInput {
                let secure = IsSecureEventInputEnabled()
                if secure != self.privacyPaused {
                    self.privacyPaused = secure
                    self.applyPauseState()
                }
            }
            if let liveSince = self.liveSince,
               ScreenSharePolicy.shouldAutoStop(
                   liveSeconds: Date().timeIntervalSince(liveSince),
                   limitSeconds: prefs.autoStopSeconds
               ) {
                self.stop(reason: "timeout")
                return
            }
            guard self.follow, self.currentWindow != nil else { return }
            Task { [weak self] in
                guard let self else { return }
                guard let window = await self.focusTracker.focusedWindow(catalog: self.catalog),
                      window.windowID != self.currentWindow?.windowID else { return }
                await self.selectWindow(id: window.windowID, follow: nil)
            }
        }
    }

    // MARK: - Touchpad (innovation #5)

    /// Only accepted when the Mac setting is on and a live screen session exists.
    func handleControl(_ object: [String: Any]) {
        guard ScreenSharePolicy.isControlAllowed(
            controlEnabled: preferences().controlEnabled,
            sessionLive: stream != nil,
            authed: true
        ) else {
            sendError("control_disabled", "Mac 未开启手机鼠标控制")
            return
        }
        let type = object["type"] as? String ?? ""
        guard ScreenSharePolicy.validControlType(type) else {
            sendError("bad_control", "未知鼠标事件")
            return
        }
        guard controlBudget.allow(at: Date()) else {
            sendError("control_rate_limited", "鼠标事件过快，已忽略")
            return
        }
        let dx = ScreenSharePolicy.clampPointerDelta((object["dx"] as? NSNumber)?.doubleValue ?? 0)
        let dy = ScreenSharePolicy.clampPointerDelta((object["dy"] as? NSNumber)?.doubleValue ?? 0)
        switch type {
        case "move": moveMouse(dx: dx, dy: dy)
        case "click": clickMouse(
            normalizedX: (object["x"] as? NSNumber)?.doubleValue,
            normalizedY: (object["y"] as? NSNumber)?.doubleValue
        )
        case "down": mouseButton(down: true)
        case "up": mouseButton(down: false)
        case "scroll": scrollMouse(dx: dx, dy: dy)
        case "point":
            let x = (object["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (object["y"] as? NSNumber)?.doubleValue ?? 0
            moveMouseTo(normalizedX: x, normalizedY: y)
        default: break
        }
    }

    /// Captured content size in points.
    ///
    /// `SCContentFilter.contentRect` carries no availability annotation in the
    /// SDK, but macOS 13.x does not implement the selector at all — calling it
    /// throws `doesNotRecognizeSelector` and aborts the app the moment the
    /// screen session starts capturing. Ask the runtime instead, and fall back
    /// to the window's own frame when the capability is missing.
    private static func capturedContentSize(of filter: SCContentFilter, window: SCWindow) -> CGSize {
        if filter.responds(to: NSSelectorFromString("contentRect")),
           let value = filter.value(forKey: "contentRect") as? NSValue {
            let size = value.rectValue.size
            if size.width > 0, size.height > 0 { return size }
        }
        return window.frame.size
    }

    /// Absolute pointing: a tap on the mirrored window aims the Mac cursor at
    /// that spot instead of nudging it by a delta.
    ///
    /// The phone sends a position normalized to the video; the captured content
    /// size tells us how the content sits inside that frame, so the point is
    /// resolved against the shared window's own frame.
    private func moveMouseTo(normalizedX: Double, normalizedY: Double) {
        guard let contentSize = captureContentSize, let window = currentWindow else { return }
        let local = ScreenSharePolicy.contentPoint(
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            contentWidth: Double(contentSize.width),
            contentHeight: Double(contentSize.height),
            imageWidth: Double(width),
            imageHeight: Double(height)
        )
        // The window filter captures desktop-independently, so the content
        // coordinates are relative to the window; the window frame origin is
        // therefore the anchor.
        let anchor = window.frame.origin
        var point = CGPoint(x: anchor.x + CGFloat(local.x), y: anchor.y + CGFloat(local.y))
        let bounds = displayUnion()
        point.x = min(max(point.x, bounds.minX), bounds.maxX - 1)
        point.y = min(max(point.y, bounds.minY), bounds.maxY - 1)
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(
                mouseEventSource: source,
                mouseType: .mouseMoved,
                mouseCursorPosition: point,
                mouseButton: .left
              ) else { return }
        event.post(tap: .cghidEventTap)
    }

    private func pointerLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? CGPoint(x: 0, y: 0)
    }

    private func displayUnion() -> CGRect {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(max(count, 1)))
        CGGetActiveDisplayList(count, &ids, &count)
        var union = CGRect.null
        for id in ids.prefix(Int(count)) {
            union = union.union(CGDisplayBounds(id))
        }
        return union.isNull ? CGDisplayBounds(CGMainDisplayID()) : union
    }

    private func moveMouse(dx: Double, dy: Double) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        var point = pointerLocation()
        point.x += CGFloat(dx)
        point.y += CGFloat(dy)
        let bounds = displayUnion()
        point.x = min(max(point.x, bounds.minX), bounds.maxX - 1)
        point.y = min(max(point.y, bounds.minY), bounds.maxY - 1)
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    private func mouseButton(down: Bool) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let type: CGEventType = down ? .leftMouseDown : .leftMouseUp
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: pointerLocation(),
            mouseButton: .left
        ) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
    }

    private func clickMouse(normalizedX: Double? = nil, normalizedY: Double? = nil) {
        // 带坐标时先落到目标位置再点：挪和点合成一个事件，
        // 免得光标位置还没更新就把点击发到旧位置。
        if let normalizedX, let normalizedY {
            moveMouseTo(normalizedX: normalizedX, normalizedY: normalizedY)
        }
        mouseButton(down: true)
        mouseButton(down: false)
    }

    private func scrollMouse(dx: Double, dy: Double) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let vertical = Int32((-dy).rounded())
        let horizontal = Int32(dx.rounded())
        guard vertical != 0 || horizontal != 0 else { return }
        CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: vertical,
            wheel2: horizontal,
            wheel3: 0
        )?.post(tap: .cghidEventTap)
    }

    // MARK: - State

    private func sendState(_ state: String, reason: String? = nil) {
        var payload: [String: Any] = [
            "op": "state",
            "state": state,
            "follow": follow,
            "fps": fps,
            "width": width,
            "height": height,
            "control": preferences().controlEnabled,
        ]
        if let reason { payload["reason"] = reason }
        if let window = currentWindow {
            payload["windowId"] = Int(window.windowID)
            payload["title"] = window.title ?? ""
            payload["app"] = window.owningApplication?.applicationName ?? ""
        }
        send?(payload)
    }

    private func sendWindowState() {
        guard let window = currentWindow else { return }
        send?([
            "op": "window",
            "windowId": Int(window.windowID),
            "title": window.title ?? "",
            "app": window.owningApplication?.applicationName ?? "",
            "follow": follow,
        ])
    }

    private func sendError(_ code: String, _ message: String) {
        send?(["op": "error", "code": code, "message": message])
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stream = nil
            self.output = nil
            self.liveSince = nil
            self.onActiveChange?(false)
            self.sendError("stream_stopped", error.localizedDescription)
            self.sendState("stopped", reason: "error")
        }
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async { [weak self] in
            self?.send?([
                "op": "ice",
                "candidate": candidate.sdp,
                "sdpMid": candidate.sdpMid ?? "",
                "sdpMLineIndex": candidate.sdpMLineIndex,
            ])
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch newState {
            case .connected:
                self.sendState(self.stream == nil ? "connected" : "live")
                Task { await self.selectDefaultIfNeeded() }
            case .failed, .closed:
                self.sendState("disconnected")
            default:
                break
            }
        }
    }
}

/// SCStreamOutput is called on a private queue; only touch the WebRTC source here.
private final class ScreenCaptureOutput: NSObject, SCStreamOutput {
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer

    init(source: RTCVideoSource, capturer: RTCVideoCapturer) {
        self.source = source
        self.capturer = capturer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timeStampNs = Int64(CMTimeGetSeconds(timestamp) * 1_000_000_000)
        let buffer = RTCCVPixelBuffer(pixelBuffer: pixelBuffer)
        let frame = RTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: timeStampNs)
        source.capturer(capturer, didCapture: frame)
    }
}
