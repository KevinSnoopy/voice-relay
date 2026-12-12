# IPv6 公网直连 · 验收记录

日期：2026-12-07（Asia/Shanghai）
基线：`main @ 104c630` + 本轮 P0–P3 改动
计划：`docs/13-ipv6-public-access.md`
决策：`docs/09-decisions.md` D-23（计划原写 D-20，编号已被占用）

## 环境事实

| 项 | 实测 |
|---|---|
| macOS | 13.7.8（darwin 22.6.0, x86_64） |
| `en0` IPv6 | 仅 `fe80::10e6:8014:374a:9f23%en0`，**无 GUA** |
| IPv6 默认路由 | `utun0` / `utun1` / `utun2` |
| 防火墙 | `Firewall is enabled. (State = 1)` |
| SIP | `Custom Configuration`（未改动） |
| Gatekeeper | `assessments enabled`（未改动） |
| 代码签名 | `Apple Development: Liang Zhang (3XSSNB4XML)`，Team `Q6LFZHH737`（开发期内稳定） |

结论：当前网络无法被公网 IPv6 入站；P3 的蜂窝/外网验收必须在拿到 GUA 的网络执行。

## 自动化

| 命令 | 结果 |
|---|---|
| `cd mac && swift test` | **83 tests, 0 failures** |
| `cd mobile/voicerelay && fvm flutter test` | **30 tests, 0 failures** |
| `cd mobile/voicerelay && fvm flutter analyze` | **No issues found** |
| `fvm flutter build apk --debug` | `✓ Built build/app/outputs/flutter-apk/app-debug.apk` |

新增 Mac 测试（`SecurityV2Tests`，24 项）：

- 地址分级：IPv4 私网/RFC1918/link-local/CGNAT、IPv6 `::1`/fe80/fc00/ULA、`::ffff:` 映射、`%zone`。
- `parseHostPort`：`[::1]:8787` 可拆，裸 `::1:8787` 不拆，`[::1]8787` 拒绝。
- `AuthGuard`：60 秒窗口 10 次失败 → 封禁；窗口外旧失败不计；成功清零；10 分钟后解封。
- 一次性 secret：合法 proof / 错 proof / 错 mid / 过期 / 复用失败；challenge 绑定。
- `PairedDeviceStore`：device_id 稳定、Ed25519 验签、换 challenge 失败、吊销后失败。
- TLS 身份：首次生成 + 二次加载指纹一致，证书 DER 非空。
- TLS 回环全链路：HELLO v2 → PAIR → PAIR_OK → AUTH → AUTH_OK → CMD 0x10 → CMD_ACK + 注入。
- 指纹不符：握手不完成、无 HELLO_ACK、无认证。
- 重放：旧 challenge 的签名在新连接失败。
- 吊销：删设备后下一次 AUTH 失败。
- 未认证 CMD：连接被断开，注入器为空。
- 公网来源：v1 HMAC 拒绝；v2 签名通过（`remoteAccessEnabled=true`）；关闭时 TLS 直接不完成。
- 明文旧版端口：`HELLO v=2` 被拒绝，v2 认证不能在无 TLS 的通道上发生。
- 限速：同一来源 10 次失败后第 11 个 TLS 连接被拒。
- 连接上限：上限 1 时第二个 TLS 连接不完成。
- AUTH 超时：0.5 s 测试超时关闭（生产 5 s）。

## 真实进程冒烟

```bash
./.build/debug/voicerelayd --port 8790 --pairing-code 123456 --quiet &
# TLS 监听 8790，旧版明文监听 8789
printf 'Q\n' | /usr/bin/openssl s_client -connect 127.0.0.1:8790 -tls1_3 -servername voicerelay.local
# Protocol: TLSv1.3, Cipher: AEAD-AES256-GCM-SHA384, Verify: self signed (expected)
./.build/debug/vrphone --port 8789 --code 123456 --say "你好" --timeout 25
# HELLO/AUTH/STREAM/AUDIO/ASR/RESULT 全链路；no_focus 是当前无输入焦点，非协议失败
```

- 真实身份：`CN=voicerelay.local`，SHA-256 `F9:5C:B4:A4:…:FF:44`。
- 文件权限：`key.pem` `0600`，`identity.p12` `0600`，`cert.pem` `0644`，目录 `0700`。
- mDNS：`dns-sd -B _voicerelay._tcp local.` 同时看到 `VoiceRelay-… (旧版)`（明文 8789）与 TLS 实例；旧 App 可通过前者发现局域网入口。
- 冒烟结束后临时守护进程已停止，8790/8789 不再监听。

## 第 6 节验收矩阵

| # | 验收项 | 状态 | 证据 |
|---|---|---|---|
| 1 | 公网无凭证 5 秒内断开，不处理 CMD/AUDIO | 自动化通过（公网来源模拟）；真实公网待 GUA | `testPublicSourceDroppedWhenRemoteAccessOff`、`testUnauthenticatedCommandIsNotProcessed` |
| 2 | 同一二维码第二次 PAIR 失败；120 秒后失败 | 通过 | `testPairSecretCannotBeReused`、`testPendingSecretExpires`、`testPendingSecretIsSingleUseAndBound` |
| 3 | 已绑定手机在蜂窝网络无需 6 位码 AUTH | 自动化通过（公网来源模拟）；真实蜂窝待 GUA | `testPublicSourceV2DeviceCanAuthenticate` |
| 4 | 吊销后下一次 AUTH 失败 | 通过 | `testRevokedDeviceCannotAuthenticate` |
| 5 | 另一张自签证书冒充 Mac 必须中止 | 通过 | `testFingerprintMismatchAbortsTLS`；手机端 `TcpTransport` 同逻辑固定 |
| 6 | 旧 AUTH 签名在新 challenge 下失败 | 通过 | `testReplayOldAuthSignatureFails` |
| 7 | 单 IP 10 次失败封禁；全局连接不超上限 | 通过 | `testTenFailedAuthsBanTheSource`、`testConnectionCapRejectsExtraTLS` |
| 8 | 局域网旧客户端可用；公网 v1 AUTH 拒绝 | 通过 | 现有 v1 E2E + 真实 `vrphone` 冒烟；`testPublicSourceV1AuthRejected` |
| 9 | 防火墙保持开启，仅 App 有入站例外；SIP/Gatekeeper 未关 | **部分**：防火墙确认开启；App 例外需管理员脚本，尚未执行 | `socketfilterfw --getglobalstate`；`mac/scripts/firewall-allow.sh` |
| 10 | 二维码含 GUA；GUA 可连；IPv4 仍可用；`[addr]:port` 正常 | **部分**：地址枚举/排序/解析已测；本机无 GUA，真实 GUA 连接待现场 | `testLocalAddressesKeepBareIPv6`、`testHostPortSplitting` |
| 11 | `swift test` / `flutter test` / `flutter analyze` 全绿 | 通过 | 见“自动化” |
| 12 | 日志不出现 secret、私钥、音频/文本内容 | 代码审查通过 | 事件字段仅 source/device 前缀/长度/耗时/错误码；secret 与签名不入日志 |

## P3 现场执行清单（拿到 GUA 后）

1. 确认 GUA：`ifconfig en0 | grep inet6`，应由运营商/路由器下发 `2000::/3` 地址；没有则本方案不成立，保持局域网模式。
2. 管理员执行 App 放行（只加入站例外，不改全局状态）：
   ```bash
   sudo mac/scripts/firewall-allow.sh /Applications/VoiceRelay.app
   ```
   脚本会先确认防火墙为 enabled，失败则拒绝继续。
3. 路由器只开 `TCP 8787 → Mac 的 GUA`；**不要**开 8789、不要 DMZ/UPnP；8788 只在屏幕共享启用时开（当前 P4 未做 TLS，屏幕共享仅私网）。
4. 外网探测：`nc -6 -v <GUA> 8787`（TLS 端口应能建立 TCP，但无凭证不会通过 AUTH）。
5. 手机蜂窝：扫码 → 配对 → AUTH → 语音输入；再断开重连验证“无需 6 位码”。
6. 前缀变化：设置页显示新地址；重新扫码（或后续 DDNS）。

## 未做 / 未验证

- 真实 GUA 入站、运营商是否放行、蜂窝网络配对与语音输入。
- macOS 防火墙 App 入站例外（需要管理员密码，未自动执行）。
- DDNS（计划中列为可选）。
- P4 屏幕共享 TLS + 设备签名；本轮只给 8788 加了“仅私网来源”门禁。
- iOS 真机（本轮未跑完整 Xcode 构建）；Android 调试 APK 已构建成功。