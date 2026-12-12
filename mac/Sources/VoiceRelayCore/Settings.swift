import Foundation

public struct AppSettings: Codable, Equatable {
    public var port: Int = 8787
    /// Plaintext listener kept for v1 phones on the LAN only (never public).
    public var legacyPort: Int = 8789
    /// Off by default: only private sources may connect. Turning it on allows
    /// already-paired v2 devices to reach the TLS listener from the Internet.
    public var remoteAccessEnabled: Bool = false
    public var backend: String = "A"
    public var launchAtLogin: Bool = false
    public var showOverlay: Bool = true
    public var echoReturn: Bool = false
    public var focusTabFallback: Bool = true
    public var maxRecordSeconds: Int = 60
    public var sensitivity: Int = 62
    public var releaseDelayMs: Int = 180
    public var asrLanguage: String = "zh"
    public var useITN: Bool = true
    public var showPairingOnLaunch: Bool = true
    public var recentTextLimit: Int = 3
    public var bleEnabled: Bool = false
    /// Off by default: direct AX/Unicode insertion only. Enabling allows a temporary clipboard paste.
    public var allowPasteInjection: Bool = false
    public var virtualDeviceName: String = "BlackHole 2ch"
    /// Default text mode offered on the phone (raw / punctuation / polish / work / programmer / translate).
    public var textMode: String = "raw"
    /// OpenAI-compatible endpoint; the API key itself lives in the Keychain.
    public var aiBaseURL: String = ""
    public var aiModel: String = "gpt-4o-mini"
    public var aiTargetLanguage: String = "English"
    /// Bundle-id prefix → text mode overrides for 智能场景 (e.g. "com.apple.dt.xcode": "programmer").
    public var sceneOverrides: [String: String] = [:]
    /// Screen sharing privacy (doc1 §1.7).
    public var screenShareAutoStopMinutes: Int = 10
    public var screenSharePauseOnSecureInput: Bool = true
    /// Bundle-id prefixes that are never shared automatically (comma separated in the UI).
    public var screenShareBlacklist: [String] = []
    /// Off by default: the phone may not move the Mac cursor until this is on.
    public var screenControlEnabled: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case port, legacyPort, remoteAccessEnabled, backend, launchAtLogin, showOverlay
        case echoReturn, focusTabFallback, maxRecordSeconds, sensitivity, releaseDelayMs
        case asrLanguage, useITN, showPairingOnLaunch, recentTextLimit, bleEnabled
        case allowPasteInjection, virtualDeviceName, textMode, aiBaseURL, aiModel
        case aiTargetLanguage, sceneOverrides, screenShareAutoStopMinutes
        case screenSharePauseOnSecureInput, screenShareBlacklist, screenControlEnabled
    }

    /// Decodes every key with a default so settings saved by an older build
    /// keep working after new fields are added. The synthesized decoder would
    /// throw on the first missing key and `load()` would silently reset all
    /// user preferences.
    public init(from decoder: Decoder) throws {
        let defaults = AppSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self = defaults
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? defaults.port
        legacyPort = try container.decodeIfPresent(Int.self, forKey: .legacyPort) ?? defaults.legacyPort
        remoteAccessEnabled = try container.decodeIfPresent(Bool.self, forKey: .remoteAccessEnabled) ?? defaults.remoteAccessEnabled
        backend = try container.decodeIfPresent(String.self, forKey: .backend) ?? defaults.backend
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        showOverlay = try container.decodeIfPresent(Bool.self, forKey: .showOverlay) ?? defaults.showOverlay
        echoReturn = try container.decodeIfPresent(Bool.self, forKey: .echoReturn) ?? defaults.echoReturn
        focusTabFallback = try container.decodeIfPresent(Bool.self, forKey: .focusTabFallback) ?? defaults.focusTabFallback
        maxRecordSeconds = try container.decodeIfPresent(Int.self, forKey: .maxRecordSeconds) ?? defaults.maxRecordSeconds
        sensitivity = try container.decodeIfPresent(Int.self, forKey: .sensitivity) ?? defaults.sensitivity
        releaseDelayMs = try container.decodeIfPresent(Int.self, forKey: .releaseDelayMs) ?? defaults.releaseDelayMs
        asrLanguage = try container.decodeIfPresent(String.self, forKey: .asrLanguage) ?? defaults.asrLanguage
        useITN = try container.decodeIfPresent(Bool.self, forKey: .useITN) ?? defaults.useITN
        showPairingOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .showPairingOnLaunch) ?? defaults.showPairingOnLaunch
        recentTextLimit = try container.decodeIfPresent(Int.self, forKey: .recentTextLimit) ?? defaults.recentTextLimit
        bleEnabled = try container.decodeIfPresent(Bool.self, forKey: .bleEnabled) ?? defaults.bleEnabled
        allowPasteInjection = try container.decodeIfPresent(Bool.self, forKey: .allowPasteInjection) ?? defaults.allowPasteInjection
        virtualDeviceName = try container.decodeIfPresent(String.self, forKey: .virtualDeviceName) ?? defaults.virtualDeviceName
        textMode = try container.decodeIfPresent(String.self, forKey: .textMode) ?? defaults.textMode
        aiBaseURL = try container.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? defaults.aiBaseURL
        aiModel = try container.decodeIfPresent(String.self, forKey: .aiModel) ?? defaults.aiModel
        aiTargetLanguage = try container.decodeIfPresent(String.self, forKey: .aiTargetLanguage) ?? defaults.aiTargetLanguage
        sceneOverrides = try container.decodeIfPresent([String: String].self, forKey: .sceneOverrides) ?? defaults.sceneOverrides
        screenShareAutoStopMinutes = try container.decodeIfPresent(Int.self, forKey: .screenShareAutoStopMinutes) ?? defaults.screenShareAutoStopMinutes
        screenSharePauseOnSecureInput = try container.decodeIfPresent(Bool.self, forKey: .screenSharePauseOnSecureInput) ?? defaults.screenSharePauseOnSecureInput
        screenShareBlacklist = try container.decodeIfPresent([String].self, forKey: .screenShareBlacklist) ?? defaults.screenShareBlacklist
        screenControlEnabled = try container.decodeIfPresent(Bool.self, forKey: .screenControlEnabled) ?? defaults.screenControlEnabled
    }

    public static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: "VoiceRelaySettings"),
              let value = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return value
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "VoiceRelaySettings")
        }
    }
}

public enum ASRModelLocator {
    public static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceRelay", isDirectory: true)
    }

    public static var modelsDirectory: URL {
        supportDirectory.appendingPathComponent("models", isDirectory: true)
    }

    /// Finds the SenseVoice int8 model bundle downloaded by scripts/download-models.sh.
    public static func senseVoiceDirectory() -> URL? {
        let candidates = modelDirectories()
        if let active = UserDefaults.standard.string(forKey: activeModelKey),
           let directory = candidates.first(where: { $0.lastPathComponent == active }) {
            return directory
        }
        return candidates.first
    }

    /// All installed model versions (excluding rollback backups), newest first.
    public static func modelDirectories() -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: modelsDirectory, includingPropertiesForKeys: nil) else { return [] }
        return entries
            .filter { $0.lastPathComponent.contains("sense-voice") && $0.hasDirectoryPath }
            .filter { !isPrevious($0) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .filter { isValidModel($0) }
    }

    /// Kept-aside copies created right before an update; can be activated again.
    public static func rollbackDirectories() -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: modelsDirectory, includingPropertiesForKeys: nil) else { return [] }
        return entries
            .filter { $0.lastPathComponent.contains("sense-voice") && $0.hasDirectoryPath && isPrevious($0) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .filter { isValidModel($0) }
    }

    public static func isPrevious(_ directory: URL) -> Bool {
        directory.lastPathComponent.contains(".previous-")
    }

    private static var activeModelKey: String { "VoiceRelayActiveModel" }

    /// Rollback / pin a specific installed version. Pass nil to use the newest.
    public static func setActiveModel(name: String?) {
        if let name {
            UserDefaults.standard.set(name, forKey: activeModelKey)
        } else {
            UserDefaults.standard.removeObject(forKey: activeModelKey)
        }
    }

    public static var activeModelName: String? {
        UserDefaults.standard.string(forKey: activeModelKey)
    }

    private static func isValidModel(_ directory: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: directory.appendingPathComponent("model.int8.onnx").path)
            && fm.fileExists(atPath: directory.appendingPathComponent("tokens.txt").path)
    }
}
