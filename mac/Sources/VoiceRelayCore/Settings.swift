import Foundation

public struct AppSettings: Codable, Equatable {
    public var port: Int = 8787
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
