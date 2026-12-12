# 02 · 传输与协议

## 1. 通道优先级

| 优先级 | 通道 | 适用 | 失效条件 |
|---|---|---|---|
| ① | Wi-Fi + Bonjour 发现 | 同一路由器、未开客户端隔离 | 组播被拦 → 降级 ② |
| ② | Wi-Fi + 二维码直连 | 组播被拦但允许单播 | 客户端隔离拦单播 → 降级 ③ |
| ③ | BLE GATT | 任何网络环境 | 蓝牙关闭 / 距离过远 |

局域网直连场景需要 ① 和 ③；② 是网络受限时的中间档，成本低，建议一起做。

## 2. 发现

- 服务类型：`_voicerelay._tcp`
- 主机名：`voicerelay.local`（Bonjour 自动解析，二维码里同时给 IP 兜底）
- **端口固定 `8787`（TLS/v2）**：Mac 端监听失败时直接在设置里换端口并重新生成二维码。旧版明文通道固定 `8789`，只接受私网来源，永不作为公网入口。
- 实例名：`VoiceRelay-<设备简称>`（不暴露用户名）
- TXT 记录：

| Key | 含义 | 示例 |
|---|---|---|
| `v` | 协议版本 | `2` |
| `mid` | Mac 稳定标识（随机生成，非硬件 ID） | `a3f9…` |
| `port` | TLS 监听端口 | `8787` |
| `name` | 展示名 | `Kevin 的 Mac` |
| `fp` | TLS 证书 SHA-256（hex） | `9f2c…` |
| `lp` | 旧版明文局域网端口 | `8789` |

旧版明文端口会以 `<实例名> (旧版)` 再广播一条 `_voicerelay._tcp`，TXT `v=1`、`port=8789`，方便旧 App 通过 Bonjour 找到可用的明文入口；v2 App 仍以二维码/`fp` 为主。

## 3. 二维码直连

二维码内容 = Base64URL(JSON)。v2 二维码同时携带旧版字段，旧 App 仍可扫码走局域网明文通道：

```json
{
  "v": 2,
  "ip": "192.168.1.23",
  "port": 8789,
  "tok": "123456",
  "exp": 1732600000,
  "mid": "a3f9…",
  "name": "Kevin 的 Mac",
  "tlsPort": 8787,
  "fp": "<TLS 证书 SHA-256 hex>",
  "secret": "<一次性 256-bit，Base64URL>",
  "addrs": [
    {"ip": "2408:8207:…", "family": "ipv6", "scope": "global", "port": 8787},
    {"ip": "192.168.1.23", "family": "ipv4", "scope": "global", "port": 8787},
    {"ip": "fe80::…%en0", "family": "ipv6", "scope": "linkLocal", "port": 8787}
  ]
}
```

约束：

- v2 `secret` 120 秒过期、单次使用；Mac 只保存 `SHA-256(secret)`，成功 `PAIR` 后立即删除。重复使用或过期必须失败。
- `port`/`tok`（旧字段）指向 **8789 明文局域网通道**；`tlsPort`/`fp`/`addrs` 只给 v2 App 用。公网扫描到的二维码仍需在 120 秒内、由现场手机使用。
- `fp` 是证书 DER 的 SHA-256；指纹变化即要求重新绑定。
- `tok`/`secret` 不写入日志；二维码不包含用户名、蓝牙地址。
- 地址顺序：上次成功地址 → GUA → ULA → IPv4 → link-local；link-local 必须带 `%接口名`。

## 4. 帧格式（TCP 与 BLE 共用）

```
偏移  长度  字段
0     1     ver(4bit) | type(4bit)
1     1     flags(2bit) | seq(6bit)
2     2     len (uint16, 小端, 不含帧头)
4     len   payload
```

- `seq` 6 bit 循环，仅用于检测丢帧，不做重传。
- 控制帧 `len` 上限 8192；音频帧固定 40 ms 一包。
- **v2 扩展类型**：帧头 type 仍只有 4 bit，v2 的 `PAIR`/`PAIR_OK`/`PAIR_ERR` 逻辑类型是 `0x10–0x12`，在线路上编码为 `type=0` + payload 首字节 = 逻辑类型。v1 帧字节完全不变；旧端不会收到扩展帧，收到会按未知类型拒绝。
- BLE 传输时按 `MTU-3` 切片，接收端按 `seq` 重组；同一 `seq` 的分片不超过 32 个。

## 5. 消息类型

| type | 名称 | 方向 | payload |
|---|---|---|---|
| `0x1` | `HELLO` | 手机 → Mac | 协议版本、客户端类型、能力位 |
| `0x2` | `HELLO_ACK` | Mac → 手机 | Mac 名称、当前后端、权限状态位 |
| `0x3` | `AUTH` | 手机 → Mac | `HMAC(长期密钥, challenge)` |
| `0x4` | `AUTH_OK` | Mac → 手机 | 会话 ID |
| `0x5` | `STREAM_START` | 手机 → Mac | 采样率、通道数、编码格式（`pcm16` / `opus`）、可选 `partial`（true = 请求实时预览） |
| `0x6` | `AUDIO` | 手机 → Mac | `seq(2) + timestamp(4) + 一帧音频`（Opus 包或 PCM16，40 ms/帧） |
| `0x7` | `STREAM_STOP` | 手机 → Mac | 总包数 + 可选 `mode`（文本处理模式）、`lang`（翻译目标语言）、`inject`（false = 只回文本、先不注入） |
| `0x8` | `RESULT` | Mac → 手机 | 最终文本、耗时、是否成功 |
| `0x9` | `LEVEL` | Mac → 手机 | 电平 0–100，50 ms 一次；可选 `partial` 为实时临时识别文本（仅当 `STREAM_START.partial=true`，约 1 s 一次、取最近 20 s 音频） |
| `0xA` | `CMD` | 手机 → Mac | 子类型 + 参数 |
| `0xB` | `CMD_ACK` | Mac → 手机 | 子类型 + 结果码 |
| `0xC` | `STATE` | Mac → 手机 | 前台 App、后端、权限摘要 |
| `0xD` | `ERROR` | 双向 | 错误码 + 人类可读信息 |
| `0xE` | `PING` | 手机 → Mac | 时间戳，5 s 一次 |
| `0xF` | `PONG` | Mac → 手机 | 回显时间戳 |
| `0x10` | `PAIR` | 手机 → Mac | `{device_pub, name, proof}`，必须在 TLS 内且 HELLO_ACK 之后 |
| `0x11` | `PAIR_OK` | Mac → 手机 | `{device_id}` |
| `0x12` | `PAIR_ERR` | Mac → 手机 | `{code, message}` |

`CMD` 子类型：

| 值 | 动作 | 参数 |
|---|---|---|
| `0x01` | 切 App | bundleId（字符串） |
| `0x02` | 下一个输入框 | 无 |
| `0x03` | 上一个输入框 | 无 |
| `0x04` | 回车 | 无 |
| `0x05` | 退格 | 次数 |
| `0x06` | 切换后端 | `A` / `B` |
| `0x07` | 取消当前会话 | 无 |
| `0x08` | 复制最近一条文本 | 无 |
| `0x09` | 全选（⌘A） | 无 |
| `0x0A` | 撤销（⌘Z） | 无 |
| `0x0B` | 下一个 App（⌘Tab） | 无 |
| `0x0C` | 上一个 App（⌘⇧Tab） | 无 |
| `0x0D` | 当前 App 的下一个窗口（⌘`） | 无 |
| `0x0E` | 激活当前 App 的输入光标 | 无 |
| `0x0F` | Shift+Enter | 无 |
| `0x10` | 输入指定文本（确认模式发送） | `text`（字符串） |
| `0x11` | 手机剪贴板写入 Mac 剪贴板 | `text`（字符串） |
| `0x12` | 读取 Mac 剪贴板 | 无；内容放 `CMD_ACK.detail`（最多 4000 字） |

## 6. 握手与认证

v2 默认走 **TLS 1.3 + 证书指纹固定 + Ed25519 设备签名**；v1（6 位码 + HMAC）只保留给局域网旧客户端。

### 6.1 TLS 与指纹

- Mac 首次启动生成并持久化一张自签 P-256 证书（CN=`voicerelay.local`，10 年），私钥文件仅本机用户可读。
- TLS 最低 1.3；二维码与 mDNS TXT 都携带 `fp = SHA-256(DER)`。
- 手机连 TLS 时只接受指纹完全一致的证书；不一致立即中止，**不得降级到明文**。
- 旧版明文通道在 8789，只接受私网/链路本地来源；公网来源在 accept 阶段直接断开。

### 6.2 首次绑定（手机与 Mac 必须同在现场）

```
手机扫二维码（secret + fp + addrs）
  → TLS 连接（校验 fp）
  → HELLO v=2
  → HELLO_ACK { challenge, auth:"sig" }
  → PAIR { device_pub, name, proof }
       proof = HMAC-SHA256(SHA-256(secret), "VoiceRelay-Pair-v2|" + mid + "|" + base64(device_pub) + "|" + challenge)
  Mac：secret 未过期且未用过 → 登记 device_pub → 立即作废 secret
  → PAIR_OK { device_id }
  → AUTH { device_id, sig }
       sig = Ed25519(device_priv, "VoiceRelay-Auth-v2|" + mid + "|" + challenge)
  → AUTH_OK
```

- `device_id = hex(SHA-256(device_pub)[0..16])`。
- Mac 只保存 `SHA-256(secret)`，因此 proof 的 HMAC key 用 `SHA-256(secret)`（二维码里给手机的是 secret 原文）。这样存储泄漏也不会直接得到可用口令。
- `PAIR` 必须在 TLS 内、`HELLO_ACK` 之后；challenge 绑定 proof，防重放。

### 6.3 之后每次连接

```
TLS（校验 fp）→ HELLO v=2 → challenge
→ AUTH { device_id, Ed25519 签名 }
→ 验签通过才进入 CMD / AUDIO
```

### 6.4 来源分级与限速

- 私网/链路本地：IPv4 `10/8`、`172.16/12`、`192.168/16`、`127/8`、`169.254/16`、`100.64/10`；IPv6 `::1`、`fe80::/10`、`fc00::/7`。
- 公网来源：
  - `remoteAccessEnabled=false`（默认）：直接断开；
  - `true`：只允许 TLS，且只接受 v2 设备签名；v1 HMAC 一律拒绝。
- 单来源 60 秒内失败 10 次 → 封禁 10 分钟；全局并发连接上限 8。
- TLS + HELLO + AUTH 总时限 5 秒，超时断开。
- 未完成 `AUTH` 的连接发来任何 `CMD`/`AUDIO` → 直接断开，不处理。

### 6.5 兼容

- 新 Mac 对 `HELLO.v=1` 回 `v=1`，旧 App 在私网内继续用 6 位码 + HMAC。
- 新 App 对 `HELLO_ACK.v=1`（旧 Mac）回退到 v1 HMAC。
- v1 计划在一个发布周期后移除。

## 7. 背压规则（必须实现）

BLE 与 Wi-Fi 都会积压，不处理会把整条链路堵死（参考 SayAll 的 `watch-ble-audio-backlog` 问题）。

| 位置 | 规则 |
|---|---|
| 手机发送队列 | 上限 8 个 Opus 包（约 320 ms）；满了丢最旧，并在下一包标记 `gap` |
| Mac 接收缓冲 | 上限 2 秒音频；溢出时丢弃最旧，并回传 `ERROR(0x21)` |
| 音频优先级 | 按键帧插队，永远排在音频包之前发送 |
| 停止语义 | `STREAM_STOP` 必须等队列排空后再发，不能用 flush 代替 |

## 8. 错误码

| 码 | 含义 | 手机侧表现 |
|---|---|---|
| `0x10` | 认证失败 | 要求重新配对 |
| `0x11` | 协议版本不兼容 | 提示升级 Mac 端 |
| `0x20` | 识别引擎未就绪 | 禁用语音按钮 3 秒后重试 |
| `0x21` | 音频溢出 | 静默，仅日志 |
| `0x22` | 消息超过帧长度上限（编码端丢弃而非截断 JSON） | 提示内容过长，请缩短后重试 |
| `0x30` | 注入失败：无可用输入框 | 提示"当前没有可输入的位置" |
| `0x31` | 注入失败：Secure Input | 提示"密码框不支持语音输入" |
| `0x32` | 注入失败：目标 App 不支持 | 提供"复制文本"按钮 |
| `0x40` | 蓝牙不可用 | 提示打开蓝牙 |
| `0x50` | 后端不可用（虚拟声卡缺失） | 自动回落 A 后端并提示 |

## 9. 时序（正常一次输入）

```
手机                          Mac
 │── HELLO ──────────────────→│
 │←─ HELLO_ACK ───────────────│
 │── AUTH(HMAC) ─────────────→│
 │←─ AUTH_OK ─────────────────│
 │── STREAM_START ───────────→│
 │── AUDIO × N ──────────────→│  （Mac 边收边识别）
 │←─ LEVEL × M ───────────────│
 │── STREAM_STOP ────────────→│
 │                            │ 收尾识别 → 注入
 │←─ RESULT(text, ms) ────────│
```

v2 在 `HELLO_ACK` 后先 `PAIR`（仅首次绑定）再发 JSON `AUTH`，其余时序相同。

超时约定：`STREAM_STOP` 后 25 秒没有 `RESULT`，手机显示"识别超时，可重试"。纯本地识别通常在 1 秒内返回；25 秒是给 AI 文本处理（内部 12 秒上限）和注入回读留出的总预算。

后端 B 的 `RESULT` 使用 `ok=false`、`text=""`、`reason="ime_unconfirmed"`、`path="ime"`，表示音频已写入虚拟声卡，但无法确认输入法是否已经上屏；手机显示“已发送到输入法”，不显示“已上屏”。
