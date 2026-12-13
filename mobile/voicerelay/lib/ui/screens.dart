import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../discovery/ble_scan.dart';
import '../discovery/mdns.dart';
import '../protocol/address.dart';
import '../protocol/wire.dart';
import '../state/app_state.dart';
import 'components.dart';
import 'focus_status.dart';
export 'focus_status.dart';
import 'scan_screen.dart';
import 'history_screen.dart';
import 'screen_preview_card.dart';
import 'theme.dart';
import 'tokens.dart';

class RootScreen extends StatelessWidget {
  const RootScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    switch (state.screen) {
      case AppScreen.welcome:
        return WelcomeScreen(state: state);
      case AppScreen.permissions:
        return PermissionsScreen(state: state);
      case AppScreen.discover:
        return DiscoverScreen(state: state);
      case AppScreen.home:
        return HomeShell(state: state);
    }
  }
}

/// Connected shell: 输入 / 历史 / 设备 / 设置 (docs/03 §M-05, doc2 §2).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});

  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          HomeScreen(state: state),
          HistoryScreen(state: state, embedded: true),
          DevicesTab(state: state),
          SettingsScreen(state: state, embedded: true),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        backgroundColor: vrSurfaceOf(context),
        indicatorColor: vrPrimary.withValues(alpha: 0.12),
        height: 62,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.mic_none_rounded), selectedIcon: Icon(Icons.mic_rounded), label: '输入'),
          NavigationDestination(icon: Icon(Icons.history_rounded), label: '历史'),
          NavigationDestination(
              icon: Icon(Icons.laptop_mac_outlined), selectedIcon: Icon(Icons.laptop_mac_rounded), label: '设备'),
          NavigationDestination(
              icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings_rounded), label: '设置'),
        ],
      ),
    );
  }
}

class DevicesTab extends StatelessWidget {
  const DevicesTab({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final connected = state.connected;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          const VrSectionTitle('设备', large: true),
          const SizedBox(height: 12),
          VrDeviceCard(
            name: state.macName.isEmpty ? '未连接' : state.macName,
            subtitle: connected
                ? '已连接 · ${state.transportLabel} · ${state.client.backend == 'B' ? 'B · 输入法' : 'A · 本地'} · ${state.client.codecLabel.toUpperCase()}'
                : '未连接',
            online: connected,
          ),
          const SizedBox(height: 18),
          const VrSectionTitle('已保存的 Mac'),
          const SizedBox(height: 8),
          if (state.savedDevices.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('还没有保存的设备，连接一次后会自动记住。', style: TextStyle(fontSize: 11, color: vrMutedOf(context))),
            )
          else
            Card(
              child: Column(
                children: [
                  for (final device in state.savedDevices)
                    ListTile(
                      dense: true,
                      leading: SizedBox(
                        width: 24,
                        height: 24,
                        child: Center(
                          child: VrStatusDot(
                            active: connected && state.host == device.host && state.port == device.port,
                          ),
                        ),
                      ),
                      title: Text(device.label, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(device.displayAddress, style: const TextStyle(fontSize: 11)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (connected && state.host == device.host && state.port == device.port)
                            const Text('当前', style: TextStyle(fontSize: 11, color: vrSuccess))
                          else
                            TextButton(
                              onPressed: state.busy ? null : () => state.connectSaved(device),
                              child: const Text('连接'),
                            ),
                          IconButton(
                            tooltip: '删除',
                            icon: Icon(Icons.delete_outline_rounded, size: 18, color: vrMutedOf(context)),
                            onPressed: () => state.removeSavedDevice(device.id),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 18),
          FilledButton.tonalIcon(
            onPressed: () => state.go(AppScreen.discover),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text('添加 / 切换 Mac'),
          ),
          const SizedBox(height: 10),
          if (connected)
            Card(
              child: ListTile(
                leading: const Icon(Icons.link_off_rounded, color: vrRecording),
                title: const Text('断开这台 Mac', style: TextStyle(color: vrRecording)),
                onTap: () => state.disconnect(),
              ),
            ),
        ],
      ),
    );
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: const LinearGradient(colors: [vrPrimaryLight, vrPrimary]),
                    boxShadow: [
                      BoxShadow(color: vrPrimary.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 12)),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.mic_rounded, color: Colors.white, size: 44),
                      Positioned(
                        right: 10,
                        top: 10,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.laptop_mac_rounded, size: 14, color: vrInk),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              const Center(child: _Pill(text: '遥控器 + 麦克风')),
              const SizedBox(height: 16),
              Text(
                '按住说话，\n字出现在 Mac 上',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.25, color: vrInkOf(context)),
              ),
              const SizedBox(height: 10),
              Text(
                '手机只负责说，Mac 负责写。先在 Mac 上装一个配套 App，两端连上就能用。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.5, color: vrMutedOf(context)),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: vrSurfaceOf(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: vrBorderOf(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('连上后的样子',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: vrInkOf(context))),
                        const Spacer(),
                        const _Pill(text: '延迟因设备而异', color: vrSuccess),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _DeviceDot(icon: Icons.smartphone_rounded, label: '手机'),
                        Icon(Icons.graphic_eq_rounded, color: vrPrimary),
                        _DeviceDot(icon: Icons.laptop_mac_rounded, label: 'Mac'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '录音不进云，文字在本机识别后直接送到光标。',
                      style: TextStyle(fontSize: 11, color: vrMutedOf(context)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(onPressed: () => state.go(AppScreen.permissions), child: const Text('开始设置')),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => state.go(AppScreen.discover),
                child: const Text('我已经装好了 Mac 端'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  @override
  void initState() {
    super.initState();
    widget.state.requestMic();
    widget.state.refreshPermissions();
  }

  Future<void> _requestMic() async {
    await widget.state.requestMic();
  }

  Future<void> _requestBluetooth() => widget.state.requestBluetooth();

  @override
  Widget build(BuildContext context) {
    final mic = widget.state.micGranted;
    return Scaffold(
      appBar: AppBar(title: const Text('还差几个权限')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      Text('第 2 步 / 共 3 步', style: TextStyle(fontSize: 11, color: vrMutedOf(context))),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: 2 / 3,
                            minHeight: 5,
                            backgroundColor: vrBorderOf(context),
                            valueColor: const AlwaysStoppedAnimation(vrPrimary),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text('只开必要的，随时能在系统设置里关掉。', style: TextStyle(fontSize: 13, color: vrMutedOf(context))),
                  const SizedBox(height: 16),
                  _PermissionCard(
                    icon: Icons.mic_none_rounded,
                    title: '麦克风',
                    required: true,
                    granted: mic,
                    description: '收音必需',
                    why: '不给权限，按钮按下去也没有声音。',
                    onTap: mic ? null : _requestMic,
                  ),
                  const SizedBox(height: 10),
                  _PermissionCard(
                    icon: Icons.wifi_tethering_rounded,
                    title: '本地网络',
                    required: false,
                    granted: widget.state.localNetworkGranted,
                    description: 'Android 无需单独授权；iOS 首次访问时询问',
                    why: '发现或连接成功后显示已验证。',
                    onTap: null,
                    pendingLabel: '待验证',
                  ),
                  const SizedBox(height: 10),
                  _PermissionCard(
                    icon: Icons.bluetooth_rounded,
                    title: '蓝牙',
                    required: false,
                    granted: widget.state.bluetoothGranted,
                    description: 'BLE 备用通道',
                    why: '网络不通时改走蓝牙。',
                    onTap: widget.state.bluetoothGranted ? null : _requestBluetooth,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '拒了也没关系：去「设置 › 隐私」里可以重新打开，回来点一下就会变勾选态。',
                    style: TextStyle(fontSize: 11, color: vrMutedOf(context), height: 1.5),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                children: [
                  FilledButton(
                    onPressed: mic ? () => widget.state.go(AppScreen.discover) : null,
                    child: Text(mic ? '下一步' : '麦克风未授权，下一步不可用'),
                  ),
                  TextButton(
                    onPressed: () => widget.state.go(AppScreen.discover),
                    child: const Text('先跳过'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, required this.state});

  final AppState state;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _code;
  final MdnsDiscovery _mdns = MdnsDiscovery();
  final BleScanner _bleScanner = BleScanner();
  List<DiscoveredMac> _nearby = const [];
  List<ScanResult> _bleNearby = const [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: widget.state.host);
    _port = TextEditingController(text: widget.state.port.toString());
    _code = TextEditingController(text: widget.state.code);
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    final fallbackPort = int.tryParse(_port.text.trim()) ?? 8787;
    final parsed = parseHostPort(_host.text, defaultPort: fallbackPort);
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('地址格式不对：IPv6 端口要写成 [地址]:端口')));
      return;
    }
    final ok = await widget.state.connect(
      address: parsed.host,
      newPort: parsed.port ?? fallbackPort,
      newCode: _code.text,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.state.error ?? '连接失败')));
    }
  }

  Future<void> _scanMdns() async {
    setState(() => _scanning = true);
    try {
      final found = await _mdns.discover();
      if (!mounted) return;
      if (found.isNotEmpty) widget.state.markLocalNetworkVerified();
      setState(() => _nearby = found);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('局域网扫描失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _scanBle() async {
    if (!await widget.state.requestBluetooth()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先允许蓝牙权限')));
      }
      return;
    }
    setState(() => _scanning = true);
    try {
      final found = await _bleScanner.scan();
      if (!mounted) return;
      setState(() => _bleNearby = found);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('蓝牙扫描失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _connectBle(BluetoothDevice device) async {
    final ok = await widget.state.connectBle(device, pairingCode: _code.text);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.state.error ?? '蓝牙连接失败')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.state.busy;
    return Scaffold(
      appBar: AppBar(title: const Text('连接 Mac')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              width: 160,
              height: 160,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: vrPrimary.withValues(alpha: 0.06),
                border: Border.all(color: vrPrimary.withValues(alpha: 0.15)),
              ),
              child: const Icon(Icons.radar_rounded, size: 72, color: vrPrimary),
            ),
            const Text('把你的 Mac 连上', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              '新版 Mac：扫码即可（TLS + 设备签名）。旧版 App 或手输配对码：用 Mac 设置页显示的局域网端口（默认 8789）。',
              style: TextStyle(fontSize: 13, color: vrMutedOf(context), height: 1.5),
            ),
            const SizedBox(height: 14),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.wifi_find_rounded),
                    title: const Text('附近的 Mac'),
                    subtitle: Text(_nearby.isEmpty ? '扫描局域网广播，或直接手填 IP' : '发现 ${_nearby.length} 台'),
                    trailing: TextButton(
                      onPressed: _scanning ? null : _scanMdns,
                      child: Text(_scanning ? '扫描中…' : '扫描'),
                    ),
                  ),
                  for (final mac in _nearby)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.laptop_mac_rounded, size: 20),
                      title: Text(mac.name, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(mac.displayAddress, style: const TextStyle(fontSize: 11)),
                      onTap: () {
                        _host.text = mac.host.contains(':') ? '[${mac.host}]' : mac.host;
                        _port.text = (mac.legacyPort ?? mac.port).toString();
                      },
                    ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.bluetooth_rounded),
                    title: const Text('蓝牙备用通道'),
                    subtitle: Text(_bleNearby.isEmpty ? '网络不通时用 BLE 连接' : '发现 ${_bleNearby.length} 台'),
                    trailing: TextButton(
                      onPressed: _scanning ? null : _scanBle,
                      child: const Text('扫描'),
                    ),
                  ),
                  for (final result in _bleNearby)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.bluetooth_searching_rounded, size: 20),
                      title: Text(result.device.platformName.isEmpty ? '未命名设备' : result.device.platformName,
                          style: const TextStyle(fontSize: 13)),
                      subtitle: Text(result.device.remoteId.str, style: const TextStyle(fontSize: 10)),
                      onTap: () => _connectBle(result.device),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => ScanScreen(state: widget.state)),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text('扫码配对'),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _host,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Mac IP', hintText: '192.168.2.18'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '端口'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _code,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(labelText: '配对码', counterText: ''),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: busy ? null : _connect,
              child: busy
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('连接'),
            ),
            const SizedBox(height: 10),
            if (widget.state.error != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration:
                    BoxDecoration(color: vrWarning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                child: Text(widget.state.error!, style: const TextStyle(fontSize: 12, color: VRTokens.warningLabel)),
              ),
            const SizedBox(height: 18),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('连不上时先看这四项',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vrInkOf(context))),
                    const SizedBox(height: 4),
                    Text(
                      '① 手机和 Mac 在同一 Wi-Fi ② Mac 端 App 在运行 ③ 已允许辅助功能 ④ 防火墙没拦 8787。公司 Wi-Fi 常在客户端隔离，这时改用蓝牙或手填 IP。',
                      style: TextStyle(fontSize: 11, color: vrMutedOf(context), height: 1.5),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => widget.state.go(AppScreen.welcome),
              child: const Text('返回欢迎页'),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.state,
  });

  final AppState state;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  double? _pressY;
  bool _cancelled = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final connected = state.connected;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _StatusBar(
              state: state,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                children: [
                  if (connected) ...[
                    ScreenPreviewCard(
                      host: state.host,
                      port: state.port,
                      screenPort: state.screenPort,
                      code: state.code,
                      deviceId: state.screenDeviceId,
                      macName: state.macName,
                      enabled: state.transportLabel != '蓝牙',
                      appState: state,
                      mid: state.deviceMid,
                    ),
                    const SizedBox(height: 10),
                  ],
                  // v1.1: mode + phrases collapse into an on-demand sheet so the
                  // first screen keeps only status / recent result / mic (§04).
                  _ConfigEntry(
                    modeLabel: _currentModeLabel(state),
                    phraseCount: state.quickPhrases.length,
                    onTap: () => _openConfigSheet(context, state),
                  ),
                  if (state.phase == Phase.review && state.pendingText.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    VrReviewCard(
                      initialText: state.pendingText,
                      rawText: state.pendingRaw,
                      latencyMs: state.latencyMs,
                      modeLabel: state.pendingModeLabel,
                      busy: state.busy,
                      onCancel: state.discardPending,
                      onSend: state.sendPending,
                    ),
                  ],
                  if (state.phase == Phase.failed && state.error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: vrWarning.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: vrWarning.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: vrWarning, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child:
                                Text(state.error!, style: const TextStyle(fontSize: 12, color: VRTokens.warningText)),
                          ),
                          TextButton(
                            onPressed: () => _copy(context, state.recentText),
                            child: const Text('复制'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (state.phase == Phase.delivered) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: vrSuccess.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_rounded, color: vrSuccess, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '已出现在 Mac 上 · ${state.latencyMs} ms',
                              style: const TextStyle(fontSize: 12, color: VRTokens.successText),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _copy(context, state.recentText),
                            child: const Text('复制'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (state.phase == Phase.submitted) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: vrPrimary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.arrow_upward_rounded, color: vrPrimary, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '已发送到输入法，上屏结果未确认',
                              style: TextStyle(fontSize: 12, color: vrPrimary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  // v1.1: recognizing state gets explicit in-place feedback (§05).
                  if (state.phase == Phase.recognizing) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: vrPrimary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: vrPrimary.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: vrPrimary),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('正在识别…',
                                    style:
                                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: vrInkOf(context))),
                                const SizedBox(height: 2),
                                Text('在 Mac 上处理，不会上传音频', style: TextStyle(fontSize: 11, color: vrMutedOf(context))),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: state.busy ? null : state.cancelRecognition,
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!connected)
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: vrBorderOf(context).withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          Icon(Icons.link_off_rounded, size: 18, color: vrMutedOf(context)),
                          const SizedBox(width: 8),
                          Expanded(child: Text('还没连上 Mac', style: TextStyle(fontSize: 12, color: vrMutedOf(context)))),
                          TextButton(
                            onPressed: () => state.go(AppScreen.discover),
                            child: const Text('去连接'),
                          ),
                        ],
                      ),
                    ),
                  if (connected) ...[
                    const SizedBox(height: 10),
                    _MacControlCard(state: state),
                  ],
                ],
              ),
            ),
            if (state.phase == Phase.listening && state.partialText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
                child: Text(
                  '“${state.partialText}”',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: vrPrimary, height: 1.4),
                ),
              ),
            if (state.phase == Phase.listening)
              Padding(
                padding: const EdgeInsets.fromLTRB(40, 0, 40, 6),
                child: VrLevelBar(value: state.level),
              ),
            if (state.phase == Phase.listening)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${state.elapsedLabel} / 1:00 · 上滑取消',
                  style: const TextStyle(fontSize: 11, color: vrRecording),
                ),
              ),
            VrRecordButton(
              listening: state.phase == Phase.listening,
              enabled: state.connected && state.phase != Phase.recognizing && state.phase != Phase.review,
              level: state.level,
              onDown: _handleDown,
              onMove: _handleMove,
              onUp: _handleUp,
              onCancel: _handleCancel,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _handleDown(PointerDownEvent event) {
    final state = widget.state;
    if (!state.connected ||
        state.phase == Phase.listening ||
        state.phase == Phase.recognizing ||
        state.phase == Phase.review) {
      return;
    }
    _pressY = event.position.dy;
    _cancelled = false;
    HapticFeedback.mediumImpact();
    state.startRecording();
  }

  void _handleMove(PointerMoveEvent event) {
    if (_pressY == null || widget.state.phase != Phase.listening || _cancelled) {
      return;
    }
    if (event.position.dy - _pressY! < -64) {
      _cancelled = true;
      widget.state.markSwipeCancel();
      HapticFeedback.mediumImpact();
    }
  }

  void _handleUp(PointerUpEvent event) {
    if (_pressY == null) return;
    _pressY = null;
    widget.state.stopRecording(cancel: _cancelled);
  }

  void _handleCancel(PointerCancelEvent event) {
    if (_pressY == null) return;
    _pressY = null;
    widget.state.stopRecording(cancel: true);
  }

  void _copy(BuildContext context, String text) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
  }

  String _currentModeLabel(AppState state) {
    for (final option in textModeOptions) {
      if (option.id == state.textMode) return option.label;
    }
    return textModeOptions.isEmpty ? '输入模式' : textModeOptions.first.label;
  }

  void _openConfigSheet(BuildContext context, AppState state) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: vrSurfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(VRTokens.radiusSheet)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('输入模式与短语',
                  style: TextStyle(
                    fontSize: VRTokens.fontTitle,
                    fontWeight: FontWeight.w600,
                    color: vrInkOf(sheetContext),
                  )),
              const SizedBox(height: 12),
              VrModeSelector(
                options: [
                  for (final option in textModeOptions)
                    VrModeOption(id: option.id, label: option.label, hint: option.hint),
                ],
                selectedId: state.textMode,
                onSelect: state.setTextMode,
                confirmMode: state.confirmMode,
                onConfirmChanged: state.setConfirmMode,
              ),
              if (state.quickPhrases.isNotEmpty) ...[
                const SizedBox(height: 10),
                VrQuickPhrases(
                  phrases: state.quickPhrases.take(6).toList(),
                  busy: state.busy,
                  onTap: state.sendQuickPhrase,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact entry chip that opens the mode/phrase sheet (§04 on-demand layer).
class _ConfigEntry extends StatelessWidget {
  const _ConfigEntry({
    required this.modeLabel,
    required this.phraseCount,
    required this.onTap,
  });

  final String modeLabel;
  final int phraseCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(VRTokens.radiusCard),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: vrSurfaceOf(context),
          borderRadius: BorderRadius.circular(VRTokens.radiusCard),
          border: Border.all(color: vrBorderOf(context)),
        ),
        child: Row(
          children: [
            const Icon(Icons.tune_rounded, size: 18, color: vrPrimary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('模式与短语', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: vrInkOf(context))),
                  const SizedBox(height: 2),
                  Text(
                    '$modeLabel · $phraseCount 条快捷短语',
                    style: TextStyle(fontSize: 11, color: vrMutedOf(context)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(Icons.keyboard_arrow_up_rounded, size: 20, color: vrMutedOf(context)),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state.phase) {
      Phase.connected => ('已连接', vrSuccess),
      Phase.listening => ('正在收音', vrRecording),
      Phase.recognizing => (state.textMode == 'raw' || state.textMode == 'punctuation' ? '正在识别' : 'AI 处理中', vrPrimary),
      Phase.review => ('待确认', vrPrimary),
      Phase.delivered => ('已上屏', vrSuccess),
      Phase.submitted => ('已发送到输入法', vrPrimary),
      Phase.failed => ('上屏失败', vrWarning),
      Phase.connecting => ('正在连接', vrWarning),
      Phase.disconnected => ('未连接', vrMutedOf(context)),
    };
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          VrStatusPill(label: label, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.macName.isEmpty ? '未连接 Mac' : state.macName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: vrMutedOf(context)),
            ),
          ),
          if (state.phase == Phase.listening) ...[
            Text(state.elapsedLabel, style: const TextStyle(fontSize: 12, color: vrRecording)),
            const SizedBox(width: 8),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: vrMutedOf(context).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              !state.connected
                  ? '未连接'
                  : '${state.client.backend == 'B' ? 'B · 输入法' : 'A · 本地'} · ${state.transportLabel} · ${state.client.codecLabel.toUpperCase()}',
              style: TextStyle(fontSize: 11, color: vrMutedOf(context)),
            ),
          ),
        ],
      ),
    );
  }
}

bool _canSelectInputField(AppState state) {
  if (state.frontEditable || !state.connected) return false;
  return switch (state.frontFocusReason) {
    'no_accessibility' || 'secure_input' || 'no_app' => false,
    _ => true,
  };
}

class _MacControlCard extends StatefulWidget {
  const _MacControlCard({required this.state});

  final AppState state;

  @override
  State<_MacControlCard> createState() => _MacControlCardState();
}

class _MacControlCardState extends State<_MacControlCard> {
  bool _expanded = false;

  Future<void> _run(BuildContext context, int subtype, {Map<String, dynamic> args = const {}}) async {
    final result = await widget.state.sendQuickCommand(subtype, args: args);
    if (!context.mounted) return;
    final isAppSwitch = CommandSubtype.isAppSwitch(subtype);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result.message),
      duration: Duration(seconds: isAppSwitch ? 2 : 3),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final enabled =
        state.connected && !state.controlBusy && state.phase != Phase.listening && state.phase != Phase.recognizing;

    Widget action(String label, String shortcut, IconData icon, int subtype, {Map<String, dynamic> args = const {}}) {
      return Expanded(
        child: _QuickAction(
          label: label,
          shortcut: shortcut,
          icon: icon,
          enabled: enabled,
          onTap: () => _run(context, subtype, args: args),
        ),
      );
    }

    Widget gap() => const SizedBox(width: 8);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
      decoration: BoxDecoration(
        color: vrSurfaceOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: vrBorderOf(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.laptop_mac_rounded, size: 17, color: vrPrimary),
              const SizedBox(width: 8),
              const Text('Mac 快捷控制', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(_expanded ? '收起' : '全部控制', style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(
              state.frontApp.isEmpty ? '等待 Mac 当前 App' : '当前 App：${state.frontApp}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (state.frontApp.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    state.frontEditable ? Icons.edit_rounded : Icons.warning_amber_rounded,
                    size: 12,
                    color: state.frontEditable ? vrSuccess : vrWarning,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      macFocusStatusText(state),
                      key: const Key('macFocusStatus'),
                      style: TextStyle(fontSize: 10, color: state.frontEditable ? vrSuccess : vrWarning),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_canSelectInputField(state))
                    SizedBox(
                      height: 24,
                      child: TextButton(
                        key: const Key('selectInputField'),
                        onPressed: state.controlBusy ? null : () => _run(context, CommandSubtype.activateFocus),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 24),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('选输入框', style: TextStyle(fontSize: 10)),
                      ),
                    ),
                ],
              ),
            ),
          if (state.frontFocus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Text(
                '焦点：${state.frontFocus}',
                style: TextStyle(fontSize: 10, color: vrMutedOf(context)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                action('上一个 App', '⌘⇧Tab', Icons.keyboard_tab_rounded, CommandSubtype.previousApp),
                gap(),
                action('下一个 App', '⌘Tab', Icons.swap_horiz_rounded, CommandSubtype.nextApp),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                action('回车发送', '↵', Icons.keyboard_return_rounded, CommandSubtype.returnKey),
                gap(),
                action('撤销', '⌘Z', Icons.undo_rounded, CommandSubtype.undo),
              ],
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  action('下一个窗口', '⌘`', Icons.web_asset_rounded, CommandSubtype.nextWindow),
                  gap(),
                  action('Shift+回车', '⇧↵', Icons.keyboard_return_rounded, CommandSubtype.shiftReturn),
                  gap(),
                  action('删除', '⌫', Icons.backspace_rounded, CommandSubtype.backspace, args: const {'count': 1}),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  action('上一个输入框', '⇧Tab', Icons.keyboard_tab_rounded, CommandSubtype.focusPrevious),
                  gap(),
                  action('下一个输入框', 'Tab', Icons.keyboard_tab_rounded, CommandSubtype.focusNext),
                  gap(),
                  action('首个输入框', '聚焦', Icons.center_focus_strong_rounded, CommandSubtype.activateFocus),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  action('全选', '⌘A', Icons.select_all_rounded, CommandSubtype.selectAll),
                  gap(),
                  action('取消会话', 'Esc', Icons.close_rounded, CommandSubtype.cancel),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.label,
    required this.shortcut,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String shortcut;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: enabled ? onTap : null,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 68),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        side: BorderSide(color: vrBorderOf(context)),
        backgroundColor: vrSurfaceOf(context),
        foregroundColor: vrInkOf(context),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: enabled ? vrPrimary : vrMutedOf(context)),
          const SizedBox(height: 5),
          Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w500), maxLines: 1),
          const SizedBox(height: 2),
          Text(shortcut, style: TextStyle(fontSize: 9, color: vrMutedOf(context)), maxLines: 1),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? vrMutedOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: TextStyle(fontSize: 10, color: c)),
    );
  }
}

class _DeviceDot extends StatelessWidget {
  const _DeviceDot({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: vrSurfaceOf(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: vrBorderOf(context)),
          ),
          child: Icon(icon, color: vrInkOf(context)),
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 10, color: vrMutedOf(context))),
      ],
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.title,
    required this.required,
    required this.granted,
    required this.description,
    required this.why,
    this.onTap,
    this.pendingLabel,
  });

  final IconData icon;
  final String title;
  final bool required;
  final bool granted;
  final String description;
  final String why;
  final VoidCallback? onTap;
  final String? pendingLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: vrSurfaceOf(context),
        borderRadius: BorderRadius.circular(VRTokens.radiusCard),
        border: Border.all(color: vrBorderOf(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: (granted ? vrSuccess : vrPrimary).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: granted ? vrSuccess : vrPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: vrInkOf(context))),
                    if (required) ...[
                      const SizedBox(width: 6),
                      const _Pill(text: '必需', color: vrRecording),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(description, style: TextStyle(fontSize: 11, color: vrMutedOf(context))),
                const SizedBox(height: 4),
                Text(why, style: TextStyle(fontSize: 10, color: vrMutedOf(context), height: 1.45)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (granted)
            const Icon(Icons.check_circle_rounded, color: vrSuccess, size: 20)
          else if (pendingLabel != null && onTap == null)
            Text(pendingLabel!, style: TextStyle(fontSize: 11, color: vrMutedOf(context)))
          else
            TextButton(
              onPressed: onTap,
              child: Text(required ? '允许' : '开启'),
            ),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state, this.embedded = false});

  final AppState state;
  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _code;
  late final TextEditingController _translateLang;
  late final TextEditingController _phrase;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: widget.state.host);
    _port = TextEditingController(text: widget.state.port.toString());
    _code = TextEditingController(text: widget.state.code);
    _translateLang = TextEditingController(text: widget.state.translateLang);
    _phrase = TextEditingController();
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _code.dispose();
    _translateLang.dispose();
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _pushClipboard(AppState state) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('手机剪贴板是空的')));
      }
      return;
    }
    final ok = await state.sendClipboardToMac(text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? '已写入 Mac 剪贴板' : (state.error ?? '写入失败')),
    ));
  }

  Future<void> _pullClipboard(AppState state) async {
    final text = await state.fetchMacClipboard();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(state.error ?? 'Mac 剪贴板是空的'),
      ));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('已复制 Mac 剪贴板：${text.length > 24 ? '${text.substring(0, 24)}…' : text}'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final recognitionStatus = !state.connected
        ? '未连接'
        : state.client.backend == 'B'
            ? '已启用'
            : state.client.model == '已加载'
                ? '使用中'
                : '模型未就绪';
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('设置')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.embedded) ...[
              const VrSectionTitle('设置', large: true),
              const SizedBox(height: 12),
            ],
            const VrSectionTitle('连接'),
            const SizedBox(height: 8),
            TextField(controller: _host, decoration: const InputDecoration(labelText: 'Mac IP')),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '端口'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _code,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(labelText: '配对码', counterText: ''),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: state.busy
                  ? null
                  : () async {
                      final fallbackPort = int.tryParse(_port.text.trim()) ?? 8787;
                      final parsed = parseHostPort(_host.text, defaultPort: fallbackPort);
                      if (parsed == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('地址格式不对：IPv6 端口要写成 [地址]:端口')),
                        );
                        return;
                      }
                      final ok = await state.connect(
                        address: parsed.host,
                        newPort: parsed.port ?? fallbackPort,
                        newCode: _code.text,
                      );
                      if (ok && context.mounted && !widget.embedded) {
                        Navigator.of(context).pop();
                      }
                    },
              child: Text(state.busy ? '连接中…' : '保存并重连'),
            ),
            const SizedBox(height: 18),
            const VrSectionTitle('识别'),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                title: Text(state.client.backend == 'B' ? '输入法通道' : 'Mac 端识别'),
                subtitle: Text(state.client.backend == 'B' ? '音频写入虚拟声卡，上屏结果需自行确认' : '音频不出局域网，在 Mac 上识别'),
                trailing: Text(
                  recognitionStatus,
                  style: TextStyle(
                    fontSize: 11,
                    color: recognitionStatus == '模型未就绪' || recognitionStatus == '未连接' ? vrMuted : vrPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            const VrSectionTitle('文本处理'),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    dense: true,
                    title: const Text('实时识别预览', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('录音时显示临时识别结果；松手后仍以最终识别为准', style: TextStyle(fontSize: 11)),
                    value: state.livePreview,
                    onChanged: (value) => state.setLivePreview(value),
                  ),
                  SwitchListTile(
                    dense: true,
                    title: const Text('确认后发送', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('识别完成后先在手机上编辑确认', style: TextStyle(fontSize: 11)),
                    value: state.confirmMode,
                    onChanged: (value) => state.setConfirmMode(value),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: TextField(
                      controller: _translateLang,
                      decoration: const InputDecoration(labelText: '翻译目标语言', isDense: true),
                      onSubmitted: state.setTranslateLang,
                      onTapOutside: (_) => state.setTranslateLang(_translateLang.text),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Wrap(
                      spacing: 6,
                      children: [
                        for (final lang in const ['English', '日本語', '한국어'])
                          ActionChip(
                            label: Text(lang, style: const TextStyle(fontSize: 11)),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              state.setTranslateLang(lang);
                              _translateLang.text = lang;
                            },
                          ),
                      ],
                    ),
                  ),
                  if (state.quickPhrases.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final phrase in state.quickPhrases)
                            InputChip(
                              label: Text(phrase, style: const TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                              onDeleted: () => state.removeQuickPhrase(phrase),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _phrase,
                            decoration: const InputDecoration(labelText: '添加快捷短语', isDense: true),
                            onSubmitted: (value) {
                              state.addQuickPhrase(value);
                              _phrase.clear();
                            },
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            state.addQuickPhrase(_phrase.text);
                            _phrase.clear();
                          },
                          child: const Text('添加'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text('AI 模式需要在 Mac 端设置里配置服务地址与 API Key；没有配置时直接输入原文。',
                style: TextStyle(fontSize: 10, color: vrMutedOf(context))),
            const SizedBox(height: 18),
            const VrSectionTitle('隐私'),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    dense: true,
                    title: const Text('保存识别历史', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('关闭后新的识别不再写入手机；已有记录保留', style: TextStyle(fontSize: 11)),
                    value: state.saveHistory,
                    onChanged: (value) => state.setSaveHistory(value),
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.cleaning_services_rounded, size: 20),
                    title: const Text('清理 30 天前的历史', style: TextStyle(fontSize: 13)),
                    onTap: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await state.pruneHistory();
                      messenger.showSnackBar(
                        const SnackBar(content: Text('已清理 30 天前的记录')),
                      );
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.delete_sweep_rounded, size: 20, color: vrRecording),
                    title: const Text('清空全部历史', style: TextStyle(fontSize: 13, color: vrRecording)),
                    onTap: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await state.clearHistory();
                      messenger.showSnackBar(
                        const SnackBar(content: Text('已清空历史记录')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text('AI 文本处理与屏幕共享的开关都在 Mac 端；手机音频只在局域网内传输，不上传云端。',
                style: TextStyle(fontSize: 10, color: vrMutedOf(context))),
            const SizedBox(height: 18),
            const VrSectionTitle('剪贴板'),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.upload_rounded, size: 20),
                    title: const Text('手机剪贴板 → Mac', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('通过已认证的局域网通道写入 Mac 剪贴板', style: TextStyle(fontSize: 11)),
                    onTap: () => _pushClipboard(state),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.download_rounded, size: 20),
                    title: const Text('Mac 剪贴板 → 手机', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('读取并复制到手机，方便转发', style: TextStyle(fontSize: 11)),
                    onTap: () => _pullClipboard(state),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const SizedBox(height: 18),
            Center(child: Text('语音遥控 1.1.0 · 自用版', style: TextStyle(fontSize: 10, color: vrMutedOf(context)))),
          ],
        ),
      ),
    );
  }
}
