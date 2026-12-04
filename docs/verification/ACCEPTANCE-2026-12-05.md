# VoiceRelay 端到端验收 · Android 模拟器 + Mac（2026-12-05）

> 环境：Intel Mac / macOS 13.7.8；Android Emulator `Medium_Phone_API_36.1`（Android 16 / API 36，x86_64，1080×2400）。
> 连接：`adb reverse tcp:8787 tcp:8787` + `tcp:8788`（模拟器内 `localhost` 指向 Mac）。
> 产物：App 1.1.0（Mac 安装版 Apple Development 签名；DMG ad-hoc），APK 1.1.0 release/debug 签名。
> 截图目录：`outputs/acceptance-1204/`（按执行顺序编号）。

## 1. 自动化结果

| 项 | 命令 | 结果 |
|---|---|---|
| 设计 Token | `python3 tools/tokens/verify_tokens.py` | `design tokens in sync` |
| Mac 单元 + 回环 E2E | `cd mac && swift test` | **59 通过 / 0 失败** |
| 手机静态检查 | `flutter analyze` | 无问题 |
| 手机测试 | `flutter test` | **23 通过**（新增稳定 mid 回归） |
| 注入矩阵自动子集 | `tools/acceptance/inject_matrix.sh` | Chrome `unicode/160 ms/ok`；TextEdit 因已运行跳过（本轮已由 App 实测）；报告 `docs/verification/inject-matrix-20261205-063557.md` |

## 2. 真实链路验收

| # | 项目 | 操作 | 结果 | 证据 |
|---|---|---|---|---|
| 1 | 配对 / 认证 | 手机输入 `10.0.2.2` 等价的 `localhost:8787` + 当前 6 位配对码 | 通过；配对后配对码立即轮换 | `03-connected.png`；日志 `hello → pairing_code_rotated → auth_ok` |
| 2 | 重启后免码重连 | 强制停止 App 后再开，点“已保存的 Mac → 连接” | 通过；同一 `mid`，无需重新输码 | 22:07:43 `auth_ok mid=flutter-661d…`；`12-reconnect-after-restart.png` |
| 3 | Opus 编码 | 连接后状态条 / 录音流 | `OPUS`；`stream_start codec=opus`，58 包；断开重连后仍为 OPUS | `11/36.png`；22:49 日志 |
| 4 | PCM16 兜底 | 编码器初始化失败时 | 自动回落 PCM16，链路仍可用（修复前复现 218 包 PCM16 成功注入） | 13:07 日志 |
| 5 | 识别质量（真实语音） | `vrphone --say "把第三段的标题改短一点，下面两行跟上节奏。"` | 逐字正确，21 字；`asr_ms=366` | `vrphone` 输出；TextEdit 内容 |
| 6 | 注入（AX） | 上述结果注入 TextEdit | `path=ax`、`verified=true`、`inject_ms=140` | 日志 `inject_done`；TextEdit 内容一致 |
| 7 | 模拟器录音链路 | 按住手机录音键（Mac 扬声器播报） | 音频 13.8 s / 346 包 → 识别出「周五下午2点。」并上屏；Opus 流 11.9 s 识别出片段 | 21:54 / 22:06 日志；`04-after-voice.png` |
| 8 | 确认模式 | 打开“确认后发送”→ 录音 → 编辑为 `confirm－test` → 发送 | 通过；`deliver_confirm` 后 `CMD 0x10` 注入 TextEdit | `14/15/16.png`；`inject_text len=12` |
| 9 | 快捷短语 | 点“收到，我看一下。” | 通过；原文注入 TextEdit（8 字） | `13-quick-phrase.png`；`inject_text len=8` |
| 10 | 跨设备剪贴板 | Mac→手机：`pbcopy` 后点“Mac 剪贴板 → 手机”；手机→Mac：改 Mac 剪贴板后点“手机剪贴板 → Mac” | 双向通过（手机剪贴板出现 `MACCLIP-061215`；Mac `pbpaste` 由 `CHANGED-9999` 变为 `MACCLIP-061215`） | `18/20.png`；`pbpaste` 前后值 |
| 11 | 历史记录 | 历史 Tab；对 `confirm－test` 点“重新输入到 Mac”/“复制” | 通过；重新注入 `inject_text len=12` | `28/29.png` |
| 12 | Mac 快捷控制 | 撤销、回车、上一个/下一个 App | 撤销移除已上屏文本；回车插入换行；切换 App 后手机“当前 App”同步为 Google Chrome / 文本编辑 | `24/25.png`；uiautomator 文本 |
| 13 | 屏幕共享 | 点“开启”→ 认证 → 暂停/继续 → 停止；把 TextEdit 窗口置于可见前台后再开 | 认证 `screen_auth_ok`；暂停/继续/停止通过；预览实时显示 macOS 菜单栏与 TextEdit 窗口内容（写入 `SCREEN SHARE LIVE 2026-12-05` 后手机端可见）；早期黑屏是捕获了不可见/无窗口的 App | `21/22/26/27/37/38.png`；screen 日志 |
| 14 | 前台服务 / 通知 | 连接后检查 | `RelayForegroundService isForeground=true`，`voicerelay_status` 常驻通知“已连接 … 按住手机说话…” | `dumpsys activity services` / `dumpsys notification`；`31-qs-panel.png` |
| 15 | 快捷设置磁贴 / 小组件 | 组件声明与系统登记 | `VoiceRelayTileService` 已声明（`BIND_QUICK_SETTINGS_TILE`）；`VoiceRelayWidgetProvider` 已注册 | `dumpsys package` / `dumpsys appwidget` |

## 3. 本轮发现并修复的问题

1. **已保存设备重启后无法重连**：手机端 `mid` 每次连接按时间戳重新生成，Mac 按 `mid` 存长期密钥 → 重启或配对码轮换后 `auth_failed`。
   修复：首次启动生成 `deviceMid` 并持久化，连接/蓝牙连接统一携带（`lib/state/app_state.dart`、`lib/protocol/client.dart`），新增回归测试。
2. **屏幕共享认证超时**：屏幕通道使用随机 `flutter-screen-<ts>` mid，Mac 找不到设备密钥 → 手机等待 `auth_ok` 超时。
   修复：屏幕通道复用 `deviceMid`（`lib/screen/screen_client.dart`、`lib/ui/screen_preview_card.dart`）。
3. **切换 App 后手机状态不刷新**：`⌘Tab` 异步完成，Mac 立即读取前台 App 仍是旧值。
   修复：`nextApp/previousApp` 后延迟 450 ms 再推 `STATE`（`mac/Sources/VoiceRelayCore/Server.swift`）。
4. **重连后偶发回落 PCM16**：`close()` 销毁 Opus 编码器，重连时重建偶发失败。
   修复：连接关闭只清空残留帧、保留编码器（`opus_encoder_ffi.dart`、`client.dart`），实测断开重连保持 OPUS。
5. **模拟器快捷设置残留旧磁贴项**：模拟器 `sysui_qs_tiles` 中仍是历史类名 `QuickTileService`（当前代码为 `VoiceRelayTileService`）。新装设备从磁贴编辑器添加即可；本模拟器未清理该系统项。

## 4. 需要外部条件 / 人工确认（本轮未完成项）

| 项 | 现象 | 需要的动作 |
|---|---|---|
| 模拟器麦克风收音质量 | 录音/编码/上传/识别链路成功，但 qemu 由 launchd 拉起、无麦克风 TCC，宿主麦克风多为静音；扬声器回声下仅部分识别 | 在模拟器窗口勾选“Virtual microphone uses host audio input”并授予麦克风，或改用真机；识别质量已用 `vrphone` 同协议验证 |
| AI 文本模式 | 未配置 OpenAI 兼容端点 → 按设计回落原文 | Mac 设置 › AI 处理填入 Base URL / Model / Key 后复测各模式 |
| BLE 通道 | 模拟器无蓝牙适配器 | 两台真机（不同厂商）按 `docs/07` S4 验收 |
| 微信 / 飞书 / Slack / Notion | 未安装/不安全自动注入 | 安装后打开草稿框，`swift run vrmatrix --inject <bundleId>` |
| iOS / 公证 / Android 正式签名 | 无设备/证书 | 见 `docs/RELEASING.md` |
| 小组件上屏 | Provider 已注册，未在桌面放置 | 长按桌面 → 小组件 → 语音遥控 |

## 5. 产物与哈希

| 产物 | 路径 | SHA256 |
|---|---|---|
| macOS 1.1.0（Intel，ad-hoc DMG） | `mac/build/VoiceRelay-1.1.0.dmg` | `f468b63cc99a343ad403dabde38a25686dd571faa32a3bf27f0ce5449e48d739` |
| Android 1.1.0（release，debug 签名） | `mobile/voicerelay/build/dist/VoiceRelay-1.1.0.apk` | `89f1ae024a8c9470134ea46556967de660ced422a861c3c8b7552d1146734a82` |
| 注入矩阵报告 | `docs/verification/inject-matrix-20261205-063557.md` | — |

## 6. 结论

- 模拟器 + Mac 已完成：配对/重连、Opus/PCM16、真实语音识别、AX/Unicode 注入、确认模式、快捷短语、双向剪贴板、历史重发、Mac 快捷控制、屏幕共享认证与暂停/停止、前台服务与通知、矩阵脚本与全部自动化测试。
- 修复了 4 个会影响日常使用的真实缺陷（重连、屏幕认证、状态刷新、Opus 回落）。
- 屏幕共享在“被捕获窗口可见”时画面实时可见（`38-screen-live-text.png`）；早期黑屏是选中了不可见窗口，不是录屏权限缺失。
- 其余未覆盖项均为硬件/凭据/特定 App 的外部条件（见 §4），模拟器上无法完成。
