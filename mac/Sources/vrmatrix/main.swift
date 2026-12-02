import Foundation
import AppKit
import Carbon
import VoiceRelayCore

/// Injection compatibility matrix helper (docs/07).
/// Default mode is read-only diagnostics: it reports which running apps expose
/// an editable AX target, whether Secure Input is active, etc. Actual typing
/// only happens with an explicit `--inject <bundleId>` and an already-running
/// target; nothing is sent to other apps.

struct Options {
    var injectBundle: String?
    var text = "VoiceRelay 注入测试 123"
    var json = false
    var all = false
    var allowPaste = false
    var enableAX = false
}

let matrixBundleIds = [
    "com.tencent.xinWeChat",
    "com.apple.TextEdit",
    "com.apple.Safari",
    "com.google.Chrome",
    "com.microsoft.VSCode",
    "com.apple.dt.Xcode",
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "notion.id",
    "com.tinyspeck.slackmacgap",
    "com.electron.lark",
    "com.bytedance.lark",
    "com.microsoft.Outlook",
    "com.apple.mail",
]

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    while !args.isEmpty {
        let arg = args.removeFirst()
        switch arg {
        case "--inject":
            options.injectBundle = args.first
            if !args.isEmpty { args.removeFirst() }
        case "--text":
            if let value = args.first {
                options.text = value
                args.removeFirst()
            }
        case "--json":
            options.json = true
        case "--all":
            options.all = true
        case "--paste":
            options.allowPaste = true
        case "--enable-ax":
            options.enableAX = true
        case "--help", "-h":
            printHelp()
            exit(0)
        default:
            FileHandle.standardError.write(Data("unknown option: \(arg)\n".utf8))
            printHelp()
            exit(64)
        }
    }
    return options
}

func printHelp() {
    print("""
    vrmatrix · VoiceRelay 注入兼容性矩阵

    用法:
      swift run vrmatrix                 # 只读诊断：前台 App + 矩阵内 App 的 AX 可注入性
      swift run vrmatrix --all           # 扫描所有常规 App（可能较慢）
      swift run vrmatrix --json          # 机器可读输出
      swift run vrmatrix --enable-ax     # 先请 Electron/Chromium 开启 AX 树（Slack/飞书/VS Code）
      swift run vrmatrix --inject com.apple.TextEdit --text "测试 123"
                                          # 明确指定目标 App 后执行一次真实注入并回读校验
      swift run vrmatrix --inject <bundle> --paste
                                          # 允许剪贴板兜底（等价设置里的兼容模式）

    注意:
      · 辅助功能权限按“运行它的进程”判定：请在已获授权的终端里运行，
        或以 /Applications/VoiceRelay.app 的身份体验为准。
      · 默认不输入任何文字；--inject 只会写入指定 bundle，且要求目标已在前台
        或可被激活。微信/飞书等 App 里请先打开一个不会发出去的草稿框。
    """)
}

func jsonString(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject(value),
          let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]) else {
        return "{}"
    }
    return String(data: data, encoding: .utf8) ?? "{}"
}

func focusedSnapshot(pid: pid_t) -> [String: Any] {
    guard let element = AXFocus.focusedElement(pid: pid) else {
        return ["focused": false]
    }
    return [
        "focused": true,
        "role": AXFocus.role(element) ?? "?",
        "editable": AXFocus.isEditable(element),
        "web_editable": AXFocus.isWebEditable(element),
        "descriptor": AXFocus.descriptor(element) ?? "",
    ]
}

func scan(_ options: Options) {
    let running = NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && !$0.isTerminated }
    let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var apps: [[String: Any]] = []

    for app in running {
        let bundleId = app.bundleIdentifier ?? ""
        let isMatrixApp = matrixBundleIds.contains(where: { bundleId.hasPrefix($0) })
        let isFront = app.processIdentifier == frontPid
        guard options.all || isMatrixApp || isFront else { continue }

        if options.enableAX {
            AXFocus.requestAccessibilityTree(pid: app.processIdentifier)
            Thread.sleep(forTimeInterval: 1.2)
        }
        let started = Date()
        let focus = focusedSnapshot(pid: app.processIdentifier)
        let candidates = AXFocus.allEditableElements(pid: app.processIdentifier).count
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        var entry: [String: Any] = [
            "name": app.localizedName ?? "?",
            "bundleId": bundleId,
            "pid": Int(app.processIdentifier),
            "frontmost": isFront,
            "editable_candidates": candidates,
            "scan_ms": elapsed,
        ]
        for (key, value) in focus { entry[key] = value }
        apps.append(entry)
    }

    let payload: [String: Any] = [
        "ax_trusted": AXIsProcessTrusted(),
        "secure_input": IsSecureEventInputEnabled(),
        "count": apps.count,
        "apps": apps,
    ]
    if options.json {
        print(jsonString(payload))
        return
    }

    print("辅助功能授权: \(AXIsProcessTrusted() ? "✅" : "❌")   Secure Input: \(IsSecureEventInputEnabled() ? "开" : "关")")
    print(String(format: "%-18@ %-34@ %-14@ %-6@ %-5@ %-6@ %@",
                 "App" as NSString, "bundleId" as NSString, "role" as NSString,
                 "可编辑" as NSString, "网页" as NSString, "候选" as NSString, "备注" as NSString))
    for app in apps {
        let name = (app["name"] as? String) ?? "?"
        let bundle = (app["bundleId"] as? String) ?? ""
        let role = (app["role"] as? String) ?? (app["focused"] as? Bool == true ? "-" : "无焦点")
        let editable = (app["editable"] as? Bool) == true ? "是" : "否"
        let web = (app["web_editable"] as? Bool) == true ? "是" : "否"
        let candidates = (app["editable_candidates"] as? Int) ?? 0
        var note = (app["frontmost"] as? Bool) == true ? "前台" : ""
        if let descriptor = app["descriptor"] as? String, !descriptor.isEmpty {
            note += note.isEmpty ? descriptor : " · \(descriptor)"
        }
        print(String(format: "%-18@ %-34@ %-14@ %-6@ %-5@ %-6d %@",
                     name as NSString, bundle as NSString, role as NSString,
                     editable as NSString, web as NSString, candidates, note))
    }
    if !AXIsProcessTrusted() {
        print("\n提示：当前终端没有辅助功能权限，结果为不可信。授权终端或改用已授权的 VoiceRelay.app 复测。")
    }
}

func runInjection(_ options: Options) {
    guard let bundleId = options.injectBundle, !bundleId.isEmpty else {
        FileHandle.standardError.write(Data("--inject 需要一个 bundleId\n".utf8))
        exit(64)
    }
    guard AXIsProcessTrusted() else {
        FileHandle.standardError.write(Data("没有辅助功能权限：请在已授权的终端运行\n".utf8))
        exit(2)
    }
    if IsSecureEventInputEnabled() {
        print("Secure Input 已开启，注入会被拒绝（这是预期行为）")
        exit(3)
    }

    let controller = AppController()
    guard controller.switchApp(bundleId: bundleId).ok else {
        FileHandle.standardError.write(Data("无法把 \(bundleId) 置顶（未运行或不可激活）\n".utf8))
        exit(2)
    }
    Thread.sleep(forTimeInterval: 0.6)

    let started = Date()
    let injector = TextInjector(allowPasteFallback: options.allowPaste)
    let outcome = injector.inject(options.text)
    let elapsed = Int(Date().timeIntervalSince(started) * 1000)
    let front = NSWorkspace.shared.frontmostApplication
    let result: [String: Any] = [
        "bundleId": bundleId,
        "frontmost_bundleId": front?.bundleIdentifier ?? "",
        "ok": outcome.ok,
        "path": outcome.path.rawValue,
        "reason": outcome.reason ?? "",
        "verified": outcome.verified,
        "focus_stable": outcome.focusStable,
        "clipboard_restored": outcome.clipboardRestored.map { $0 ? "yes" : "no" } ?? "n/a",
        "inject_ms": elapsed,
        "text_length": options.text.count,
    ]
    if options.json {
        print(jsonString(result))
    } else {
        print("目标: \(bundleId)  前台: \(front?.bundleIdentifier ?? "-")")
        print("结果: \(outcome.ok ? "✅ 已注入" : "❌ 失败")  path=\(outcome.path.rawValue)  verified=\(outcome.verified)  focusStable=\(outcome.focusStable)  \(elapsed) ms")
        if let reason = outcome.reason, !reason.isEmpty { print("原因: \(reason)") }
        print("提示: 请手动确认目标输入框里是否出现「\(options.text)」且没有截断。")
    }
    exit(outcome.ok ? 0 : 1)
}

let options = parseOptions()
if options.injectBundle != nil {
    runInjection(options)
} else {
    scan(options)
}