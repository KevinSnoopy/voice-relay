# Changelog

本项目从 v1.0.0 开始对外开源。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循语义化版本。

## [Unreleased] - 2026-12-05

### Changed

- 屏幕共享全屏观看页重做为横屏 + 悬浮可拖动操作按钮：进入全屏强制横屏、退出恢复竖屏（手机端方向契约统一在 `main.dart` 声明）；顶栏拆成左上信息片与右上动作组两角浮动，暂停/反馈/焦点状态合并为顶栏正下方一行的状态胶囊；麦克风主按钮与焦点控制胶囊改为可拖动的悬浮控件，释放时吸附最近边缘并始终裁剪在安全区内（录音中锁定麦克风，上滑取消与拖动互斥）；顶栏动作收敛为单一动作表，宽屏图标与窄屏菜单同源。

### Fixed

- 手机保存的 Mac 在 App 重启或配对码轮换后无法重连：`mid` 改为首次启动生成并持久化，连接与蓝牙连接统一复用；新增稳定 mid 回归测试（Flutter 23 个）。
- 屏幕共享认证超时：屏幕通道复用设备 `mid`，Mac 能命中长期密钥，认证/暂停/继续/停止在模拟器实测通过。
- 手机「上一个/下一个 App」后「当前 App」不刷新：Mac 在 `⌘Tab` 落定后延迟 450 ms 再推 `STATE`。
- 重连后偶发回落 PCM16：关闭连接只清空 Opus 残留帧、保留编码器，断开重连实测保持 OPUS。

### Added

- 屏幕共享全屏页新增「触控」开关：开启后点画面即把光标移到 Mac 对应位置并点击，拖动只移动光标，长按为按住不放；依赖 Mac 端「允许手机控制鼠标」，Mac 未开启时不进入该模式。坐标由 Mac 端按 `SCContentFilter.contentRect` 还原（手机发视频归一化坐标）。
- `docs/verification/ACCEPTANCE-2026-12-05.md`：Android 模拟器 + Mac 端到端验收记录（逐项证据、修复、外部条件、产物哈希）。

## [1.1.0] - 2026-12-02

### Changed

- 手机主屏布局精简（APK 已重新打包）：未连接时隐藏屏幕预览与快捷控制；快捷控制默认只显示「上一个/下一个 App、回车发送、撤销」4 个高频键，点「全部控制」再展开其余 8 个；「最近输入」从主屏移除，统一到历史 Tab。

### Fixed

- 底部 Tab 与页面职责去重：输入页移除设置齿轮；设置页不再显示当前/已保存设备、断开入口与历史入口（归属「设备」「历史」Tab）。


### Added

- `vrmatrix` 新增 `--enable-ax`：诊断前请求 Electron/Chromium 开启辅助功能树（约 1.2 s/应用），让 Slack/飞书/VS Code 的角色与候选元素可见。
- Mac「设置 › 诊断」新增「清除诊断日志」：一键删除本机 JSONL 日志（不含识别文本），与手机隐私区对应。
- 手机设置新增「隐私」区：保存识别历史开关、清理 30 天前记录、清空全部历史；说明 AI/屏幕共享开关在 Mac 端、音频不出局域网。
- 注入矩阵自动化：`tools/acceptance/inject_matrix.sh` 用隔离 profile 自动跑 Chrome 与 TextEdit 并生成 `docs/verification/` 报告；Unicode 路径在 AXFocused 无效时点击目标框中心再输入（修复 Monaco/Electron 隐藏输入框）。
- 注入兼容性：对 Electron/Chromium 应用按需开启 `AXManualAccessibility` 并轮询等待 AX 树（≤2.5 s）；实测 VS Code Unicode/verified/174 ms、Chrome 143 ms。
- Mac「语音引擎」新增「校验模型文件」：按体积阈值检查 model.int8.onnx 与 tokens.txt，并显示当前生效的模型目录。
- 智能场景支持自定义映射：Mac「AI 处理 › 场景自动化」可按 Bundle ID 前缀指定处理模式，覆盖内置默认匹配。
- 确认卡显示所用处理模式芯片；翻译语言新增 English / 日本語 / 한국어 快捷选择。
- AI 文本处理新增「润色+翻译」两步链式模式（先润色口语，再翻译为目标语言），失败回落原文。
- AI 文本处理新增「总结要点」模式：把口述整理为 3–5 条要点（AI 工作流的第一个明确形态）。
- Apple Silicon 原生（arm64）macOS 构建：`package-dmg.sh` 在 arm64 主机上产出 `VoiceRelay-1.0.0-macos-arm64.dmg`，不再依赖 Rosetta。
- `fetch-deps.sh` 同时下载 x64 与 arm64 的 sherpa-onnx 运行时。
- AI 文本处理管线：极速输入 / 智能场景（按前台 App 自动选择）/ 智能标点（本地规则）/ AI 润色 / 正式表达 / 程序员模式 / 翻译；任意 OpenAI 兼容端点，Key 存 macOS 钥匙串，未配置或失败时自动回落原文。
- 手机端输入模式选择与「确认后发送」：识别结果先在手机上编辑确认，再通过 `CMD 0x10` 注入；历史记录支持一键重新输入。
- 手机端 Opus 编码：`opus_flutter` + `opus_dart`，16 kHz 单声道 40 ms 包；编码器不可用时自动回落 PCM16，状态栏显示当前编码。
- 实时识别预览（可选）：录音时 Mac 约每秒用最近 20 s 音频重跑一次识别，临时文本随 `LEVEL.partial` 显示在手机上；`STREAM_START.partial` 与 `LEVEL.partial` 均为可选字段，旧客户端自动忽略。
- 快捷短语：手机设置里维护常用短语，主屏一键通过 `CMD 0x10` 注入 Mac 光标。
- 语音命令模式：固定中文语法（切换/打开 App、下一个/上一个应用、下一个窗口、撤销、回车、删除 N 个字、全选）；未匹配时不注入原文，手机提示重说。
- 跨设备剪贴板：`CMD 0x11` 手机 → Mac、`CMD 0x12` Mac → 手机，沿用同一认证与指令通道。
- 手机多 Mac 管理：保存最近 10 台（名称/IP:端口/配对码），一键切换或删除，最近连接自动作为默认设备。
- `vrmatrix` 注入兼容性工具：默认只读诊断（AX role/可编辑/网页/候选/Secure Input），`--inject <bundleId>` 才执行单点真实注入并回读校验。
- 屏幕共享隐私：手机一键暂停/继续；Secure Input（密码框）自动暂停并自动恢复；应用屏蔽列表；默认 10 分钟自动停止；锁屏/休眠立即停止；状态带 `reason`；ICE/连接失败自动重试两次（2 s、4 s 退避）。
- 触控板（默认关闭）：Mac 设置开启后，手机可在共享画面里移动/点击/拖动/滚动；事件白名单、位移限幅、每秒 200 次限流、仅限已认证的活动会话。
- 手机回到前台时自动重建已断开的屏幕预览会话；Mac 菜单栏新增屏幕共享状态行。
- 模型管理：下载后校验 `model.int8.onnx` 体积与 `tokens.txt`；更新保留上一版为 `.previous-<时间戳>`，可在设置里回滚并重新加载。
- 诊断与版本：设置里一键导出近 3 天日志 ZIP（不含文本）并检查 GitHub Releases 更新（打开发布页，不自动替换二进制）；`HELLO_ACK` 携带协议版本，手机端发现不兼容立即提示升级；Mac 端记录启动/退出与未捕获异常事件。
- 端到端测试：TCP 回环覆盖完整链路（HELLO→AUTH→AUDIO→RESULT、确认模式 + `CMD 0x10`、错误配对码拒绝）；顺带修复认证错误帧在断连前未能送达的问题（`flushClose`）。
- Android 快速设置磁贴：在通知栏快捷面板一键打开语音遥控主屏（原生 `TileService`）。
- 手机已连接界面改为底部 4 Tab（输入 / 历史 / 设备 / 设置），历史与设置复用原页面（嵌入式），新增设备页（当前 Mac + 已保存的 Mac + 添加入口）；widget 测试覆盖四页切换。
- Mac 设置窗口新增「总览」页：最近识别耗时、今日成功上屏次数（按天持久化）、已配对设备、运行状态（设备/ASR/AI/屏幕/辅助功能）与最近 5 条活动。
- 设计 Token 单一来源：`shared/design-tokens.json` + Flutter `VRTokens` + SwiftUI `VRDesign`，`tools/tokens/verify_tokens.py` 校验漂移（校验时修正了 warning 色值笔误）；Token 扩展到 26 色，手机 `lib/ui` 的颜色字面量全部替换，导航栏主题改用 Token；共享组件库新增原子（标题/白卡/空态/状态点/状态胶囊/设备卡）与业务件（历史条目、输入模式选择器、录音按钮、确认卡、电平条、快捷短语），设备、历史、设置、状态条、首页与确认流程已改用组件；修复录音按钮动画控制器惰性初始化导致的 TickerMode 异常，以及全宽 FilledButton 主题放进 Row 时「无限宽度」崩溃（确认卡发送按钮与历史清空对话框）。
- Mac 设置窗口改为左侧七页导航（NavigationSplitView）：总览 / 设备 / 语音引擎 / AI 处理 / 历史记录 / 屏幕共享 / 设置（通用·按键·权限·诊断·关于）。
- Android 通知栏状态：常驻低优先级通知随连接/收音/识别/待确认更新，点击回到 App；首次连接请求通知权限（Android 13+）。连接期间由 `connectedDevice` 前台服务持有并在后台尽量保活，OEM 拒绝时自动降级为普通通知；后台麦克风未启用。
- Android 桌面小组件：深色圆角卡点击打开语音主屏（静态入口，不直接开始录音）。
- 注入事务：注入前后校验前台 App 未变化、回读确认文本落位；粘贴兜底按 `changeCount` 决定是否恢复剪贴板，用户中途复制的新内容绝不被覆盖。
- Mac 设备长期密钥改用 macOS 钥匙串（自动迁移旧 `paired-devices.json` 并删除），配对码在首次成功配对后自动轮换（一次性）。

### Changed

- `STREAM_STOP` 支持可选 `mode` / `lang` / `inject` 字段；`RESULT` 增加 `raw` 与 `mode`；新增 `CMD 0x10` 注入指定文本。
- 识别结果等待超时从 5 秒延长到 25 秒，为 AI 文本处理与注入回读留出时间。
- 文字注入移到独立队列执行，不再阻塞主线程。
- 文档与实现对齐：README、`docs/02`、`docs/10` 更新 Opus、钥匙串、配对码轮换与注入事务的实际行为。

### Changed

- 屏幕共享在 arm64 构建上改用 LiveKit 维护的 WebRTC XCFramework（官方 WebRTC 没有 macOS arm64 预编译包），通过 `Sources/VoiceRelayApp/Screen/WebRTCCompat.swift` 抹平 `LK` 前缀差异。
- `build-app.sh` 打包后清掉 `LC_RPATH` 里的构建目录，安装包总是加载 `Contents/Frameworks` 下的自带副本。

## [1.0.0] - 2026-11-27

首个开源版本。

### Added

- macOS 菜单栏 App：配对二维码、权限检查、连接状态、最近上屏记录、设备吊销。
- Mac 端本机识别：sherpa-onnx 2.0.3 + SenseVoice Small int8，中文逐字正确，5.3 s 音频推理约 280–310 ms。
- 首次运行在 App 内下载语音模型（约 155 MB），不再需要手动跑脚本。
- 文字注入三级路径：Accessibility → Unicode → 粘贴（默认关闭自动粘贴），以回读结果判定成功。
- 系统级 App / 窗口切换、上一个/下一个输入框、回车、退格、全选、撤销等控制键。
- 手机端 Flutter App：按住说话、TCP 传输、Bonjour 自动发现、二维码扫描、BLE 扫描与连接。
- 屏幕共享（只看不控）：窗口目录、焦点跟随、缩略图、ScreenCaptureKit 采集、WebRTC 信令与视频轨道。
- 打包脚本：`mac/scripts/package-dmg.sh`、`mobile/scripts/build-apk.sh`。
- macOS DMG 与 Android APK 安装包。

### Known limitations

- macOS 安装包分 `arm64` 与 `x86_64` 两份，不提供 universal 包。
- 未做 Apple 公证；首次打开需手动放行。
- BLE、Android 真机、iOS 真机、屏幕视频播放尚未完成硬件验收。
- 后端 B（虚拟声卡 + 第三方输入法）未做虚拟声卡验收。
