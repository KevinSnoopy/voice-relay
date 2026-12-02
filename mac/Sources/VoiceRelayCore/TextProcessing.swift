import Foundation

/// Optional post-processing between ASR and text injection.
/// Raw recognition must always stay available; every other mode is an enhancement.
public enum TextMode: String, CaseIterable, Sendable {
    case raw
    case auto
    case punctuation
    case polish
    case work
    case programmer
    case translate
    case summarize
    case polishTranslate
    case command

    public var displayName: String {
        switch self {
        case .raw: return "极速输入"
        case .auto: return "智能场景"
        case .punctuation: return "智能标点"
        case .polish: return "AI 润色"
        case .work: return "正式表达"
        case .programmer: return "程序员模式"
        case .translate: return "翻译模式"
        case .summarize: return "总结要点"
        case .polishTranslate: return "润色+翻译"
        case .command: return "语音命令"
        }
    }

    public var usesAI: Bool {
        switch self {
        case .raw, .punctuation, .command: return false
        default: return true
        }
    }

    /// Scene-aware mode: user overrides first, then built-in app defaults.
    public static func sceneMode(bundleId: String?, overrides: [String: String] = [:]) -> TextMode {
        guard let bundleId = bundleId?.lowercased(), !bundleId.isEmpty else { return .polish }
        for (prefix, rawMode) in overrides {
            let normalized = prefix.lowercased()
            guard !normalized.isEmpty else { continue }
            if bundleId == normalized || bundleId.hasPrefix(normalized),
               let mode = TextMode(rawValue: rawMode), mode != .auto {
                return mode
            }
        }
        let programmerApps = ["com.apple.dt.xcode", "com.microsoft.vscode", "com.todesktop.cursor", "com.apple.terminal", "com.googlecode.iterm2"]
        let workApps = ["com.apple.mail", "com.microsoft.outlook", "com.microsoft.teams", "com.tinyspeck.slackmacgap", "com.apple.notes"]
        if programmerApps.contains(where: { bundleId.hasPrefix($0) }) { return .programmer }
        if workApps.contains(where: { bundleId.hasPrefix($0) }) { return .work }
        return .polish
    }
}

public struct ProcessedText {
    public var text: String
    public var mode: TextMode
    /// False when the requested mode could not run and the raw text was kept.
    public var applied: Bool
    public var reason: String?

    public init(text: String, mode: TextMode, applied: Bool, reason: String? = nil) {
        self.text = text
        self.mode = mode
        self.applied = applied
        self.reason = reason
    }
}

public enum TextProcessingError: Error, CustomStringConvertible {
    case notConfigured
    case invalidURL
    case httpStatus(Int, String?)
    case emptyResponse

    public var description: String {
        switch self {
        case .notConfigured: return "AI provider not configured"
        case .invalidURL: return "invalid AI provider URL"
        case .httpStatus(let code, let body): return "AI provider HTTP \(code)\(body.map { ": \($0)" } ?? "")"
        case .emptyResponse: return "AI provider returned no text"
        }
    }
}

/// Rule-based punctuation cleanup; works fully offline.
public enum RuleTextNormalizer {
    private static let cjkRange = "\u{4E00}-\u{9FFF}"
    private static let cjkPunctuation = "，。！？、；："
    private static let terminalCharacters = Set("。！？!?…；;:：、，,.")

    public static func punctuation(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return text }
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        text = removeSpacesBetweenCJK(text)
        if let last = text.last, !terminalCharacters.contains(last) {
            text.append(containsCJK(text) ? "。" : ".")
        }
        return text
    }

    /// Chinese input from ASR sometimes gets stray spaces between characters.
    public static func removeSpacesBetweenCJK(_ input: String) -> String {
        let pattern = "(?<=[\(cjkRange)\(cjkPunctuation)])\\s+(?=[\(cjkRange)\(cjkPunctuation)])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "")
    }

    public static func containsCJK(_ input: String) -> Bool {
        input.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }
}

/// Sync pipeline executed on the ASR queue. Raw text is always the fallback.
public enum TextPipeline {
    public static func process(
        _ text: String,
        mode: TextMode,
        targetLanguage: String?,
        config: TextProcessingConfig,
        frontBundleId: String? = nil,
        provider: AICompletionProvider? = nil
    ) -> ProcessedText {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ProcessedText(text: trimmed, mode: mode, applied: false, reason: "empty_text")
        }
        let effective = mode == .auto ? TextMode.sceneMode(bundleId: frontBundleId, overrides: config.sceneOverrides) : mode
        switch effective {
        case .raw, .command:
            return ProcessedText(text: trimmed, mode: effective, applied: false)
        case .punctuation:
            return ProcessedText(text: RuleTextNormalizer.punctuation(trimmed), mode: .punctuation, applied: true)
        case .auto:
            return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "auto_unresolved")
        case .polishTranslate:
            guard config.isConfigured || provider != nil else {
                return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_not_configured")
            }
            let engine = provider ?? OpenAICompatibleProvider(config: config)
            do {
                let polished = try engine.complete(
                    systemPrompt: systemPrompt(for: .polish, targetLanguage: targetLanguage ?? config.targetLanguage),
                    userText: trimmed
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !polished.isEmpty else {
                    return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_empty")
                }
                let translated = try engine.complete(
                    systemPrompt: systemPrompt(for: .translate, targetLanguage: targetLanguage ?? config.targetLanguage),
                    userText: polished
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !translated.isEmpty else {
                    return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_empty")
                }
                return ProcessedText(text: translated, mode: .polishTranslate, applied: true)
            } catch {
                return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_failed: \(error)")
            }
        default:
            guard config.isConfigured || provider != nil else {
                return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_not_configured")
            }
            let engine = provider ?? OpenAICompatibleProvider(config: config)
            do {
                let output = try engine.complete(
                    systemPrompt: systemPrompt(for: effective, targetLanguage: targetLanguage ?? config.targetLanguage),
                    userText: trimmed
                )
                let cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else {
                    return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_empty")
                }
                return ProcessedText(text: cleaned, mode: effective, applied: true)
            } catch {
                return ProcessedText(text: trimmed, mode: .raw, applied: false, reason: "ai_failed: \(error)")
            }
        }
    }

    public static func systemPrompt(for mode: TextMode, targetLanguage: String) -> String {
        let shared = "你是语音输入法的文本后处理器。只输出处理后的文本本身，不要解释、不要加引号、不要使用 Markdown。保留原意，不要扩写或杜撰。"
        switch mode {
        case .polish:
            return shared + "把口语转写润色为自然流畅的书面表达，去掉口头禅和重复。"
        case .work:
            return shared + "把口语整理为正式、简洁的职场书面表达，适合邮件或工作消息。"
        case .programmer:
            return shared + "面向程序员：保留技术术语、英文缩写、代码标识符与人名大小写（如 API、VS Code、SwiftUI），把口语整理成简洁的指令或说明。"
        case .translate:
            return shared + "把输入翻译为\(targetLanguage)，只输出译文。"
        case .summarize:
            return shared + "把口述内容整理为 3–5 条要点，每条一行并以「- 」开头；不要添加原意之外的信息。"
        default:
            return shared
        }
    }
}

public protocol AICompletionProvider: AnyObject {
    func complete(systemPrompt: String, userText: String) throws -> String
}

/// Any OpenAI-compatible /chat/completions endpoint (OpenAI, DeepSeek, Ollama, LM Studio…).
public final class OpenAICompatibleProvider: AICompletionProvider {
    private let config: TextProcessingConfig
    private let timeout: TimeInterval

    public init(config: TextProcessingConfig, timeout: TimeInterval = 12) {
        self.config = config
        self.timeout = timeout
    }

    public func complete(systemPrompt: String, userText: String) throws -> String {
        guard config.isConfigured else { throw TextProcessingError.notConfigured }
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let path = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
        guard let url = URL(string: path) else { throw TextProcessingError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userText],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<String, Error> = .failure(TextProcessingError.emptyResponse)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                result = .failure(error)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                result = .failure(TextProcessingError.emptyResponse)
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                let body = data.flatMap { String(data: $0, encoding: .utf8) }?.prefix(200)
                result = .failure(TextProcessingError.httpStatus(http.statusCode, body.map(String.init)))
                return
            }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                result = .failure(TextProcessingError.emptyResponse)
                return
            }
            result = .success(content)
        }
        task.resume()
        guard semaphore.wait(timeout: .now() + timeout + 1) == .success else {
            task.cancel()
            throw TextProcessingError.httpStatus(408, "timeout")
        }
        switch result {
        case .success(let text): return text
        case .failure(let error): throw error
        }
    }
}