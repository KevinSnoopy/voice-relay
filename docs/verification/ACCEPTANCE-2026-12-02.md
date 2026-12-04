# VoiceRelay 验收包 · 2026-12-02

> 已被 [ACCEPTANCE-2026-12-05](ACCEPTANCE-2026-12-05.md)（Android 模拟器 + Mac 端到端）补充；本文件的哈希与测试数为当时快照。

> 本文是按当天代码与产物整理的可复核清单；逐项需求状态见 [docs/12](../12-requirements-status.md)。
> 图例：✅ 已自动/实测 ｜ ⏳ 需你的硬件或凭据。

## 1. 自动化验证（本机，全部通过）

| 项 | 命令 | 结果 |
|---|---|---|
| 设计 Token 一致性 | `python3 tools/tokens/verify_tokens.py` | `design tokens in sync` |
| Mac 单元 + E2E | `cd mac && swift test` | **59 个全过**（含 3 个 TCP 回环 E2E） |
| 手机静态检查 | `cd mobile/voicerelay && flutter analyze` | 无问题 |
| 手机测试 | `flutter test` | **22 个全过** |

## 2. 安装产物

| 平台 | 路径 | SHA256 |
|---|---|---|
| macOS（Intel，ad-hoc 签名，19 MB） | `mac/build/VoiceRelay-1.1.0.dmg` | `66a2a064cc1677c16c84ef2f71bf1d93871ac1c33405bc30428dff3a5bcf2969` |
| Android（debug 签名，101 MB） | `mobile/voicerelay/build/dist/VoiceRelay-1.1.0.apk` | `3f9636a29226c8265084fba4ed08900e323bde2e5a116b57fb2d680c403e03a3` |

安装：DMG 拖入「应用程序」后按 INSTALL.md 授权；APK 侧载。两者版本号仍为 1.0.0，内容为 12-02 当日全部改动。

## 3. 注入矩阵

自动化脚本：`tools/acceptance/inject_matrix.sh`（隔离 Chrome 与 TextEdit，自动生成 `docs/verification/inject-matrix-*.md`；VS Code 默认 manual，`--with-vscode` 可尝试）。

| App | 路径 | 耗时 | 证据 |
|---|---|---|---|
| TextEdit | ax | 165 / 150 ms | 自动脚本 + 手动单点 |
| Chrome（隔离 profile，data: 文本框） | unicode | 143 / 118 ms | 自动脚本 |
| VS Code（隔离 user-data-dir，临时文件） | unicode | 174 ms | 手动单点（Electron 需 AX 开启 + 约 1.2 s 建树） |
| Xcode（临时 .swift，测后退出） | ax | 203 ms | 手动单点 |
| 微信 | ⏳ | — | 打开草稿框后：`swift run vrmatrix --inject com.tencent.xinWeChat` |
| 飞书 | ⏳ | — | 登录后打开草稿：`swift run vrmatrix --inject com.electron.lark` |
| Slack | ⏳ | — | 打开任一消息草稿：`swift run vrmatrix --inject com.tinyspeck.slackmacgap` |
| Notion | ⏳ | — | 打开页面编辑器：`swift run vrmatrix --inject notion.id` |

注意：辅助功能权限按「运行进程」判定；vrmatrix 在终端运行使用终端的 TCC 授权，App 自身表现以 `/Applications/VoiceRelay.app` 为准。

## 4. 需你的硬件/凭据（无法在本机完成）

| 项 | 步骤 |
|---|---|
| iOS 真机 | Xcode 选 Team 构建，验证 Opus、确认模式、屏幕预览、触控板、通知（无通知，iOS 仅状态条） |
| BLE 验收 | 至少两台不同厂商 Android：关 Wi-Fi 走 BLE，10 分钟不积压；`docs/07` S4 |
| 屏幕共享真机 | 720p30 连续 10 分钟：延迟 P95、锁屏/后台恢复、Secure Input 暂停、触控板 |
| 后端 B | 安装 BlackHole 2ch，按 `docs/07` S5 验证输入法能否收音 |
| Apple 公证 | Developer ID 证书 + `CODESIGN_IDENTITY` + notarytool，见 `docs/RELEASING.md` |
| Android 正式签名 | 自有 keystore，替换 debug 签名，见 `docs/RELEASING.md` |

## 5. 仍未实现的长期项（文档明确标注为长期/V2）

- Windows/Linux 客户端（协议与 Core 可复用，UI 需新写）。
- 更复杂的 AI 工作流编排（目前已有总结、润色+翻译两步链、场景映射）。
- 逐像素视觉还原与组件级 Token 全面替换（当前颜色已全部 Token 化，布局仍逐页实现）。
- Android 后台麦克风（当前前台服务只保活连接/通知，麦克风仍「仅前台使用」）。

## 6. 复核入口

- 需求矩阵：[docs/12](../12-requirements-status.md)
- 注入矩阵方式：[docs/07](../07-validation-plan.md)
- 架构/协议：[docs/01](../01-architecture.md)、[docs/02](../02-protocol.md)
- 实现与差异：[docs/10](../10-implementation.md)