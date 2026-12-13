import XCTest
@testable import VoiceRelayCore

final class ClipboardPolicyTests: XCTestCase {
    func testRestoreWhenClipboardUntouched() {
        XCTAssertTrue(ClipboardRestorePolicy.shouldRestore(writeChangeCount: 10, currentChangeCount: 10))
    }

    func testNeverRestoreOverUserCopy() {
        XCTAssertFalse(ClipboardRestorePolicy.shouldRestore(writeChangeCount: 10, currentChangeCount: 11))
    }
}

final class TextProcessingTests: XCTestCase {
    func testPunctuationAddsTerminalMark() {
        XCTAssertEqual(RuleTextNormalizer.punctuation("今天开会讨论需求"), "今天开会讨论需求。")
        XCTAssertEqual(RuleTextNormalizer.punctuation("Ship it"), "Ship it.")
        XCTAssertEqual(RuleTextNormalizer.punctuation("已经完成。"), "已经完成。")
    }

    func testPunctuationRemovesStraySpacesBetweenCJK() {
        XCTAssertEqual(RuleTextNormalizer.punctuation("今天 开会 讨论需求"), "今天开会讨论需求。")
    }

    func testPunctuationKeepsMixedTextSpacing() {
        XCTAssertEqual(RuleTextNormalizer.punctuation("打开 VS Code 写代码"), "打开 VS Code 写代码。")
    }

    func testRawModeNeverChangesText() {
        let processed = TextPipeline.process("原样输出", mode: .raw, targetLanguage: nil, config: TextProcessingConfig())
        XCTAssertEqual(processed.text, "原样输出")
        XCTAssertEqual(processed.mode, .raw)
        XCTAssertFalse(processed.applied)
    }

    func testAIModeWithoutConfigFallsBackToRaw() {
        let processed = TextPipeline.process("帮我润色一下", mode: .polish, targetLanguage: nil, config: TextProcessingConfig())
        XCTAssertEqual(processed.text, "帮我润色一下")
        XCTAssertEqual(processed.mode, .raw)
        XCTAssertFalse(processed.applied)
        XCTAssertEqual(processed.reason, "ai_not_configured")
    }

    func testAIModeUsesProviderAndTrims() {
        let provider = MockProvider(reply: "  这是润色后的文本。 \n")
        let processed = TextPipeline.process(
            "呃那个帮我润色一下",
            mode: .polish,
            targetLanguage: nil,
            config: TextProcessingConfig(baseURL: "http://127.0.0.1:1/v1", model: "m", apiKey: "k"),
            provider: provider
        )
        XCTAssertEqual(processed.text, "这是润色后的文本。")
        XCTAssertTrue(processed.applied)
        XCTAssertEqual(processed.mode, .polish)
        XCTAssertTrue(provider.lastSystemPrompt.contains("润色"))
    }

    func testAIFailureFallsBackToRaw() {
        let processed = TextPipeline.process(
            "原始文本",
            mode: .work,
            targetLanguage: nil,
            config: TextProcessingConfig(baseURL: "http://127.0.0.1:1/v1", model: "m", apiKey: "k"),
            provider: FailingProvider()
        )
        XCTAssertEqual(processed.text, "原始文本")
        XCTAssertEqual(processed.mode, .raw)
        XCTAssertFalse(processed.applied)
        XCTAssertTrue(processed.reason?.hasPrefix("ai_failed") ?? false)
    }

    func testSummarizePromptAndPipeline() {
        let prompt = TextPipeline.systemPrompt(for: .summarize, targetLanguage: "English")
        XCTAssertTrue(prompt.contains("要点"))

        let provider = MockProvider(reply: "- 第一点\n- 第二点")
        let processed = TextPipeline.process(
            "我们讨论了预算排期和风险",
            mode: .summarize,
            targetLanguage: nil,
            config: TextProcessingConfig(baseURL: "http://127.0.0.1:1/v1", model: "m", apiKey: "k"),
            provider: provider
        )
        XCTAssertTrue(processed.applied)
        XCTAssertEqual(processed.mode, .summarize)
        XCTAssertEqual(processed.text, "- 第一点\n- 第二点")
    }

    func testPolishTranslateRunsTwoSteps() {
        let provider = SequenceProvider(replies: ["润色后的英文意图", "Polished English"])
        let processed = TextPipeline.process(
            "呃我想说的是这个方案再改一下",
            mode: .polishTranslate,
            targetLanguage: "English",
            config: TextProcessingConfig(baseURL: "http://127.0.0.1:1/v1", model: "m", apiKey: "k"),
            provider: provider
        )
        XCTAssertTrue(processed.applied)
        XCTAssertEqual(processed.mode, .polishTranslate)
        XCTAssertEqual(processed.text, "Polished English")
        XCTAssertEqual(provider.calls.count, 2)
        XCTAssertTrue(provider.calls[0].system.contains("润色"))
        XCTAssertTrue(provider.calls[1].system.contains("English"))
    }

    func testTranslatePromptMentionsTargetLanguage() {
        let prompt = TextPipeline.systemPrompt(for: .translate, targetLanguage: "日本語")
        XCTAssertTrue(prompt.contains("日本語"))
    }

    func testSceneModeMapping() {
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.apple.dt.Xcode"), .programmer)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.microsoft.VSCode"), .programmer)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.apple.mail"), .work)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.microsoft.Outlook"), .work)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.apple.Safari"), .polish)
        XCTAssertEqual(TextMode.sceneMode(bundleId: nil), .polish)
    }

    func testSceneOverridesWinOverDefaults() {
        let overrides = ["com.apple.dt.xcode": "work", "com.foo": "summarize"]
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.apple.dt.Xcode", overrides: overrides), .work)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.foo.bar", overrides: overrides), .summarize)
        XCTAssertEqual(TextMode.sceneMode(bundleId: "com.apple.Safari", overrides: overrides), .polish)

        let processed = TextPipeline.process(
            "写个函数",
            mode: .auto,
            targetLanguage: nil,
            config: TextProcessingConfig(
                baseURL: "http://127.0.0.1:1/v1",
                model: "m",
                apiKey: "k",
                sceneOverrides: ["com.apple.dt.xcode": "summarize"]
            ),
            frontBundleId: "com.apple.dt.Xcode",
            provider: MockProvider(reply: "- 要点")
        )
        XCTAssertEqual(processed.mode, .summarize)
        XCTAssertTrue(processed.applied)
    }

    func testAutoModeResolvesFromFrontApp() {
        let provider = MockProvider(reply: "let x = 1")
        let processed = TextPipeline.process(
            "呃写个变量",
            mode: .auto,
            targetLanguage: nil,
            config: TextProcessingConfig(baseURL: "http://127.0.0.1:1/v1", model: "m", apiKey: "k"),
            frontBundleId: "com.apple.dt.Xcode",
            provider: provider
        )
        XCTAssertEqual(processed.mode, .programmer)
        XCTAssertTrue(processed.applied)
        XCTAssertTrue(provider.lastSystemPrompt.contains("程序员"))
    }

    func testAutoModeWithoutConfigFallsBackToRaw() {
        let processed = TextPipeline.process(
            "原始文本",
            mode: .auto,
            targetLanguage: nil,
            config: TextProcessingConfig(),
            frontBundleId: "com.apple.dt.Xcode"
        )
        XCTAssertEqual(processed.mode, .raw)
        XCTAssertFalse(processed.applied)
        XCTAssertEqual(processed.reason, "ai_not_configured")
    }

    func testConfigRequiresBaseURLAndKey() {
        XCTAssertFalse(TextProcessingConfig().isConfigured)
        XCTAssertFalse(TextProcessingConfig(baseURL: "https://x/v1", apiKey: "").isConfigured)
        XCTAssertTrue(TextProcessingConfig(baseURL: "https://x/v1", apiKey: "k").isConfigured)
    }

    func testStreamStopBackwardCompatibility() throws {
        let legacy = try JSONDecoder().decode(StreamStopMessage.self, from: Data(#"{"n":12}"#.utf8))
        XCTAssertEqual(legacy.n, 12)
        XCTAssertNil(legacy.mode)
        XCTAssertNil(legacy.inject)

        let extended = StreamStopMessage(n: 9, mode: "polish", lang: "English", inject: false)
        let decoded = try JSONDecoder().decode(StreamStopMessage.self, from: JSONEncoder().encode(extended))
        XCTAssertEqual(decoded, extended)
    }

    func testStreamStartPartialIsOptional() throws {
        let legacy = try JSONDecoder().decode(StreamStartMessage.self, from: Data(#"{"sr":16000,"ch":1,"codec":"pcm16"}"#.utf8))
        XCTAssertNil(legacy.partial)

        let start = StreamStartMessage(codec: "opus", partial: true)
        let decoded = try JSONDecoder().decode(StreamStartMessage.self, from: JSONEncoder().encode(start))
        XCTAssertEqual(decoded, start)
    }

    func testLevelMessageCarriesPartial() throws {
        let level = LevelMessage(level: 42, partial: "你好世界")
        let decoded = try JSONDecoder().decode(LevelMessage.self, from: JSONEncoder().encode(level))
        XCTAssertEqual(decoded, level)

        let plain = try JSONDecoder().decode(LevelMessage.self, from: Data(#"{"level":9}"#.utf8))
        XCTAssertNil(plain.partial)
    }

    func testResultCarriesRawAndMode() throws {
        let result = ResultMessage(
            ok: true, text: "润色后", ms: 800, len: 3, reason: nil, path: "ax",
            asrMs: 300, injectMs: 40, raw: "呃润色", mode: "polish"
        )
        let decoded = try JSONMessage.decode(ResultMessage.self, from: JSONMessage.encode(result))
        XCTAssertEqual(decoded.raw, "呃润色")
        XCTAssertEqual(decoded.mode, "polish")
        XCTAssertEqual(decoded, result)
    }

    func testInjectTextSubtype() {
        XCTAssertEqual(CommandSubtype.injectText.rawValue, 0x10)
        XCTAssertEqual(CommandSubtype.clipboardSetText.rawValue, 0x11)
        XCTAssertEqual(CommandSubtype.clipboardGetText.rawValue, 0x12)
        XCTAssertFalse(CommandSubtype.injectText.changesFocus)
        XCTAssertFalse(CommandSubtype.clipboardSetText.changesFocus)
        XCTAssertFalse(CommandSubtype.clipboardGetText.changesFocus)
    }

    func testCommandArgsCarryClipboardText() throws {
        let args = CommandArgs(text: "跨设备剪贴板")
        let decoded = try JSONDecoder().decode(CommandArgs.self, from: JSONEncoder().encode(args))
        XCTAssertEqual(decoded.text, "跨设备剪贴板")
        XCTAssertNil(decoded.bundleId)
    }

    private final class MockProvider: AICompletionProvider {
        let reply: String
        var lastSystemPrompt = ""

        init(reply: String) { self.reply = reply }

        func complete(systemPrompt: String, userText: String) throws -> String {
            lastSystemPrompt = systemPrompt
            return reply
        }
    }

    private final class SequenceProvider: AICompletionProvider {
        struct Exhausted: Error {}
        let replies: [String]
        private(set) var calls: [(system: String, user: String)] = []

        init(replies: [String]) { self.replies = replies }

        func complete(systemPrompt: String, userText: String) throws -> String {
            calls.append((systemPrompt, userText))
            guard calls.count <= replies.count else { throw Exhausted() }
            return replies[calls.count - 1]
        }
    }

    private final class FailingProvider: AICompletionProvider {
        struct Boom: Error {}
        func complete(systemPrompt: String, userText: String) throws -> String { throw Boom() }
    }
}

final class VersionCheckTests: XCTestCase {
    func testNewerVersions() {
        XCTAssertTrue(VersionCheck.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(VersionCheck.isNewer("1.1", than: "1.0.9"))
        XCTAssertTrue(VersionCheck.isNewer("2.0.0", than: "1.99.99"))
        XCTAssertTrue(VersionCheck.isNewer("v1.2.3", than: "1.2.2"))
    }

    func testNotNewer() {
        XCTAssertFalse(VersionCheck.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(VersionCheck.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(VersionCheck.isNewer("0.9.9", than: "1.0.0"))
        XCTAssertFalse(VersionCheck.isNewer("abc", than: "1.0.0"))
    }
}

final class ModelIntegrityTests: XCTestCase {
    func testValidation() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("vr-model-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        XCTAssertFalse(ModelIntegrity.validate(directory: dir, minModelBytes: 1, minTokenBytes: 1))
        fm.createFile(atPath: dir.appendingPathComponent("model.int8.onnx").path, contents: Data(repeating: 0, count: 10))
        fm.createFile(atPath: dir.appendingPathComponent("tokens.txt").path, contents: Data(repeating: 1, count: 5))
        XCTAssertTrue(ModelIntegrity.validate(directory: dir, minModelBytes: 10, minTokenBytes: 5))
        XCTAssertFalse(ModelIntegrity.validate(directory: dir, minModelBytes: 11, minTokenBytes: 5))
        XCTAssertFalse(ModelIntegrity.validate(directory: dir, minModelBytes: 10, minTokenBytes: 6))
    }

    func testPreviousNameDetection() {
        XCTAssertTrue(ASRModelLocator.isPrevious(URL(fileURLWithPath: "/x/sense-voice.previous-123")))
        XCTAssertFalse(ASRModelLocator.isPrevious(URL(fileURLWithPath: "/x/sherpa-onnx-sense-voice")))
    }
}

final class ScreenPolicyTests: XCTestCase {
    func testBlacklistPrefixMatch() {
        let list = ["com.apple.keychainaccess", "com.1password"]
        XCTAssertTrue(ScreenSharePolicy.isBlacklisted(bundleId: "com.apple.keychainaccess", blacklist: list))
        XCTAssertTrue(ScreenSharePolicy.isBlacklisted(bundleId: "com.1password.helper", blacklist: list))
        XCTAssertFalse(ScreenSharePolicy.isBlacklisted(bundleId: "com.apple.Safari", blacklist: list))
        XCTAssertFalse(ScreenSharePolicy.isBlacklisted(bundleId: nil, blacklist: list))
        XCTAssertFalse(ScreenSharePolicy.isBlacklisted(bundleId: "com.apple.Safari", blacklist: []))
    }

    func testBlacklistParsing() {
        let parsed = ScreenSharePolicy.parseBlacklist(" com.a , com.b\ncom.c；com.d ;; ")
        XCTAssertEqual(parsed, ["com.a", "com.b", "com.c", "com.d"])
    }

    func testMuteDecision() {
        XCTAssertTrue(ScreenSharePolicy.shouldMute(userPaused: true, privacyPaused: false))
        XCTAssertTrue(ScreenSharePolicy.shouldMute(userPaused: false, privacyPaused: true))
        XCTAssertFalse(ScreenSharePolicy.shouldMute(userPaused: false, privacyPaused: false))
    }

    func testAutoStop() {
        XCTAssertTrue(ScreenSharePolicy.shouldAutoStop(liveSeconds: 601, limitSeconds: 600))
        XCTAssertFalse(ScreenSharePolicy.shouldAutoStop(liveSeconds: 599, limitSeconds: 600))
        XCTAssertFalse(ScreenSharePolicy.shouldAutoStop(liveSeconds: 9999, limitSeconds: 0))
        XCTAssertFalse(ScreenSharePolicy.shouldAutoStop(liveSeconds: -1, limitSeconds: 600))
    }

    func testControlPolicy() {
        XCTAssertTrue(ScreenSharePolicy.isControlAllowed(controlEnabled: true, sessionLive: true, authed: true))
        XCTAssertFalse(ScreenSharePolicy.isControlAllowed(controlEnabled: false, sessionLive: true, authed: true))
        XCTAssertFalse(ScreenSharePolicy.isControlAllowed(controlEnabled: true, sessionLive: false, authed: true))
        XCTAssertFalse(ScreenSharePolicy.isControlAllowed(controlEnabled: true, sessionLive: true, authed: false))
    }

    func testPointerDeltaClamp() {
        XCTAssertEqual(ScreenSharePolicy.clampPointerDelta(10), 10)
        XCTAssertEqual(ScreenSharePolicy.clampPointerDelta(999), 240)
        XCTAssertEqual(ScreenSharePolicy.clampPointerDelta(-999), -240)
        XCTAssertEqual(ScreenSharePolicy.clampPointerDelta(.infinity), 0)
        XCTAssertEqual(ScreenSharePolicy.clampPointerDelta(.nan), 0)
    }

    func testControlTypeValidation() {
        for type in ["move", "click", "down", "up", "scroll", "point"] {
            XCTAssertTrue(ScreenSharePolicy.validControlType(type))
        }
        XCTAssertFalse(ScreenSharePolicy.validControlType("key"))
        XCTAssertFalse(ScreenSharePolicy.validControlType(""))
    }

    func testContentPointUndoesScaleAndCentering() {
        // 内容 1000x800 点，画面 1000x800 像素：1:1，四角就是内容的角。
        let corner = ScreenSharePolicy.contentPoint(
            normalizedX: 0, normalizedY: 0,
            contentWidth: 1000, contentHeight: 800,
            imageWidth: 1000, imageHeight: 800
        )
        XCTAssertEqual(corner.x, 0, accuracy: 0.001)
        XCTAssertEqual(corner.y, 0, accuracy: 0.001)

        let middle = ScreenSharePolicy.contentPoint(
            normalizedX: 0.5, normalizedY: 0.5,
            contentWidth: 1000, contentHeight: 800,
            imageWidth: 1000, imageHeight: 800
        )
        XCTAssertEqual(middle.x, 500, accuracy: 0.001)
        XCTAssertEqual(middle.y, 400, accuracy: 0.001)
    }

    func testContentPointHandlesLetterboxedContent() {
        // 内容 1600x1000（宽比 1.6）放进 1600x1000 的画面：比例相同，无黑边。
        let exact = ScreenSharePolicy.contentPoint(
            normalizedX: 1, normalizedY: 1,
            contentWidth: 1600, contentHeight: 1000,
            imageWidth: 1600, imageHeight: 1000
        )
        XCTAssertEqual(exact.x, 1600, accuracy: 0.001)
        XCTAssertEqual(exact.y, 1000, accuracy: 0.001)

        // 内容 1000x1000 放进 1600x1000：缩放到 1000x1000，左右各留 300 像素黑边。
        // 点画面正中应当落在内容正中，而不是内容中心偏左。
        let centered = ScreenSharePolicy.contentPoint(
            normalizedX: 0.5, normalizedY: 0.5,
            contentWidth: 1000, contentHeight: 1000,
            imageWidth: 1600, imageHeight: 1000
        )
        XCTAssertEqual(centered.x, 500, accuracy: 0.001)
        XCTAssertEqual(centered.y, 500, accuracy: 0.001)

        // 画面最左边落在黑边上，对应内容左侧之外（负值说明有偏移量）。
        let leftEdge = ScreenSharePolicy.contentPoint(
            normalizedX: 0, normalizedY: 0.5,
            contentWidth: 1000, contentHeight: 1000,
            imageWidth: 1600, imageHeight: 1000
        )
        XCTAssertEqual(leftEdge.x, -300, accuracy: 0.001)
    }

    func testContentPointClampsOutOfRangeInput() {
        let beyond = ScreenSharePolicy.contentPoint(
            normalizedX: 1.8, normalizedY: -0.4,
            contentWidth: 1000, contentHeight: 800,
            imageWidth: 1000, imageHeight: 800
        )
        XCTAssertEqual(beyond.x, 1000, accuracy: 0.001)
        XCTAssertEqual(beyond.y, 0, accuracy: 0.001)

        let invalid = ScreenSharePolicy.contentPoint(
            normalizedX: .nan, normalizedY: .infinity,
            contentWidth: 0, contentHeight: 0,
            imageWidth: 0, imageHeight: 0
        )
        XCTAssertEqual(invalid.x, 0, accuracy: 0.001)
        XCTAssertEqual(invalid.y, 0, accuracy: 0.001)
    }

    func testControlEventBudget() {
        let start = Date(timeIntervalSince1970: 1000)
        var budget = ControlEventBudget(limitPerSecond: 2, now: start)
        XCTAssertTrue(budget.allow(at: start))
        XCTAssertTrue(budget.allow(at: start.addingTimeInterval(0.2)))
        XCTAssertFalse(budget.allow(at: start.addingTimeInterval(0.5)))
        XCTAssertTrue(budget.allow(at: start.addingTimeInterval(1.1)))

        var tiny = ControlEventBudget(limitPerSecond: 0, now: start)
        XCTAssertTrue(tiny.allow(at: start), "limit clamps to at least 1")
        XCTAssertFalse(tiny.allow(at: start))
    }
}

final class VoiceCommandTests: XCTestCase {
    func testSwitchAppCommands() {
        XCTAssertEqual(VoiceCommandMatcher.match("切换到 VS Code"), .switchApp(query: "VSCode"))
        XCTAssertEqual(VoiceCommandMatcher.match("打开微信。"), .switchApp(query: "微信"))
        XCTAssertEqual(VoiceCommandMatcher.match("启动飞书"), .switchApp(query: "飞书"))
        XCTAssertEqual(VoiceCommandMatcher.match("切换到备忘录"), .switchApp(query: "备忘录"))
    }

    func testNavigationCommands() {
        XCTAssertEqual(VoiceCommandMatcher.match("下一个应用"), .nextApp)
        XCTAssertEqual(VoiceCommandMatcher.match("切换下一个应用！"), .nextApp)
        XCTAssertEqual(VoiceCommandMatcher.match("上一个 App"), .previousApp)
        XCTAssertEqual(VoiceCommandMatcher.match("下一个窗口"), .nextWindow)
        XCTAssertEqual(VoiceCommandMatcher.match("激活光标"), .activateFocus)
        XCTAssertEqual(VoiceCommandMatcher.match("撤销。"), .undo)
        XCTAssertEqual(VoiceCommandMatcher.match("全选"), .selectAll)
        XCTAssertEqual(VoiceCommandMatcher.match("回车"), .returnKey)
    }

    func testBackspaceCounts() {
        XCTAssertEqual(VoiceCommandMatcher.match("删除"), .backspace(count: 1))
        XCTAssertEqual(VoiceCommandMatcher.match("退格3个字符"), .backspace(count: 3))
        XCTAssertEqual(VoiceCommandMatcher.match("删除5个字"), .backspace(count: 5))
        XCTAssertEqual(VoiceCommandMatcher.match("删除十二个字"), .backspace(count: 12))
        XCTAssertEqual(VoiceCommandMatcher.match("删掉十个字"), .backspace(count: 10))
    }

    func testUnrelatedTextDoesNotMatch() {
        XCTAssertNil(VoiceCommandMatcher.match("今天天气不错"))
        XCTAssertNil(VoiceCommandMatcher.match(""))
        XCTAssertNil(VoiceCommandMatcher.match("帮我打开一下这个需求文档看看哪里有问题"))
    }

    func testCommandModeNeverUsesAI() {
        XCTAssertFalse(TextMode.command.usesAI)
        let processed = TextPipeline.process("撤销", mode: .command, targetLanguage: nil, config: TextProcessingConfig())
        XCTAssertEqual(processed.text, "撤销")
        XCTAssertFalse(processed.applied)
    }
}

final class PairingRotationTests: XCTestCase {
    func testNewPairingRotatesCodeAndKeepsDeviceKey() {
        let store = PairingStore(fixedCode: "123456", persist: false)
        let challenge = Data(repeating: 7, count: 32)
        let oldKey = store.derivedKey(from: "123456")
        var rotated: String?
        store.onCodeRotated = { rotated = $0 }

        let mac = RelayCrypto.hmacSHA256(key: oldKey, message: challenge)
        XCTAssertTrue(store.verify(deviceMid: "phone-1", challenge: challenge, mac: mac))
        XCTAssertNotEqual(store.code, "123456", "pairing code must be single-use")
        XCTAssertEqual(rotated, store.code)

        // The paired device's stored key keeps working after rotation.
        XCTAssertTrue(store.verify(deviceMid: "phone-1", challenge: challenge, mac: mac))

        // A new device using the old code is rejected.
        XCTAssertFalse(store.verify(deviceMid: "phone-2", challenge: challenge, mac: mac))
        XCTAssertEqual(store.pairedDeviceCount, 1)
    }
}