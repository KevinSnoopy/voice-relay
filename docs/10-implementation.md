# 10 · 实现说明（v0.2）

> 本文件记录代码实际做了什么、跑出了什么、与文档哪里不同。
> 文档 01–09 仍是设计与验收准绳；本文件只描述当前实现。
> 对照外部方案的逐项落实状态见 [12-requirements-status.md](12-requirements-status.md)。

## 1. 已完成

### Mac 端（`mac/`）

| 模块 | 状态 | 说明 |
|---|---|---|
| 协议帧 | ✅ | `ver/type/seq/len`，增量解析，单帧上限 8192 |
| 认证 | ✅ | 6 位配对码 → HKDF-SHA256 → HMAC(challenge)；设备长期密钥存 macOS 钥匙串（`Keychain.load/save`，首次启动自动迁移旧 `paired-devices.json` 并删除文件）；配对成功后配对码自动轮换（一次性） |
| 传输 | ✅ | TCP `0.0.0.0:8787`，Bonjour `_voicerelay._tcp`，TXT 含 v/mid/port/name；BLE GATT 备用通道 |
| BLE | ✅ 代码 | `CBPeripheralManager` 广播服务，手机写入 → 回环 TCP → 现有协议栈；认证/识别/注入完全复用 |
| 音频 | ✅ | PCM16 + Opus 解码（libopus 静态链接）；16 kHz 单声道 |
| 识别 | ✅ | sherpa-onnx 2.0.3 + SenseVoice Small int8，整段识别，greedy，ITN |
| 文本处理 | ✅ 代码 | `TextPipeline`：raw → 智能场景（按前台 App 自动选程序员/正式/润色）→ 智能标点（本地规则）→ AI 润色/正式/程序员/翻译/总结/润色+翻译（OpenAI 兼容端点；智能场景支持自定义 Bundle ID 前缀映射，key 存钥匙串）；失败或未配置自动回落原文；注入在独立队列执行，不阻塞主线程 |
| 实时预览 | ✅ 代码 | 手机开启后 `STREAM_START.partial=true`；Mac 录音期间约每 1 s 用最近 20 s 音频跑一次整段识别，把临时文本随 `LEVEL.partial` 下发（未完成时为可选字段，旧客户端忽略） |
| 注入 | ✅ 代码 / ⚠️ 未授权验证 | AX 写入 → Unicode CGEvent → 剪贴板粘贴，Secure Input 拒绝；注入事务校验前台 App 未变化并回读确认；粘贴恢复先比对 `changeCount`，用户中途复制的新内容绝不被覆盖 |
| 后端 B | ✅ 代码 | CoreAudio HAL 输出到 BlackHole/SayAll 风格设备；后端切换、缺失时回落 A 并回 `0x50` |
| 控制 | ✅ | 指定 App、所有运行 App 直接枚举/unhide/activate/open-b 置顶、⌘`、激活光标、输入框切换、Enter/Shift+Enter、退格、全选、撤销、复制最近；切换后回传 STATE。语音命令模式：固定中文语法（切换/打开 App、应用/窗口切换、撤销、回车、删除 N 字、全选），未匹配不注入；跨设备剪贴板 `0x11/0x12`；触控板（默认关闭，Mac 设置开启后手机可移动/点击/拖动/滚动，事件白名单 + 位移限幅） |
| 菜单栏 App | ✅ | 弹窗、状态/电平/最近文本、设置（总览 + 通用/连接/语音/按键/权限/关于）、权限卡、二维码、配对设备吊销、系统级 App/窗口切换；屏幕共享隐私（暂停/Secure Input/屏蔽列表/自动停止）；模型版本回滚与诊断日志导出；今日上屏计数 |
| 屏幕共享 | ✅ 代码 / ⚠️ 待真机 | 采集/信令/缩略图已验证；本次补：一键暂停、Secure Input 自动暂停、应用屏蔽列表、10 分钟自动停止、锁屏/休眠停止、状态 reason 下发 |
| 悬浮电平窗 | ✅ 代码 | 140×44 非激活面板，跟随鼠标，收音淡入/松手 800 ms 淡出 |
| 开机自启 | ✅ 代码 | `SMAppService.mainApp`，仅 App Bundle 内有效 |
| 模型下载 | ✅ | 首次运行下载 SenseVoice int8（约 155 MB）；解压后校验 `model.int8.onnx` 体积与 `tokens.txt`；更新时把旧版本保留为 `.previous-<时间戳>`，设置里可回滚并重新加载 |
| 诊断导出 | ✅ | 设置 › 语音 › 诊断：把 `~/Library/Logs/VoiceRelay` 打成 ZIP 放到桌面并在 Finder 中打开；日志不含识别文本。同一区域提供「检查更新」：查询 GitHub Releases，较新版本时在浏览器打开发布页（不自动替换二进制） |
| 版本协商 | ✅ | `HELLO_ACK` 带 `v`；手机发现版本不一致立即中止并提示升级；缺省按 v1 兼容 |
| 首次引导 | ✅ 代码 | 首次启动打开 560×400 窗口；第 3 步必须真的收到音频才可完成 |
| 日志 | ✅ | `~/Library/Logs/VoiceRelay/*.log`，JSONL，保留 3 天，不记文本内容；记录启动/退出与未捕获异常（`uncaught_exception`），随「导出诊断日志」打包 |
| 命令行 | ✅ | `voicerelayd` 守护进程；`vrphone` 手机模拟端；`--devices` 列出音频设备 |
| 应用图标 | ✅ | `mac/Resources/AppIcon.icns`（16→1024 共 10 档）；`build-app.sh` 拷进 `Contents/Resources/`，`Info.plist` 写 `CFBundleIconFile=AppIcon` |

### 手机端（`mobile/voicerelay/`）

| 模块 | 状态 | 说明 |
|---|---|---|
| 协议 | ✅ 源码 | 帧、HKDF/HMAC、握手、音频、指令，和 Swift 端逐字节一致 |
| 传输抽象 | ✅ 源码 | `RelayTransport`，TCP 与 BLE 共用同一客户端 |
| TCP | ✅ 源码 | 手填 IP/端口/配对码 |
| BLE | ✅ 源码 | `flutter_blue_plus` 扫描、连接、订阅通知、分片写入 |
| 发现 | ✅ 源码 | `multicast_dns` 扫描 `_voicerelay._tcp`；二维码扫描（`mobile_scanner`） |
| 录音 | ✅ 源码 | `record` 插件，PCM16/16 kHz/单声道；优先用 `opus_flutter` + `opus_dart` 在手机上编码 40 ms Opus 包（约 16–30 kbps），编码器不可用时自动回落 PCM16，状态栏显示当前编码 |
| 界面 | ✅ 源码 | 已连接外壳：底部 4 Tab（输入/历史/设备/设置）；输入（按住说话/电平/实时预览/最近文本/失败原因/输入模式/确认后发送/快捷短语/可折叠 Mac 快捷控制）、识别结果确认卡、历史（复制/重新输入）、设备（当前 + 已保存的 Mac）、设置（连接/识别/文本处理/隐私/剪贴板）、屏幕预览（暂停/触控板/窗口切换/后台恢复）、Android 快速设置磁贴、通知栏状态（连接/收音/识别/待确认）、桌面小组件（静态入口） |
| 编译验证 | ✅ | `flutter analyze` 无问题；23 个协议/心跳/确认模式/预览/设备列表/版本协商/四 Tab/通知通道 + 稳定 mid 测试通过；Android debug APK 构建成功；真机/iOS 未验 |
| 应用图标 | ✅ | 母版 `tools/icons/render_icon.swift`（Swift + CoreGraphics 矢量绘制）；Android 旧版 PNG（48→192）+ API 26 自适应图标（前景 108→432 + 渐变背景）；iOS `AppIcon.appiconset` 15 档（20→1024），actool 编译通过 |

## 2. 怎么跑

```bash
cd mac
./scripts/install-app.sh
```

安装到 `/Applications/VoiceRelay.app`，优先用本机 Apple Development 证书签名。
**不要直接运行 `build/VoiceRelay.app`**：TCC 按“副本 + 签名”记权限，构建目录副本和 Applications 副本会被当成两个 App。
首次安装或换签名后，执行一次 `tccutil reset Accessibility com.voicerelay.app`，再到「系统设置 › 隐私与安全性 › 辅助功能」勾选 VoiceRelay，并重启 App。
默认只走 AX/Unicode 直接写入光标；不做静默剪贴板降级。需要兼容只支持粘贴的 App 时，在设置 › 语音里手动打开「兼容模式：允许自动粘贴」。

- 蓝牙备用通道：设置 › 连接 › 启用蓝牙备用通道（首次会请求蓝牙权限）。
- 注入矩阵诊断：`swift run vrmatrix`；显式单点注入 `swift run vrmatrix --inject com.apple.TextEdit --text "测试 123"`。
- 后端 B：先安装 BlackHole 2ch 或 SayAll 风格虚拟声卡，设置 › 语音 › 识别后端选 B。
- 音频设备检查：`cd mac && swift run voicerelayd --devices`。

无界面联调：

```bash
cd mac
swift build
./.build/debug/voicerelayd --pairing-code 123456
# 另一个终端
./.build/debug/vrphone --code 123456 --say "把第三段的标题改短一点，下面两行跟上节奏。"
```

单元测试：

```bash
cd mac && swift test
```

### 授权后仍提示未授权？

macOS 的辅助功能权限按 **App 副本路径 + 代码签名** 记录，不是按 Bundle ID 全局生效：

- 从 `mac/build/VoiceRelay.app` 运行、又从 `/Applications` 授权，会被当成两个 App；
- ad-hoc 签名（`codesign -s -`）每次重建 CDHash 都会变，旧授权立即失效；
- `tccutil reset Accessibility com.voicerelay.app` 会清掉该 Bundle ID 的所有旧记录，需要重新勾选。

现在的 `scripts/install-app.sh` 会优先用本机 Apple Development 证书签名并安装到 `/Applications/VoiceRelay.app`；之后重建只要证书/Bundle ID 不变，授权可以延续。**始终运行 `/Applications` 这一份，不要再打开 `build/` 里的副本。**

## 3. 实测（2026-11-26，本机 Intel / macOS 13.7.8）

S1 关注项：

| 项 | 结果 |
|---|---|
| 模型 | SenseVoice Small int8，239 MB，冷加载约 2 s |
| 8 s 以内音频推理 | 279–313 ms（5.3 s 音频），RTF ≈ 0.05–0.06 |
| 端到端（松手 → RESULT） | 282–377 ms（不含人工授权/注入耗时） |
| 中文结果 | 「把第三段的标题改短一点，下面两行跟上节奏。」「周五下午两点前把方案发我，有问题随时找我。」均逐字正确 |
| 单元测试 | Mac 59 个通过（含 3 个 TCP 回环端到端：HELLO→AUTH→AUDIO→RESULT、确认模式 + `CMD 0x10` 注入、错误配对码拒绝）；其余覆盖帧、认证、PCM、指令、剪贴板策略、文本管线、场景路由、语音命令、配对轮换、模型校验、屏幕隐私与触控策略、版本比较、IME 未确认语义。Flutter 23 个协议/心跳/确认模式/实时预览/设备列表/版本协商/四 Tab/通知通道 + 稳定 mid 测试通过 |
| 注入 | 默认只走 AX/Unicode 直接写入；成功必须回读确认，失败显示「未送达」且不静默复制。当前辅助功能已授权，S3 矩阵仍未完成 |
| 注入矩阵工具 | `vrmatrix` 只读诊断可用；单点实测：TextEdit `path=ax`、`verified=true`、165 ms（2026-11-30）；Chrome（隔离 profile，`data:` 页面文本框）`path=unicode`、`verified=true`、`focusStable=true`、143 ms；VS Code（隔离 user-data-dir，临时文件编辑器）`path=unicode`、`verified=true`、174 ms；Xcode（临时 .swift 文件，测后退出）`path=ax`、`verified=true`、203 ms（均为 2026-12-02，Electron 需 AX 手动开启 + 约 1.2 s 建树）。其余 App 见文档矩阵。自动化子集：`tools/acceptance/inject_matrix.sh`（Chrome+TextEdit 自动，VS Code 手动），报告在 `docs/verification/` |
| 发布打包 | ✅ 2026-11-30 本机 `package-dmg.sh` 生成 `VoiceRelay-1.1.0.dmg`（Intel、ad-hoc 签名、19 MB，SHA256 `66a2a064…5bcf2969`）；Android release APK 同步构建成功（SHA256 `3f9636a2…403e03a3`） |
| BLE / 后端 B / 悬浮窗 / 开机自启 | 代码完成；B 停流只报「已发送·未确认」；未做硬件/驱动验收（S4/S5） |

2026-11-26 状态复核：SenseVoice int8 模型文件存在（约 228 MB），当前运行实例也已加载；重启后可重新加载。Android 模拟器已验证权限、mDNS、认证、STATE、收音、失败保留文本、快速点按不卡死，以及指定 App 置顶后 STATE 同步；隔离 daemon 无辅助功能权限时，⌘Tab 会明确拒绝。关闭模拟器 Wi-Fi 未切断既有 TCP，因此不作为断网结论。

## 4. 与文档的差异

| # | 差异 | 原因 / 影响 |
|---|---|---|
| 1 | 手机默认走 **Opus**，不可用时回落 **PCM16** | 手机用 `opus_flutter` + `opus_dart` 编码 16 kHz 单声道 40 ms 包（Opus 默认码率约 16–30 kbps）；插件加载失败时仍按 PCM16（约 256 kbps）发送。Mac 端两种都解码，`STREAM_START.codec` 决定路径 |
| 2 | 控制指令新增 `0x09` 全选、`0x0A` 撤销 | `docs/02` 的 CMD 表只到 `0x08`，但 `docs/03` 控制面板要求 ⌘A/⌘Z；实现按 UI 需求扩展并在两端同步 |
| 3 | Mac 接收缓冲保留整段（上限 60 s），不是 2 s | `docs/02` §7 的 2 s 适用于抖动缓冲；V1 是整段识别，若只留 2 s 会把一句话截断。超过 60 s 才丢最旧并回 `0x21` |
| 4 | BLE 用“GATT → 回环 TCP”桥接，而不是在 BLE 层重写会话 | 认证、ASR、注入完全复用；BLE 只当字节管道。手机仍走完整 HELLO/AUTH，链路语义不变 |
| 4.1 | 默认关闭自动粘贴，失败不静默复制 | 按“文字直接进光标”的产品要求；粘贴改为设置里的兼容模式，默认关闭 |
| 4.2 | 错误帧发送后延迟 250 ms 断连 | TCP 取消会丢弃排队中的 ERROR；`flushClose` 让认证失败等错误码可靠送达手机 |
| 5 | 后端 B 未自动按输入法语音键，且无法确认上屏 | 不同输入法键位不同；当前只写虚拟声卡并切换后端，返回 `ok=false / reason=ime_unconfirmed / path=ime`，手机显示「已发送到输入法」 |
| 6 | 配对码同时用作二维码 `tok`，首次配对成功后自动轮换 | `docs/02` 的 `tok` 是一次性随机串；实现上二维码里直接带 6 位配对码，`exp` 120 s，且每次成功配对新设备后 Mac 立即换码，旧二维码/旧码不再能配对（已配对设备密钥不受影响） |
| 7 | 手机只实现功能版界面，不是 13 画板逐像素 | 核心流程完整；M-08/M-09 以主屏模式选择与确认卡呈现，M-12 排查页尚未单独成页 |
| 8 | 文本处理模式由手机随 `STREAM_STOP` 下发，Mac 设置里只存默认值与 AI 端点 | AI 供应商配置（baseURL/model/key）属于 Mac 端隐私设置；手机不存任何 API Key，只发模式名。AI 未配置或失败时一律回落原文并在日志注明 `ai_not_configured` / `ai_failed` |
| 9 | 确认模式先回 `RESULT(path=confirm)`，再由 `CMD 0x10` 注入 | 手机可编辑后发回任意文本；Mac 端对 `text` 只做 trim 和空值拒绝。该指令走与语音相同的注入事务 |

## 5. 目录

```
mac/
  Package.swift
  Sources/
    VoiceRelayCore/    协议、认证、TCP、Bonjour、BLE、ASR、注入、虚拟声卡、控制、日志
    VoiceRelayApp/     菜单栏 App（SwiftUI）、悬浮窗、引导、开机自启
    voicerelayd/       无界面守护进程
    vrphone/           手机模拟端（完整协议）
    vrmatrix/          注入兼容性矩阵（只读诊断 + 显式单点注入）
  Tests/               协议/认证/PCM/指令/BLE/设备枚举测试
  vendor/              sherpa-onnx 2.0.3 osx-x64 + libopus 静态库
mobile/voicerelay/     Flutter 手机端源码（Android 平台目录已生成，iOS 未验证）
tools/icons/            应用图标：render_icon.swift（矢量母版）+ build_icons.sh（各平台产物）
```

## 6. 下一步（按优先级）

1. 在系统设置里给 VoiceRelay 辅助功能权限，跑 `docs/07` 的 S3 注入矩阵。
2. 在目标真机上安装当前 debug APK，验证 iOS/Android 权限、BLE、后台保活与真实录音；模拟器 QEMU 曾在收音时崩溃，不能替代真机结论。
3. 补手机端 M-08/M-09/M-12 独立页面；iOS 真机验证 Opus 编码与确认模式。
4. 在 Mac 设置里配置 OpenAI 兼容端点，验证各 AI 模式的质量与回落路径。
5. 安装 BlackHole 2ch，跑 S5；开蓝牙跑 S4，确认 10 分钟不积压。
6. S2 公司网络按文档验证 Bonjour / 单播 / BLE 三项。

## 7. 2026-12-05 模拟器 + Mac 端到端验收

完整记录见 [ACCEPTANCE-2026-12-05](verification/ACCEPTANCE-2026-12-05.md)。环境：Android Emulator API 36.1（x86_64）+ Intel Mac，`adb reverse` 映射 8787/8788。

实测通过：配对（配对码一次性轮换）、重启后免码重连、Opus 音频 58 包与 PCM16 兜底、`vrphone` 真实语音逐字识别（21 字 / ASR 366 ms）、TextEdit AX 注入（verified / 140 ms）、确认模式编辑后 `CMD 0x10`、快捷短语、双向剪贴板、历史重发、撤销/回车/上下 App 切换（状态同步）、屏幕共享认证与暂停/停止、前台服务与常驻通知、Chrome Unicode 注入（160 ms）。

本轮修复的真实缺陷：

| 现象 | 根因 | 修复 |
|---|---|---|
| App 重启或配对码轮换后“已保存的 Mac”连不上（`auth_failed`） | 手机 `mid` 每次连接按时间戳重生，Mac 按 mid 查长期密钥失败 | `AppState` 持久化 `deviceMid`，`VoiceRelayClient.connect/connectWith` 接收并复用 |
| 屏幕共享认证超时（手机等 `auth_ok` 8 s） | 屏幕通道用随机 `flutter-screen-<ts>` mid，Mac 查不到设备密钥 | `ScreenClient` 复用 `deviceMid`，预览卡透传 |
| 切换 App 后手机“当前 App”仍显示旧应用 | `⌘Tab` 异步完成，Mac 立即读取前台 | `nextApp/previousApp` 延迟 450 ms 推 `STATE` |
| 重连后偶发回落 PCM16 | `close()` 销毁 Opus 编码器，重连重建偶发失败 | 关闭时仅 `reset()` 清帧、保留编码器 |

未完成（外部条件）：屏幕录制 TCC（画面黑底）、模拟器麦克风宿主授权（收音多为静音，识别质量用 `vrphone` 同协议验证）、AI Key、BLE 硬件、微信/飞书等特定 App、iOS 与签名公证。
