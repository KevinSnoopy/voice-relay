import Foundation

/// Deterministic voice-command grammar for command mode.
/// Only a small, safe subset: no destructive actions besides undo/backspace.
public enum VoiceCommand: Equatable {
    case switchApp(query: String)
    case nextApp
    case previousApp
    case nextWindow
    case activateFocus
    case undo
    case returnKey
    case backspace(count: Int)
    case selectAll

    public var changesFocus: Bool {
        switch self {
        case .switchApp, .nextApp, .previousApp, .nextWindow, .activateFocus:
            return true
        default:
            return false
        }
    }
}

public enum VoiceCommandMatcher {
    /// Normalizes ASR output (spaces, trailing punctuation) and matches it
    /// against the supported command patterns. Returns nil when unsure.
    public static func match(_ raw: String) -> VoiceCommand? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: " ", with: "")
        text = text.replacingOccurrences(of: "\u{3000}", with: "")
        let trailing = CharacterSet(charactersIn: "。．.!！?？,，、;；")
        while let last = text.unicodeScalars.last, trailing.contains(last) {
            text.removeLast()
        }
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()

        if lower == "下一个应用" || lower == "下一个app" || lower == "切换下一个应用" || lower == "下一个程序" {
            return .nextApp
        }
        if lower == "上一个应用" || lower == "上一个app" || lower == "切换上一个应用" || lower == "上一个程序" {
            return .previousApp
        }
        if lower == "下一个窗口" || lower == "切换窗口" {
            return .nextWindow
        }
        if lower == "激活光标" || lower == "聚焦输入框" || lower == "激活输入框" {
            return .activateFocus
        }
        if lower == "撤销" || lower == "撤回" || lower == "撤销上一句" {
            return .undo
        }
        if lower == "回车" || lower == "换行" || lower == "按回车" {
            return .returnKey
        }
        if lower == "全选" {
            return .selectAll
        }
        if lower == "删除" || lower == "退格" {
            return .backspace(count: 1)
        }
        if let count = backspaceCount(from: text) {
            return .backspace(count: count)
        }
        for prefix in ["切换到", "切换至", "打开", "启动"] where lower.hasPrefix(prefix) {
            var query = String(text.dropFirst(prefix.count))
            for suffix in ["应用", "app", "App"] where query.hasSuffix(suffix) {
                query = String(query.dropLast(suffix.count))
            }
            query = query.trimmingCharacters(in: .whitespaces)
            if !query.isEmpty {
                return .switchApp(query: query)
            }
        }
        return nil
    }

    private static let digits: [Character: Int] = [
        "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]

    /// 「删除5个字」「退格 3 个字符」「删掉十二个字」
    private static func backspaceCount(from text: String) -> Int? {
        let patterns = ["删除", "删掉", "退格"]
        for pattern in patterns where text.contains(pattern) {
            let rest = text.replacingOccurrences(of: pattern, with: "")
            var digitsPart = rest
            for token in ["个字符", "个字", "字符", "个"] {
                digitsPart = digitsPart.replacingOccurrences(of: token, with: "")
            }
            if let value = Int(digitsPart) {
                return min(max(value, 1), 100)
            }
            if let value = chineseNumber(digitsPart) {
                return min(max(value, 1), 100)
            }
        }
        return nil
    }

    private static func chineseNumber(_ text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        if text.count == 1, let value = digits[text.first!] {
            return value
        }
        if text == "十" { return 10 }
        if text.count == 2, text.first == "十", let ones = digits[text.last!] {
            return 10 + ones
        }
        if text.count == 2, text.hasSuffix("十"), let tens = digits[text.first!] {
            return tens * 10
        }
        if text.count == 2, let tens = digits[text.first!], text.dropFirst().first == "十" {
            return tens * 10
        }
        if text.count == 3, text[text.index(text.startIndex, offsetBy: 1)] == "十",
           let tens = digits[text.first!], let ones = digits[text.last!], tens > 0 {
            return tens * 10 + ones
        }
        return nil
    }
}