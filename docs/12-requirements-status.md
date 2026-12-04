# 12 · 需求落实与验收状态

> 对照两份外部方案（《VoiceRelay 优化方向》与《全平台 UI 设计方案》）逐项标注状态与证据。
> 图例：✅ 代码完成且有自动化验证 ｜ 🧪 代码完成待真机/人工验收 ｜ ⏳ 外部条件或尚未开始。
> 「代码完成」不等于「已验收」：真机、辅助功能矩阵、公证签名仍按 docs/07 执行。

## 1. 优化方向（方案一 §1）

| # | 方向 | 状态 | 落实与证据 | 剩余 |
|---|---|---|---|---|
| 1 | 实时语音输入体验 | ✅ | 手机收音实时电平条 + 光晕；`LEVEL.partial` 可选实时预览（Mac 每秒用最近 20 s 重识别，D-18）；松手后最终识别覆盖；状态机 待机/收音/识别（AI 处理中）/待确认/已上屏/失败 | 未上流式模型（方案明确建议暂不替换 SenseVoice） |
| 2 | AI 文本后处理 | ✅ | `TextPipeline`：极速/智能场景/智能标点/AI 润色/正式/程序员/翻译/总结要点/润色+翻译（两步链）；OpenAI 兼容 Provider，Key 存钥匙串；未配置或失败回落原文；原文随 `RESULT.raw` 返回 | 真实模型质量需你在 Mac 设置里配置后主观评估 |
| 3 | 文本注入可靠性 | ✅🧪 | 注入事务（Secure Input → 前台 PID/焦点 → 可编辑 → 注入 → 回读 → 前台一致性）；`focus_changed`；粘贴恢复按 `changeCount` 保护用户剪贴板（D-16）；`vrmatrix` 只读诊断 + 单点注入；TextEdit 实测 AX/verified/165 ms、Chrome 实测 Unicode/verified/143 ms、VS Code 实测 Unicode/verified/174 ms、Xcode 实测 AX/verified/203 ms | 微信/飞书/Slack/Chrome/VS Code/Xcode/Notion 矩阵需人工执行（docs/07） |
| 4 | 手机端完整输入面板 | ✅ | 输入模式切换、确认后发送（编辑/取消/发送）、历史 100 条 + 一键重新输入、快捷短语、实时预览、电平反馈、撤销/回车等控制键 | 波形为电平条/光晕，非设计稿 5 条竖波形（视觉差异） |
| 5 | 传输层 | ✅ | Opus 40 ms（opus_flutter/opus_dart）+ PCM16 兜底；序号/时间戳/回放丢弃；5 s 心跳，15 s 无 pong 断开并停止录音；编码显示在状态条 | 发送队列长度未单独暴露（依赖 TCP/BLE 与心跳） |
| 6 | 多设备管理 | ✅ | 手机保存最近 10 台 Mac（切换/删除，最近使用默认）；Mac 同时接受多台手机、设备吊销；设备密钥在钥匙串；配对码一次性（D-15）；2026-12-05 修复手机 `mid` 未持久化导致重启/轮换后无法重连，模拟器实测重启免码重连 | 其他设备的在线状态不可见（只显示当前连接） |
| 7 | 屏幕共享可用性 | 🧪 | 一键暂停/继续、Secure Input 自动暂停、应用屏蔽、10 分钟自动停止、锁屏/休眠停止、`state.reason`、手机后台自动恢复、断线自动重试（2 次退避）、可选触控板（D-17）、菜单栏状态行；2026-12-05 模拟器实测认证/暂停/继续/停止通过，并修复屏幕通道 mid 不匹配导致的认证超时 | 预览画面需 macOS「屏幕录制」权限（本轮未授权，画面为黑）；真机延迟 P95/自适应码率待实测 |
| 8 | 分发与稳定性 | 🧪 | Android 快速设置磁贴、通知栏状态、前台服务与桌面小组件；模型下载校验 + 上一版回滚；诊断日志导出/清除；检查更新（打开发布页）；协议版本协商 | Apple 公证、Android 正式签名、iOS 真机需证书/设备（外部） |

## 2. 创新功能（方案一 §2）

| 功能 | 状态 | 说明 |
|---|---|---|
| 语音命令 | ✅ | 固定中文语法（切换/打开 App、下一个/上一个应用、下一个窗口、撤销、回车、删除 N 个字、全选）；未匹配不注入并提示重说 |
| 跨设备剪贴板 | ✅ | `CMD 0x11` 手机→Mac、`0x12` Mac→手机（读回上限 4000 字） |
| 语音输入历史 | ✅ | 本地 100 条，复制 / 重新输入 / 删除 / 清空 |
| App 场景感知 | ✅ | 「智能场景」按前台 Bundle ID 自动选 程序员/正式/润色 |
| 手机触控板 | ✅ | 默认关闭；开启后移动/点击/拖动/滚动，事件白名单 + 位移限幅 + 仅认证活动会话 |

## 3. 架构抽象（方案一 §3）

| 抽象 | 状态 | 实现 |
|---|---|---|
| ASREngine | ✅ | `ASREngine` 协议 + `SherpaSenseVoiceEngine` / `UnavailableASREngine` |
| TextProcessor / AIProvider | ✅ | `TextPipeline` + `AICompletionProvider` + `OpenAICompatibleProvider` |
| TextInjector | ✅ | `TextInjecting` 协议 + 注入事务；可被测试注入 Mock（D-20） |
| RelayTransport | ✅ | Flutter `RelayTransport`（TCP/BLE 同客户端） |
| CommandExecutor | ✅ | `AppController`（切 App/窗口/焦点/按键/剪贴板/语音命令） |
| ScreenSharingEngine | 🧪 | `ScreenSession` + `ScreenShareServer`（采集/信令/隐私/触控） |

## 4. 优先级路线（方案一 §4）

| 阶段 | 条目 | 状态 |
|---|---|---|
| V1.1 P0 | 注入矩阵 | 🧪 工具就绪（`vrmatrix`），真实 App 待人工 |
| V1.1 P0 | 剪贴板竞态 | ✅ `ClipboardRestorePolicy` |
| V1.1 P0 | 真实设备测试 | ⏳ 需硬件 |
| V1.1 P0 | BLE 验收 | ⏳ 需硬件 |
| V1.1 P0 | Opus | ✅ 手机编码 + Mac 解码 + PCM16 兜底 |
| V1.1 P0 | 密钥存储统一 | ✅ 钥匙串 + 迁移 |
| V1.1 P0 | iOS 真机 | ⏳ 需设备 |
| V1.5 P1 | 实时预览 | ✅（重识别方案，非流式） |
| V1.5 P1 | 编辑/确认 | ✅ |
| V1.5 P1 | 历史 | ✅ |
| V1.5 P1 | AI 润色 | ✅ |
| V1.5 P1 | 多语言 | ✅ 翻译模式（目标语言可设） |
| V1.5 P1 | 智能场景 | ✅ |
| V2.0 P2 | 语音命令 | ✅（固定语法） |
| V2.0 P2 | 场景感知 | ✅ |
| V2.0 P2 | 多设备 | ✅ |
| V2.0 P2 | 跨设备剪贴板 | ✅ |
| V2.0 P2 | AI 工作流 | ✅ 部分 | 总结要点、润色+翻译两步链、自定义场景映射；通用可视化编排未做 |
| V2.0 P2 | Windows 客户端 | ⏳ 不在本仓库范围 |
| V2.0 P2 | 签名/公证/自动更新 | 🧪 检查更新已做；签名公证为外部 |

## 5. 工程问题（方案一 §5）

| 项 | 状态 | 说明 |
|---|---|---|
| 文档与实现不一致 | ✅ | README/docs 02/03/06/07/10 已对齐 Opus、钥匙串、配对码轮换、注入事务；本文件作为状态基准 |
| 自动化测试覆盖真实场景 | ✅ 协议层 | TCP 回环 E2E：握手/音频/RESULT/确认注入/错误配对（E2ETests）；真实 AX/网络/睡眠需人工 |
| 端到端真实环境清单 | ⏳ | 见 docs/07 与 `vrmatrix` |

## 6. UI 方案（方案二）

| 设计项 | 状态 | 说明 |
|---|---|---|
| 品牌色与深色风格 | ✅ 部分 | 沿用既有主题（深色 + 品牌蓝紫），未整体重做视觉稿 |
| 手机 4 Tab（输入/历史/设备/设置） | ✅ | 已连接外壳改为底部 NavigationBar + IndexedStack；历史/设置复用原页面（嵌入式），新增设备页；widget 测试覆盖四页切换 | 视觉细节沿用现有主题，未逐像素对照设计稿 |
| 录音五态 | ✅ | 待机/收音/识别（AI 处理中）/待确认/已上屏/失败 |
| 识别结果确认 | ✅ | 编辑、原文对照、取消/发送 |
| 设备配对流程 | ✅ 基本 | 扫码/手填/发现/BLE；错误区分有限（未拆 5 种失败页） |
| 屏幕共享入口 | 🧪 | 预览卡 + 全屏查看；暂停/窗口/触控板/后台恢复 |
| Mac 菜单栏 | ✅ | 运行状态、AI 文本处理、屏幕共享、设备、最近上屏 |
| Mac 主窗口 Dashboard 七页 | ✅ | `NavigationSplitView` 七页：总览 / 设备 / 语音引擎 / AI 处理 / 历史记录 / 屏幕共享 / 设置（设置页内分段：通用/按键/权限/诊断/关于） | 未做逐像素视觉稿还原 |
| 设计 Token / 组件库 | ✅ 部分 | 单一来源 26 色 + 圆角/间距；Flutter `VRTokens`、SwiftUI `VRDesign`、校验脚本；`lib/ui` 无颜色字面量；`components.dart` 含原子（标题/白卡/空态/状态点/状态胶囊/设备卡）与业务件（历史条目、输入模式选择器、录音按钮、确认卡、电平条、快捷短语、最近输入卡），设备/历史/设置/状态条/首页/确认流程已替换；权限引导与模型状态卡仍内联 |
| Android 快速设置磁贴 | ✅ | 点按打开 App；通知栏状态（连接/收音/识别/待确认，点击回 App）、桌面小组件（静态入口）与前台服务（`connectedDevice` 保活，OEM 拒绝时降级普通通知）已完成；后台录音（麦克风 while-in-use）未启用 |

## 7. 人工验收清单

1. 先跑 `tools/acceptance/inject_matrix.sh`（自动 Chrome/TextEdit，VS Code 手动）；2026-12-05 复跑 Chrome `unicode/160 ms/ok`，TextEdit 由 App 实测 `ax/verified/140 ms`；剩余微信/飞书/Slack/Notion 需人工（微信/飞书先用草稿框）。
2. 安装 iOS 真机验证 Opus、确认模式、屏幕预览与触控板。
3. 安装 BlackHole 跑后端 B（S5）；开蓝牙跑 BLE（S4，10 分钟不积压）。
4. 屏幕共享真机：720p30 连续 10 分钟丢帧/延迟、锁屏与后台恢复、Secure Input 暂停；本机需先在系统设置授予「屏幕录制」。
5. 按 RELEASING.md 配置 Developer ID/公证与 Android 正式签名后再对外分发。

## 8. 本轮交付物（2026-12-05）

| 产物 | 路径 | 说明 |
|---|---|---|
| macOS 安装包 | `mac/build/VoiceRelay-1.1.0.dmg` | Intel / ad-hoc 签名 / UDZO，约 19.7 MB，SHA256 `f468b63cc99a343ad403dabde38a25686dd571faa32a3bf27f0ce5449e48d739` |
| Android 安装包 | `mobile/voicerelay/build/dist/VoiceRelay-1.1.0.apk` | 通用包 / debug 签名 / 106 MB，SHA256 `89f1ae024a8c9470134ea46556967de660ced422a861c3c8b7552d1146734a82` |
| 设计 Token 基准 | `shared/design-tokens.json` | `python3 tools/tokens/verify_tokens.py` 校验两端 |
| 注入矩阵工具/报告 | `tools/acceptance/inject_matrix.sh` → `docs/verification/inject-matrix-20261205-063557.md` | Chrome 自动；TextEdit 运行时跳过 |
| 模拟器验收包 | `docs/verification/ACCEPTANCE-2026-12-05.md` | 环境、逐项结果、修复、外部条件 |

验证命令（全部通过）：

```bash
python3 tools/tokens/verify_tokens.py
cd mac && swift test                      # 59 个（含 3 个 TCP 回环 E2E）
cd mobile/voicerelay && flutter analyze && flutter test   # 23 个
```

安装：Mac 拖入「应用程序」后按 INSTALL.md 授权；手机侧载 APK。两端版本号统一为 1.1.0。

## 9. 2026-12-05 模拟器 + Mac 端到端验收

详见 [ACCEPTANCE-2026-12-05](verification/ACCEPTANCE-2026-12-05.md)。已完成：配对/重启免码重连、Opus 与 PCM16 兜底、真实语音识别、TextEdit AX 注入、Chrome Unicode 注入、确认模式编辑发送、快捷短语、双向剪贴板、历史重发、Mac 撤销/回车/App 切换（含状态刷新）、屏幕共享认证与暂停/停止、前台服务与常驻通知。

本轮修复：手机 `mid` 持久化（重连失效）、屏幕通道 mid 复用（认证超时）、`⌘Tab` 后延迟推 STATE（状态滞后）、Opus 编码器重连复用（偶发 PCM16）。

仍需外部条件：macOS 屏幕录制权限（画面）、模拟器麦克风宿主授权、AI Key、BLE 硬件、微信/飞书等特定 App、iOS 与签名公证。
