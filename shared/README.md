# shared · 设计 Token

`design-tokens.json` 是手机（Flutter）与 Mac（SwiftUI）共用的唯一色彩/圆角/间距/字号来源。

| 消费方 | 文件 |
|---|---|
| Flutter | `mobile/voicerelay/lib/ui/tokens.dart`（`VRTokens`，`theme.dart` 的 `vr*` 常量引用它） |
| SwiftUI | `mac/Sources/VoiceRelayApp/DesignTokens.swift`（`VRDesign`，`Views.swift` 的 `accent` 引用它） |

## 校验

```bash
python3 tools/tokens/verify_tokens.py
# design tokens in sync: json <-> dart <-> swift
```

脚本逐项比对 JSON 与两端 Token：颜色（Dart 允许带 FF 的 alpha 前缀）、圆角（panel/card/sheet）、间距（sm/md/lg）。任何一端改色或改数值而忘记同步，会以非零退出码指出具体键。

当前覆盖 26 个颜色，包括屏幕共享深色覆盖层（screenPanel/Surface/Border/Rail/Text…）与浅色卡片的语义色（danger/amber/emerald/recordLight/recordDeep/warningText/warningLabel/successText）。`lib/ui` 内已无散落的 `Color(0xFF…)` 字面量。

## 约定

- 品牌色沿用现网 `#2563EB`（设计稿曾提议蓝紫 `#7775F8`，未采纳；更换需同时改 JSON、两端 Token 与截图）。
- Mac 的强调色是 `macAccent #0A6BFF`，与手机品牌色略有差异，历史原因保留。
- 组件仍需逐步替换硬编码值到 Token；`lib/ui` 已完成颜色替换（含屏幕共享深色层与语义色），导航栏主题也已 Token 化，剩余是版式与间距的细粒度对齐。