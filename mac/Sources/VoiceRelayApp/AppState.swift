import Foundation
import AppKit
import Combine
import CoreImage
import SwiftUI
import UserNotifications
import VoiceRelayCore

/// Thread-safe holder so the model can load after the menu bar appears.
final class ModelHolder: ASREngine {
    private let lock = NSLock()
    private var engine: ASREngine?
    private var currentState: ASRState = .loading
    private var label = "未加载"
    private var failure: String?

    var state: ASRState {
        lock.lock(); defer { lock.unlock() }
        return currentState
    }

    var modelLabel: String {
        lock.lock(); defer { lock.unlock() }
        return label
    }

    func install(_ engine: ASREngine) {
        lock.lock()
        self.engine = engine
        self.currentState = engine.state
        self.label = engine.modelLabel
        self.failure = nil
        lock.unlock()
    }

    func fail(_ reason: String) {
        lock.lock()
        self.engine = nil
        self.currentState = .unavailable(reason)
        self.failure = reason
        lock.unlock()
    }

    func transcribe(_ samples: [Float], sampleRate: Int) throws -> ASRResult {
        lock.lock()
        let engine = self.engine
        lock.unlock()
        guard let engine else { throw ASRError.modelMissing(failure ?? "模型未加载") }
        return try engine.transcribe(samples, sampleRate: sampleRate)
    }
}

final class ScreenPreferencesBox {
    var value = ScreenSharePreferences()
}

final class AppState: ObservableObject, RelayServerDelegate {
    static let shared = AppState()

    @Published var snapshot = RelaySnapshot()
    @Published var recent: [DeliveredText] = []
    @Published var settings: AppSettings
    @Published var permissions: [String: Permissions.Status] = [:]
    @Published var pairingCode: String = "------"
    @Published var pairedDevices: [PairedDevice] = []
    @Published var lastError: String?
    @Published var showOnboardingOnLaunch = false
    @Published var modelLoading = true
    @Published var modelInstalling = false
    @Published var modelInstallProgress: Double?
    @Published var modelInstallMessage: String?
    @Published var modelCheckMessage: String?
    @Published var bleStatus = "未开启"
    @Published var hasReceivedAudio = false
    @Published var onboardingDeliveryOK = false
    @Published var launchAtLogin = false
    @Published var pairingRevision = 0
    @Published var screenSharing = false
    @Published var screenWindowTitle = ""
    @Published var aiKeyPresent = false
    @Published var updateAvailable: String?
    @Published var todayDeliveries = 0
    /// Cross-window navigation intent: settings window jumps to this section id.
    @Published var requestedSettingsSection: String?

    private(set) var server: RelayServer!
    private(set) var screenServer: ScreenShareServer?
    private let holder = ModelHolder()
    private let pairing: PairingStore
    private let devices = PairedDeviceStore()
    private let tlsIdentity: TLSIdentity?
    private let ble: BLEBridge
    private let screenPrefsBox: ScreenPreferencesBox
    private let overlay = LevelOverlayController()
    private let switchHUD = SwitchHudController()
    var onboardingWindow: OnboardingWindowController?
    private var permissionTimer: Timer?
    private var lastPermissionSnapshot: [String: String] = [:]
    private var started = false
    private var installer: ModelInstaller?
    private var terminateObserver: NSObjectProtocol?

    var pairingHost: String { server.localIPv4Address ?? "127.0.0.1" }
    var pairingHosts: [String] {
        server.localAddressList.map { $0.display(port: server.port) }
    }
    var legacyPairingAddress: String { "\(pairingHost):\(server.legacyPort)" }
    var tlsFingerprintDisplay: String { tlsIdentity?.displayFingerprint ?? "TLS 身份不可用" }
    var publicIPv6Address: String? { server.publicIPv6Addresses.first?.ip }
    var runningFromBuildDirectory: Bool { Bundle.main.bundlePath.contains("/build/") }

    func beginPairing() {
        server.beginPairingSession()
        pairingRevision += 1
    }

    func setRemoteAccess(_ enabled: Bool) {
        settings.remoteAccessEnabled = enabled
        saveSettings()
    }

    func refreshPairedDevices() {
        pairedDevices = devices.all
    }

    func revokePairedDevice(_ deviceID: String) {
        devices.revoke(deviceID)
        refreshPairedDevices()
    }

    var aiStatusLabel: String {
        guard aiKeyPresent, !settings.aiBaseURL.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "未配置 · 原文输入"
        }
        let mode = TextMode(rawValue: settings.textMode) ?? .raw
        return mode == .raw ? "已配置 · 默认原文" : "已配置 · \(mode.displayName)"
    }

    private init() {
        var loaded = AppSettings.load()
        if let port = UserDefaults.standard.object(forKey: "VoiceRelayPort") as? Int { loaded.port = port }
        self.settings = loaded
        self.pairing = PairingStore()
        self.tlsIdentity = try? TLSIdentity.loadOrCreate()
        self.ble = BLEBridge(port: loaded.port)
        self.launchAtLogin = LaunchAtLogin.isEnabled
        let prefsBox = ScreenPreferencesBox()
        prefsBox.value = Self.screenPreferences(from: loaded)
        self.screenPrefsBox = prefsBox
        let log = RelayLog.shared
        self.server = RelayServer(
            settings: loaded,
            asr: holder,
            pairing: pairing,
            log: log,
            devices: devices,
            tlsIdentity: tlsIdentity
        )
        server.delegate = self
        if tlsIdentity == nil {
            log.event("tls_identity_failed", [:])
        }
        pairedDevices = devices.all
        let screenPort = UInt16(min(65535, max(1024, loaded.port + RelayProtocol.screenPortOffset)))
        self.screenServer = ScreenShareServer(port: screenPort, pairing: pairing, devices: devices, log: log, preferences: { prefsBox.value })
        screenServer?.onActiveChange = { [weak self] active in
            DispatchQueue.main.async {
                self?.screenSharing = active
            }
        }
        pairingCode = pairing.code
        aiKeyPresent = Keychain.load(account: Keychain.aiProviderAccount) != nil
        loadDeliveriesCounter()
        installCrashLogging()
        pairing.onCodeRotated = { [weak self] newCode in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pairingCode = newCode
                self.pairingRevision += 1
                RelayLog.shared.event("pairing_code_rotated", [:])
            }
        }
        ble.onStatus = { [weak self] status in
            DispatchQueue.main.async { self?.bleStatus = status.label }
        }
        ble.onLog = { message in
            RelayLog.shared.event("ble", ["message": message])
        }
        refreshPermissions()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshPermissionState()
        }
        requestNotificationPermission()
        start()
        loadModel()
        if !UserDefaults.standard.bool(forKey: "VoiceRelayOnboarded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showOnboarding()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPermissions()
        }
    }

    func start() {
        guard !started else { return }
        do {
            try server.start()
            try screenServer?.start()
            started = true
            if settings.bleEnabled { ble.start() }
        } catch {
            lastError = "启动失败：\(error)"
        }
        if Permissions.accessibility != .granted,
           !UserDefaults.standard.bool(forKey: "VoiceRelayAXPrompted") {
            UserDefaults.standard.set(true, forKey: "VoiceRelayAXPrompted")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                Permissions.requestAccessibilityPrompt()
            }
        }
    }

    func requestAccessibility() {
        Permissions.requestAccessibilityPrompt()
    }

    /// Open the settings window focused on the permissions page (v1.1 P0).
    func openPermissions() {
        requestedSettingsSection = "permissions"
        NSApp.activate(ignoringOtherApps: true)
    }

    func setBLE(_ enabled: Bool) {
        settings.bleEnabled = enabled
        saveSettings()
        if enabled {
            ble.start()
        } else {
            ble.stop()
            bleStatus = "未开启"
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if let error = LaunchAtLogin.set(enabled) {
            lastError = "开机自启设置失败：\(error)"
            return
        }
        launchAtLogin = enabled
        settings.launchAtLogin = enabled
        saveSettings()
    }

    func setBackend(_ value: String) {
        guard server.selectBackend(value) else {
            lastError = "未安装虚拟声卡，后端 B 不可用"
            return
        }
        settings.backend = value
        saveSettings()
    }

    func revokeDevice(_ mid: String) {
        server.pairing.revoke(deviceMid: mid)
        pairingRevision += 1
    }

    func showOnboarding() {
        hasReceivedAudio = false
        onboardingDeliveryOK = false
        if onboardingWindow == nil {
            onboardingWindow = OnboardingWindowController(state: self)
        }
        onboardingWindow?.showWindow(nil)
        onboardingWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func installModel() {
        guard !modelInstalling else { return }
        let installer = ModelInstaller()
        self.installer = installer
        modelInstalling = true
        modelInstallProgress = 0
        modelInstallMessage = "准备下载…"
        Task {
            do {
                _ = try await installer.install { fraction, message in
                    DispatchQueue.main.async {
                        self.modelInstallProgress = fraction
                        self.modelInstallMessage = message
                    }
                }
                await MainActor.run {
                    self.modelInstalling = false
                    self.modelInstallProgress = nil
                    self.modelInstallMessage = "模型已安装"
                    self.installer = nil
                    self.loadModel()
                }
            } catch {
                await MainActor.run {
                    self.modelInstalling = false
                    self.modelInstallProgress = nil
                    self.modelInstallMessage = nil
                    self.installer = nil
                    self.lastError = "模型下载失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func verifyModel() {
        guard let directory = ASRModelLocator.senseVoiceDirectory() else {
            modelCheckMessage = "未找到已安装的模型"
            return
        }
        if ModelIntegrity.validate(directory: directory) {
            modelCheckMessage = "校验通过 · \(directory.lastPathComponent)"
        } else {
            modelCheckMessage = "校验失败：model.int8.onnx 过大或 tokens.txt 缺失"
        }
    }

    func loadModel() {
        modelLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let engine = try SherpaSenseVoiceEngine(language: self.settings.asrLanguage, useITN: self.settings.useITN)
                self.holder.install(engine)
                DispatchQueue.main.async {
                    self.modelLoading = false
                    self.snapshot.model = engine.modelLabel
                    self.server.refreshASRState()
                }
            } catch {
                self.holder.fail(String(describing: error))
                DispatchQueue.main.async {
                    self.modelLoading = false
                    self.snapshot.model = "未加载"
                    self.lastError = "模型加载失败：\(error)"
                }
            }
        }
    }

    func refreshPermissions() {
        refreshPermissionState()
        if settings.bleEnabled { server.refreshDevices() }
    }

    private func refreshPermissionState() {
        permissions = [
            "accessibility": Permissions.accessibility,
            "input_monitoring": Permissions.inputMonitoring,
            "bluetooth": Permissions.bluetooth,
            "screen_recording": Permissions.screenRecording,
        ]
        let snapshot = permissions.mapValues(\.rawValue)
        if snapshot != lastPermissionSnapshot {
            lastPermissionSnapshot = snapshot
            RelayLog.shared.event("permissions", snapshot)
        }
    }

    func rotatePairingCode() {
        pairing.rotateCode()
        pairingCode = pairing.code
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func saveSettings() {
        settings.save()
        UserDefaults.standard.set(settings.port, forKey: "VoiceRelayPort")
        server.apply(settings)
        if !settings.showOverlay { overlay.update(level: 0, visible: false) }
        screenPrefsBox.value = Self.screenPreferences(from: settings)
        server.configureTextProcessing(TextProcessingConfig(
            baseURL: settings.aiBaseURL,
            model: settings.aiModel,
            apiKey: Keychain.load(account: Keychain.aiProviderAccount).flatMap { String(data: $0, encoding: .utf8) } ?? "",
            targetLanguage: settings.aiTargetLanguage,
            sceneOverrides: settings.sceneOverrides
        ))
    }

    func setAIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(account: Keychain.aiProviderAccount)
        } else {
            Keychain.save(Data(trimmed.utf8), account: Keychain.aiProviderAccount)
        }
        aiKeyPresent = !trimmed.isEmpty
        saveSettings()
    }

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "VoiceRelay 设置" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    func quit() {
        ble.stop()
        overlay.close()
        switchHUD.close()
        screenServer?.stop()
        server.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
    }

    func qrImage(scale: CGFloat = 7) -> NSImage? {
        let payload = server.pairingJSON()
        guard let data = payload.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: transformed)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyFailure(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "VoiceRelay"
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - RelayServerDelegate

    func relayServer(_ server: RelayServer, didChange snapshot: RelaySnapshot) {
        DispatchQueue.main.async {
            self.snapshot = snapshot
            self.modelLoading = snapshot.model == "未加载" && self.lastError == nil
            self.overlay.update(
                level: snapshot.level,
                visible: self.settings.showOverlay && snapshot.connected && snapshot.level > 0
            )
        }
    }

    func relayServer(_ server: RelayServer, didReceiveAudio level: Int) {
        DispatchQueue.main.async {
            self.hasReceivedAudio = true
            self.overlay.update(level: level, visible: self.settings.showOverlay)
        }
    }

    func relayServer(_ server: RelayServer, didDeliver result: DeliveredText) {
        DispatchQueue.main.async {
            self.recent.insert(result, at: 0)
            if self.recent.count > max(1, self.settings.recentTextLimit) { self.recent.removeLast() }
            if result.isConfirmedDelivery {
                self.lastError = nil
                self.onboardingDeliveryOK = true
                self.bumpDeliveriesCounter()
            }
            self.hasReceivedAudio = true
            self.overlay.update(level: 0, visible: false)
            if !result.ok && result.path != "ime", let reason = result.reason {
                self.notifyFailure(Self.humanReason(reason))
            }
        }
    }

    func relayServer(_ server: RelayServer, didFail code: Int, message: String) {
        DispatchQueue.main.async {
            self.lastError = message
            if code == ErrorCode.noFocus || code == ErrorCode.secureInput || code == ErrorCode.unsupportedTarget {
                self.notifyFailure(Self.humanReason(message))
            }
        }
    }

    func relayServer(_ server: RelayServer, didControlFeedback result: CommandResult) {
        let message = result.ok ? (result.detail ?? "操作完成") : "操作失败：\(result.detail ?? result.code)"
        DispatchQueue.main.async {
            self.switchHUD.show(message)
        }
    }

    func exportDiagnostics() {
        let directory = RelayLog.shared.directoryURL
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
              !files.isEmpty else {
            lastError = "还没有日志可以导出"
            return
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let zip = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop")
            .appendingPathComponent("VoiceRelay-Diagnostics-\(stamp).zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", directory.path, zip.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            lastError = "导出失败：\(error)"
            return
        }
        guard process.terminationStatus == 0 else {
            lastError = "导出失败（ditto \(process.terminationStatus)）"
            return
        }
        RelayLog.shared.event("diagnostics_exported", ["files": files.count])
        NSWorkspace.shared.activateFileViewerSelecting([zip])
    }

    /// Asks GitHub for the latest release. Downloads are manual and signed by the
/// maintainer; the app never self-replaces binaries.
    func checkForUpdates() {
        guard let url = URL(string: "https://api.github.com/repos/KevinSnoopy/voice-relay/releases/latest") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    self.lastError = "检查更新失败：\(error?.localizedDescription ?? "网络不可用")"
                    return
                }
                let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                if VersionCheck.isNewer(latest, than: current) {
                    self.updateAvailable = latest
                    self.switchHUD.show("发现新版本 \(latest)")
                    if let html = json["html_url"] as? String, let releaseURL = URL(string: html) {
                        NSWorkspace.shared.open(releaseURL)
                    }
                } else {
                    self.updateAvailable = nil
                    self.switchHUD.show("已是最新版本（\(current)）")
                }
            }
        }.resume()
    }

    private static let deliveriesDayKey = "VoiceRelayDeliveriesDay"
    private static let deliveriesCountKey = "VoiceRelayDeliveriesCount"

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func loadDeliveriesCounter() {
        let today = Self.dayString(Date())
        if UserDefaults.standard.string(forKey: Self.deliveriesDayKey) == today {
            todayDeliveries = UserDefaults.standard.integer(forKey: Self.deliveriesCountKey)
        } else {
            UserDefaults.standard.set(today, forKey: Self.deliveriesDayKey)
            UserDefaults.standard.set(0, forKey: Self.deliveriesCountKey)
            todayDeliveries = 0
        }
    }

    private func bumpDeliveriesCounter() {
        let today = Self.dayString(Date())
        if UserDefaults.standard.string(forKey: Self.deliveriesDayKey) != today {
            UserDefaults.standard.set(today, forKey: Self.deliveriesDayKey)
            todayDeliveries = 0
        }
        todayDeliveries += 1
        UserDefaults.standard.set(todayDeliveries, forKey: Self.deliveriesCountKey)
    }

    /// Crash/launch/terminate breadcrumbs land in the same JSONL log that
/// "导出诊断日志" packs, so a user can hand over a single ZIP.
    private func installCrashLogging() {
        NSSetUncaughtExceptionHandler { exception in
            RelayLog.shared.event("uncaught_exception", [
                "name": exception.name.rawValue,
                "reason": exception.reason ?? "",
            ])
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            RelayLog.shared.event("app_terminate", [:])
        }
        RelayLog.shared.event("app_launch", [
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?",
        ])
    }

    func clearDiagnostics() {
        let fm = FileManager.default
        let directory = RelayLog.shared.directoryURL
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            switchHUD.show("没有可清除的日志")
            return
        }
        var removed = 0
        for file in files where file.pathExtension == "log" {
            if (try? fm.removeItem(at: file)) != nil { removed += 1 }
        }
        RelayLog.shared.event("diagnostics_cleared", ["files": removed])
        switchHUD.show("已清除 \(removed) 个日志文件")
    }

    static func screenPreferences(from settings: AppSettings) -> ScreenSharePreferences {
        ScreenSharePreferences(
            autoStopSeconds: max(0, settings.screenShareAutoStopMinutes * 60),
            blacklist: settings.screenShareBlacklist,
            pauseOnSecureInput: settings.screenSharePauseOnSecureInput,
            controlEnabled: settings.screenControlEnabled
        )
    }

    static func humanReason(_ raw: String) -> String {
        switch raw {
        case "no_accessibility": return "Mac 没拿到辅助功能权限；请在系统设置里授权后重试"
        case "no_focus": return "当前没有可输入的位置"
        case "secure_input": return "密码框不支持语音输入"
        case "direct_injection_failed": return "这个输入框不支持直接写入"
        case "focus_changed": return "输入过程中前台窗口变了，请重试"
        case "ai_not_configured": return "AI 未配置，已按原文输入"
        case "command_not_recognized": return "没听清语音命令"
        case "app_not_found": return "没找到这个 App"
        case "asr_not_ready": return "识别引擎还没准备好"
        case "empty_text", "empty_audio": return "没有识别到文字"
        case DeliveredText.imeUnconfirmedReason: return "已发送到输入法，上屏结果未确认"
        default: return raw
        }
    }
}
