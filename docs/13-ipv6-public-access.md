# 13 · IPv6 公网直连与设备绑定（实施计划）

> 目标：手机在任意网络（4G/5G、公司 Wi-Fi）通过 IPv6 直连家里的 Mac，完成语音输入与远程控制。
> 前提：**不降低 Mac 的系统安全等级**；只给已绑定的那一台手机放行；不做中继。
> 状态：P0–P2 已实施，P3 待现场网络（见 §0；决策见 `09-decisions.md` D-23，原计划编号 D-20 已被占用）。
> 基线：`main @ 104c630`（2026-12-07）。

---

## 0. 实施状态（2026-12-07）

| 阶段 | 状态 | 证据 / 说明 |
|---|---|---|
| P0 TLS + 指纹 + 一次性二维码 + 服务端过期 + 限速 | 完成 | `SecurityV2Tests`：TLS 1.3 回环、指纹不符中止、secret 复用/过期失败、限速与封禁、5 秒 AUTH 超时 |
| P1 Ed25519 设备签名 + allowlist + 吊销 | 完成 | `PairedDeviceStore`（Keychain）、v2 AUTH 验签、设置页指纹/最后在线/吊销 |
| 局域网安全验收（第 6 节 1–8、11、12） | 自动化通过 | `swift test` 83 项、`flutter test` 全绿、`flutter analyze` 无问题；公网来源用测试注入的 source classifier 模拟 |
| P2 IPv6 地址面 / 多地址 / mDNS AAAA / 设备 ID / 归一化 | 完成 | `localAddresses()`、二维码 `addrs`、`addressIPv6` 查询、`[addr]:port` 显示与手输校验 |
| P3 公网可达与运维 | 部分完成 | 防火墙保持开启；`mac/scripts/firewall-allow.sh` 需管理员执行；当前网络无 GUA，蜂窝验收与路由器 pinhole 待现场执行 |

实现时对计划的两处必要修正：

1. 现有帧头 type 只有 4 bit，`0x10–0x12` 无法直接编码。v2 消息以 `type=0 + payload 首字节=逻辑类型` 扩展封装，v1 帧字节保持不变。
2. 服务端按要求只存 `SHA-256(secret)`，因此 `proof` 的 HMAC key 使用该哈希（而不是 secret 原文）；二维码仍把 secret 原文给手机。语义与“secret 单次、不可反推”一致。

旧版兼容通道固定在 8789（明文、仅私网）。旧 App 扫新二维码仍可用；旧 App 里已保存的 `:8787` 地址需要重新扫码，因为 8787 现在是 TLS。

---

## 1. 结论

**可行，但必须“先安全、后公网”。**

已实测的现状（2026-12-07，本机）：

| 项 | 结果 |
|---|---|
| Mac 监听 | `TCP *:8787 (LISTEN)`；`::1`、`fe80::…%en0`、`127.0.0.1` 均可连入 → 已是双栈 |
| Dart 连 IPv6 | `::1`、`fe80::…%en0` 成功；`[::1]`、`::1:8787` 失败 → 必须存裸地址 |
| 本机公网 IPv6 | `en0` 只有 `fe80::`，无 GUA；IPv6 默认路由走 `utun0-2` → 当前网络无法被公网 IPv6 入站 |
| 防火墙 | 已开启（`State = 1`） |
| 传输加密 | 无；`Server.swift` 使用 `NWParameters.tcp` |
| 长期密钥 | `HKDF(6 位码, mid)`，10⁶ ≈ 20 bit；实测 23.7 µs/次，全量约 24 秒（单核） |
| 认证限速 | 无；失败只记日志并断开 |
| 数据帧完整性 | 无 MAC；AUDIO 只查 timestamp 单调，CMD 只查 counter 单调 |
| 二维码过期 | `exp` 仅手机端校验，Mac 端 `handleAuth` 不校验 |
| 地址分发 | `localIPv4()` 只枚举 `AF_INET`；二维码只写 IPv4；mDNS 只查 A 记录 |
| 设备 ID | `SavedDevice.id = '$host:$port'`，IPv6 下有歧义 |
| 手机端密钥 | 6 位码明文存 SharedPreferences，不是派生长密钥 |

**硬性门禁**：P0 / P1 完成前，8787 不得接受非私网来源。当前代码直接开公网 = 把“文本注入 / 切 App / 读写剪贴板 / 发送按键”暴露成一个 20 bit 口令的后门。

---

## 2. 安全模型

### 2.1 三层放行

| 层 | 做法 | 禁止 |
|---|---|---|
| macOS | 防火墙保持开启；只给 `VoiceRelay.app` 加入站例外 | 关闭防火墙 / SIP / Gatekeeper |
| 路由器 | 只对 Mac 的 GUA 开 TCP 8787 pinhole；8788 仅在屏幕共享启用时开 | DMZ、UPnP 宽泛映射、全端口映射 |
| 应用 | 默认拒绝；只接受**已登记设备公钥**的签名；认证前不解析任何命令 | 用 6 位码在公网路径认证 |

### 2.2 二维码 = 一次性登记，不是密码

二维码不再携带可长期使用的 6 位码，改为携带：

- Mac 的 TLS 证书指纹（SHA-256，用于防中间人）
- 一次性 256-bit 随机 `secret`（服务端只存哈希，120 秒过期，单次使用）
- 当前可用的地址列表 `addrs`（GUA / ULA / IPv4 / link-local）
- `mid`、端口、Mac 名称、协议版本 `v=2`

首次绑定流程（手机与 Mac 必须同在现场）：

```
手机扫二维码
  → TLS 连接（校验 Mac 证书指纹）
  → HELLO
  → HELLO_ACK { challenge }
  → PAIR { device_pub, name, proof }
       proof = HMAC-SHA256(secret, "VoiceRelay-Pair-v2" | mid | device_pub | challenge)
  Mac：secret 未过期且未用过 → 存入 device_pub → 立即作废 secret
  → PAIR_OK { device_id }
  → AUTH { device_id, Ed25519(device_priv, challenge) }
  → AUTH_OK
```

之后（手机在任意网络）：

```
TLS（校验 Mac 指纹）→ HELLO → challenge
→ AUTH { device_id, Ed25519 签名 }
→ 验签通过才进入 CMD / AUDIO
```

`device_id = hex(SHA-256(device_pub)[0..16])`。

### 2.3 安全不变量（必须写成测试）

1. 公网来源地址永远不能走 6 位码 / v1 AUTH 路径。
2. 二维码 `secret` 服务端校验 `exp`，成功后立即作废；重复使用必须失败。
3. 未完成 `AUTH` 的连接不得处理任何 `CMD` / `AUDIO`。
4. 同一来源认证失败超过阈值进入指数退避/临时封禁；全局并发连接有上限。
5. 吊销设备后，该 `device_id` 的下一次 `AUTH` 必须失败。
6. TLS 指纹不匹配必须中止，不得降级到明文。
7. 日志不记录配对 secret、设备私钥、音频/文本内容。

### 2.4 明确不做

- 不做中继 / TURN / 账号体系。
- 不关闭 macOS 防火墙、SIP、Gatekeeper。
- 不使用自制加密算法；TLS + Ed25519 均为标准原语。
- 不把二维码截图发给远程手机完成绑定（必须现场扫码，作为 proximity 证明）。

---

## 3. 协议 v2

在现有帧格式上新增消息类型，保持 v1 兼容（仅限私网）。

| 类型 | 名称 | 方向 | 载荷 |
|---|---|---|---|
| `0x10` | `PAIR` | 手机 → Mac | `{device_pub, name, proof}` |
| `0x11` | `PAIR_OK` | Mac → 手机 | `{device_id}` |
| `0x12` | `PAIR_ERR` | Mac → 手机 | `{code, message}` |

`HELLO` / `HELLO_ACK` 增加 `v=2` 与能力位：

- `HELLO_ACK.auth = "sig"` 表示支持设备签名认证。
- `HELLO_ACK.challenge` 仍为 32 字节随机数。
- `AUTH` 在 v2 下改为 JSON：`{device_id, sig}`；`sig = Ed25519(device_priv, "VoiceRelay-Auth-v2" | mid | challenge)`。
- `PAIR` 必须在 TLS 内、且在 `HELLO_ACK` 之后发送（proof 绑定 challenge，防重放）。
- v1 `AUTH`（裸 32 字节 HMAC）只在来源为私网/链路本地时接受；公网来源直接拒绝。

---

## 4. 实施阶段

### P0 · 安全底座（必须先做）

1. **TLS 1.3 + 证书指纹固定**
   - Mac 首次启动生成并持久化一张自签 P-256 证书（CN=`voicerelay.local`），私钥仅本机可读。
   - macOS 13 自带 LibreSSL，生成命令用 `ecparam` + `req`（不要用 `-pkeyopt`，LibreSSL 不保证支持）：
     ```
     openssl ecparam -name prime256v1 -genkey -noout -out key.pem
     openssl req -new -x509 -key key.pem -out cert.pem -days 3650 -subj "/CN=voicerelay.local"
     ```
   - 用 `SecPKCS12Import` 导入为 `SecIdentity`，配置 `NWProtocolTLS.Options`。
   - 证书指纹 = SHA-256(DER)，写入二维码与设置页；指纹变化即要求重新绑定。
2. **二维码一次性 secret**
   - 每次展示二维码生成新的 256-bit secret；服务端只存 `SHA-256(secret)` + 过期时间。
   - 120 秒过期、单次使用；成功绑定后立即删除。
3. **认证限速与连接上限**
   - 单 IP 60 秒内失败 10 次 → 封禁 10 分钟；全局最多 8 个并发连接。
   - TLS + HELLO + AUTH 总时限 5 秒，超时断开。
   - 保留现有 `maxPayload = 8192`。
4. **服务端校验二维码过期**
   - 删除“`exp` 只写不读”的现状；`PAIR` 时校验。

### P1 · 设备身份与绑定

1. **Mac 侧**
   - 新增 `PairedDeviceStore`：`device_id → {pubkey, name, addedAt, lastSeen}`，存 Keychain。
   - `PairingStore.verify` 增加 v2 分支：查 `device_id` → 验 Ed25519 签名；保留 v1 HMAC 分支但加“来源必须是私网”门禁。
   - 设置页“已配对设备”增加公钥指纹、最后在线时间、吊销按钮。
2. **手机侧**
   - 首次启动生成 Ed25519 密钥对；私钥存 `flutter_secure_storage`（iOS Keychain / Android Keystore 加密）。
   - `SavedDevice` 改为存 `{device_id, name, addresses, last_good, mac_pub}`，不再存 6 位码。
   - 扫码页解析 v2 payload；旧 v1 二维码仍可按原逻辑连接（仅私网）。
3. **迁移**
   - 旧设备（v1 HMAC）在局域网继续可用；首次通过 v2 绑定后写新记录。
   - v1 计划在一个发布周期后移除，具体版本待定。

### P2 · IPv6 地址面

1. `localIPv6()`：枚举 `AF_INET6`，优先 GUA（`2000::/3`），其次 ULA（`fc00::/7`）；link-local 仅用于同链路并保留 `%zone`（用 `if_indextoname` 把 scope id 映射为接口名）。
2. 二维码 `addrs` 数组：`[{ip, family, scope}]`，GUA 在前，IPv4 在后。
3. 手机连接顺序：上次成功地址 → GUA → IPv4 → link-local；每次尝试 2 秒，总预算 8 秒（Happy Eyeballs，v6 先发、v4 250 ms 后跟进）。
4. mDNS：增加 `addressIPv6` 查询（`multicast_dns 0.3.3` 已支持）；优先 GUA/ULA，link-local 在拿不到 scope 时跳过；保留 A 记录。
5. `SavedDevice.id`：v2 用 `device_id`；v1 迁移为 `'[$host]:$port'`。UI 统一显示 `[addr]:port`。
6. 手输地址归一化：去掉 `[]`、保留 `%zone`、拒绝 `::1:8787` 这类歧义写法。
7. 设置页显示当前 GUA、复制按钮、以及“当前网络没有公网 IPv6”的明确提示。

### P3 · 公网可达与运维

1. **前置确认**：家宽是否分配 GUA、路由器是否允许入站。没有 GUA 则本方案不成立，退回局域网模式（或另评估 Tailscale）。
2. macOS 防火墙按 App 放行：
   ```
   /usr/libexec/ApplicationFirewall/socketfilterfw --add /Applications/VoiceRelay.app
   /usr/libexec/ApplicationFirewall/socketfilterfw --unblockapp /Applications/VoiceRelay.app
   ```
   全局防火墙保持开启；用 `--getappblocked` 验证。
3. 路由器只开 TCP 8787 → Mac GUA；不做 DMZ/UPnP；8788 仅在屏幕共享启用时开。
4. **签名稳定性**：macOS 防火墙规则绑定代码签名身份。开发期固定一张自签 codesign 证书；发布版用 Developer ID。ad-hoc 每次重建会变 cdhash，规则可能重复弹窗。
5. **IPv6 前缀变化**：家宽重拨会换 `/64`。先实现“设置页显示当前地址 + 重新扫码”兜底；P3 可选加 DDNS（Cloudflare AAAA 或通用 webhook，token 存 Keychain），手机存域名而不是地址。
6. 外部验收：手机蜂窝网络下 `nc -6 -v <GUA> 8787`，再跑一次完整配对/重连。

### P4 · 屏幕共享（可选，后置）

- 8788 信令同样走 TLS + 设备签名；复用 P0/P1 的 identity 与 allowlist。
- WebRTC 仍为空 `iceServers`（host candidates）；两端都有 GUA 时理论可行，但 UDP 端口放行复杂。先不动，语音通道验收通过后再评估。

---

## 5. 代码改动清单

| 文件 | 改动 |
|---|---|
| `mac/Sources/VoiceRelayCore/Server.swift` | TLS 参数；`pairingJSON()` v2；`handleHello` 能力位；`handleAuth` v2 验签 + 来源分级；`handleCommand` 前置 `authed` 已存在；`localIPv4()` 扩为 `localAddresses()`；认证限速/连接上限 |
| `mac/Sources/VoiceRelayCore/Pairing.swift` | 新增 `enroll(devicePub, proof)`、`verifySignature(deviceID, challenge, sig)`；v1 `verify` 加私网门禁；二维码 pending secret 生命周期 |
| `mac/Sources/VoiceRelayCore/Crypto.swift` | Ed25519 验签（CryptoKit `Curve25519.Signing`）；TLS identity 生成/加载；Keychain 新账户 |
| `mac/Sources/VoiceRelayCore/Wire.swift` | `MessageType.pair/pairOK/pairErr`；v2 JSON 消息结构 |
| `mac/Sources/VoiceRelayApp/AppState.swift` | `pairingHost` 改为地址列表；二维码 payload；远程访问开关 |
| `mac/Sources/VoiceRelayApp/Views.swift` | 地址显示 `[addr]:port`；公网地址/指纹/设备列表 UI |
| `mac/Sources/VoiceRelayApp/Screen/ScreenShareServer.swift` | TLS + v2 认证（P4） |
| `mobile/voicerelay/lib/transport/tcp_transport.dart` | `SecureSocket.connect` + 证书指纹校验；IPv6 裸地址 |
| `mobile/voicerelay/lib/protocol/client.dart` | v2 HELLO/AUTH/PAIR；设备签名；v1 回退 |
| `mobile/voicerelay/lib/discovery/mdns.dart` | `addressIPv6` 查询与候选排序 |
| `mobile/voicerelay/lib/state/saved_device.dart` | 新结构 + v1 迁移；`id` 修正 |
| `mobile/voicerelay/lib/state/app_state.dart` | 连接候选顺序；设备密钥；不再存 6 位码 |
| `mobile/voicerelay/lib/ui/scan_screen.dart` | v2 二维码解析；地址列表 |
| `mobile/voicerelay/lib/ui/screens.dart` | 手输 IPv6 归一化；地址列表展示 |
| `mobile/voicerelay/lib/screen/screen_client.dart` | TLS + v2 认证（P4） |
| `docs/02-protocol.md` | 补 v2 消息与安全模型 |
| `docs/09-decisions.md` | 追加 D-20（公网 IPv6 仅限二维码登记设备） |

---

## 6. 验收标准

1. **公网无凭证**：外部地址连 8787，5 秒内被断开，未处理任何 `CMD`/`AUDIO`。
2. **二维码单次**：同一二维码第二次 `PAIR` 必须失败；120 秒后失败。
3. **绑定重连**：已绑定手机在蜂窝网络下无需 6 位码即可 `AUTH` 成功。
4. **吊销即时**：Mac 删除设备后，该设备下一次 `AUTH` 失败。
5. **指纹固定**：用另一张自签证书冒充 Mac，手机必须中止连接。
6. **重放拒绝**：旧 `AUTH` 签名在新 challenge 下失败。
7. **限速生效**：单 IP 连续失败 10 次后被封禁；全局连接数不超上限。
8. **v1 兼容**：局域网旧客户端仍可连接；公网来源的 v1 AUTH 被拒绝。
9. **系统安全**：macOS 防火墙保持开启，仅 `VoiceRelay.app` 有入站例外；未关闭 SIP/Gatekeeper。
10. **地址面**：二维码包含 GUA；手机可用 GUA 连接；IPv4 仍可用；`[addr]:port` 显示与手输正常。
11. **测试全绿**：`cd mac && swift test`；`cd mobile/voicerelay && fvm flutter test && fvm flutter analyze`。
12. **日志**：不出现 secret、私钥、音频/文本内容。

---

## 7. 测试矩阵

| 层 | 用例 | 期望 |
|---|---|---|
| 单元 | `PairingV2`：合法 proof / 错误 proof / 过期 / 复用 / 错误 mid | 仅合法通过 |
| 单元 | `AuthGuard`：私网/公网分类（IPv4 + IPv6）、失败计数、封禁 | 公网 v1 拒绝；阈值后封禁 |
| 单元 | `Address`：裸 IPv6、`[]`、`%zone`、`::1:8787` 歧义 | 正确解析/拒绝 |
| 单元 | `SavedDevice`：v1 → v2 迁移；id 唯一 | 不丢设备、不覆盖 |
| 集成 | 回环 TLS + v2 pair + auth + CMD | 全链路通过 |
| 集成 | 指纹不匹配 | 连接中止 |
| 集成 | 重放旧签名 | 失败 |
| 集成 | 吊销后重连 | 失败 |
| 手动 | 手机蜂窝 → Mac GUA | 配对/重连/输入通过 |
| 手动 | macOS 防火墙开启 + 仅 App 放行 | 可连；其他入站仍被拦 |

---

## 8. 兼容、回滚与风险

**兼容**

- v2 与 v1 共存一个发布周期；v1 仅私网。
- 旧二维码（v1）继续可用；新二维码（v2）优先。

**回滚**

- `AppSettings.remoteAccessEnabled` 默认 `false`；关闭后只接受私网来源。
- 保留 v1 代码路径；紧急情况可只回滚公网监听，不影响局域网。

**风险**

| 风险 | 缓解 |
|---|---|
| 自签证书生成依赖系统 `openssl`（LibreSSL） | 已用 `ecparam` + `req` 兼容写法；后续可换 `swift-certificates` |
| Ed25519 私钥在安全存储中，非硬件背书 | v1 接受；后续用平台通道接 Secure Enclave / Android Keystore |
| IPv6 前缀变化导致地址失效 | 地址列表 + 重新扫码；P3 可选 DDNS |
| macOS 防火墙规则随签名变化 | 固定 codesign 身份；发布版 Developer ID |
| 运营商/路由器阻止 IPv6 入站 | P3 前置确认；无 GUA 则不启用公网 |
| 屏幕共享 UDP 放行复杂 | P4 后置，不阻塞语音通道 |

---

## 9. 工作量

| 阶段 | 内容 | 估计 |
|---|---|---|
| P0 | TLS + 指纹固定 + 一次性二维码 + 服务端过期 + 限速 | 2 天 |
| P1 | 设备密钥对 + allowlist + 吊销 + v1 迁移 | 2 天 |
| P2 | IPv6 地址枚举 / 二维码多地址 / mDNS AAAA / 设备 ID | 1–2 天 |
| P3 | 防火墙按 App 放行 + 路由器 pinhole + DDNS（可选） | 0.5–1 天 |
| P4 | 屏幕共享 TLS + 设备认证 | 2–3 天，可后置 |

**建议顺序**：P0 → P1 → 在局域网完成全部安全验收 → P2 → P3 → 公网验收 → P4。