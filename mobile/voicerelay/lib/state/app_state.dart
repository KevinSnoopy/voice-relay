import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/recorder.dart';
import '../protocol/client.dart';
import '../protocol/wire.dart';
import '../services/status_notifications.dart';
import '../transport/tls_pinning.dart';
import 'device_identity.dart';
import 'history_entry.dart';
import 'legacy_code_store.dart';
import 'saved_device.dart';
import '../transport/ble_transport.dart';

enum Phase { disconnected, connecting, connected, listening, recognizing, review, delivered, submitted, failed }

/// Text modes mirror the Mac TextMode enum (docs: AI is optional, raw always works).
const List<TextModeOption> textModeOptions = <TextModeOption>[
  TextModeOption('raw', '极速输入', '原文直接注入'),
  TextModeOption('auto', '智能场景', '按 Mac 前台 App 自动选择'),
  TextModeOption('punctuation', '智能标点', '本地补标点、断句'),
  TextModeOption('polish', 'AI 润色', '表达更自然'),
  TextModeOption('work', '正式表达', '适合工作场景'),
  TextModeOption('programmer', '程序员模式', '保留技术术语'),
  TextModeOption('translate', '翻译模式', '翻译后输入'),
  TextModeOption('summarize', '总结要点', '整理为要点列表'),
  TextModeOption('polishTranslate', '润色+翻译', '先润色再翻译'),
  TextModeOption('command', '语音命令', '说「切换到 VS Code」「撤销」等'),
];

class TextModeOption {
  const TextModeOption(this.id, this.label, this.hint);
  final String id;
  final String label;
  final String hint;
}

enum AppScreen { welcome, permissions, discover, home }

class QuickCommandResult {
  const QuickCommandResult({required this.ok, required this.message, required this.subtype});

  final bool ok;
  final String message;
  final int subtype;
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  final VoiceRelayClient client;
  final MicRecorder recorder;
  final StatusNotifications _notifications = StatusNotifications();
  bool _statusNotificationStarted = false;

  Phase phase = Phase.disconnected;
  AppScreen screen = AppScreen.welcome;
  String host = '';
  int port = 8787;
  String code = '';
  String deviceMid = '';
  String macName = '';
  String transportLabel = '局域网';
  String bleDeviceId = '';
  String frontApp = '';
  String frontBundle = '';
  String frontFocus = '';
  bool frontEditable = true;
  String recentText = '';
  List<HistoryEntry> history = <HistoryEntry>[];
  List<SavedDevice> savedDevices = <SavedDevice>[];
  int latencyMs = 0;
  int level = 0;
  String? error;
  String? notice;
  bool busy = false;
  bool controlBusy = false;
  bool micGranted = false;
  bool localNetworkGranted = false;
  bool bluetoothGranted = false;
  bool cameraGranted = false;
  bool permissionsLoaded = false;
  DateTime? recentAt;
  DateTime? startedAt;
  String textMode = 'raw';
  bool confirmMode = false;
  bool livePreview = true;
  bool saveHistory = true;
  String translateLang = 'English';
  String pendingText = '';
  String? pendingRaw;
  String? pendingMode;

  String? get pendingModeLabel {
    final id = pendingMode;
    if (id == null) return null;
    for (final option in textModeOptions) {
      if (option.id == id) return option.label;
    }
    return null;
  }

  String partialText = '';
  List<String> quickPhrases = <String>['收到，我看一下。', '好的，马上处理。', '我在开会，稍后回复。'];

  DeviceIdentity? _identity;
  Timer? _ticker;
  bool _cancelBySwipe = false;
  bool _recordingStarting = false;
  _PendingStop? _pendingStop;
  bool _disposed = false;

  String? frontFocusReason;
  int? frontFieldCount;
  int? frontFocusedIndex;

  bool get connected => client.isConnected;
  bool get recordingStarting => _recordingStarting;
  String? get screenDeviceId => client.pairedDeviceId.isEmpty ? null : client.pairedDeviceId;
  int get screenPort => client.screenPort > 0 ? client.screenPort : port + VoiceRelayClient.legacyScreenPortOffset;

  AppState({VoiceRelayClient? injectedClient, MicRecorder? injectedRecorder})
      : client = injectedClient ?? VoiceRelayClient(),
        recorder = injectedRecorder ?? MicRecorder() {
    WidgetsBinding.instance.addObserver(this);
    client.onLevel = (value) {
      level = value;
      notifyListeners();
    };
    client.onPartial = (text) {
      if (phase != Phase.listening) return;
      partialText = text;
      notifyListeners();
    };
    client.onFrontApp = (app, bundle, focus, editable, {reason, fieldCount, focusedIndex}) {
      frontApp = app;
      frontBundle = bundle;
      frontFocus = focus;
      frontEditable = editable;
      frontFocusReason = reason;
      frontFieldCount = fieldCount;
      frontFocusedIndex = focusedIndex;
      notifyListeners();
    };
    client.onState = (_, __) => notifyListeners();
    client.onDisconnected = () {
      _ticker?.cancel();
      _ticker = null;
      _recordingStarting = false;
      _pendingStop = null;
      startedAt = null;
      level = 0;
      partialText = '';
      _clearFrontFocus();
      unawaited(_resetRecording());
      _statusNotificationStarted = false;
      unawaited(_notifications.hide());
      if (phase != Phase.disconnected) {
        phase = Phase.disconnected;
        error = '连接中断了，先检查 Mac 端是否在运行';
        notifyListeners();
      }
    };
    client.onError = (message) {
      error = message;
      notifyListeners();
    };
    unawaited(refreshPermissions());
  }

  void _clearFrontFocus() {
    frontApp = '';
    frontBundle = '';
    frontFocus = '';
    frontEditable = false;
    frontFocusReason = null;
    frontFieldCount = null;
    frontFocusedIndex = null;
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    host = prefs.getString('host') ?? '';
    port = prefs.getInt('port') ?? 8787;
    // v1 pairing codes are bearer secrets; migrate any value left in
    // SharedPreferences by older builds into the platform keystore.
    final legacyPrefsCode = prefs.getString('code');
    final secureCode = await LegacyCodeStore.loadActiveCode();
    if (legacyPrefsCode != null && legacyPrefsCode.isNotEmpty) {
      if (secureCode == null) {
        await LegacyCodeStore.saveActiveCode(legacyPrefsCode);
      }
      await prefs.remove('code');
    }
    code = secureCode ?? legacyPrefsCode ?? '';
    deviceMid = prefs.getString('deviceMid') ?? '';
    if (deviceMid.isEmpty) {
      deviceMid = 'flutter-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
      await prefs.setString('deviceMid', deviceMid);
    }
    bleDeviceId = prefs.getString('bleDevice') ?? '';
    recentText = prefs.getString('recentText') ?? '';
    textMode = prefs.getString('textMode') ?? 'raw';
    confirmMode = prefs.getBool('confirmMode') ?? false;
    livePreview = prefs.getBool('livePreview') ?? true;
    saveHistory = prefs.getBool('saveHistory') ?? true;
    translateLang = prefs.getString('translateLang') ?? 'English';
    final storedPhrases = prefs.getString('quickPhrases');
    if (storedPhrases != null && storedPhrases.isNotEmpty) {
      try {
        final value = jsonDecode(storedPhrases);
        if (value is List) {
          quickPhrases = value.whereType<String>().toList();
        }
      } catch (_) {}
    }
    history = HistoryEntry.decodeList(prefs.getString('history'));
    savedDevices = SavedDevice.decodeList(prefs.getString('savedDevices'));
    await _migrateLegacyDeviceCodes(prefs);
    if (host.isNotEmpty) {
      screen = AppScreen.home;
    }
    notifyListeners();
  }

  /// Older builds serialized v1 codes inside `savedDevices`. Move them into the
  /// keystore, hydrate them into memory for reconnects, and rewrite the list
  /// without plaintext codes.
  Future<void> _migrateLegacyDeviceCodes(SharedPreferences prefs) async {
    final stored = await LegacyCodeStore.loadDeviceCodes();
    var changed = false;
    for (final device in savedDevices) {
      if (device.code.isNotEmpty) {
        stored[device.id] = device.code;
        changed = true;
      }
    }
    if (changed) {
      await LegacyCodeStore.saveDeviceCodes(stored);
      await prefs.setString('savedDevices', SavedDevice.encodeList(savedDevices));
    }
    savedDevices =
        savedDevices.map((device) => device.isV2 ? device : device.copyWith(code: stored[device.id] ?? '')).toList();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshPermissions());
    }
  }

  void go(AppScreen next) {
    screen = next;
    notifyListeners();
  }

  Future<bool> connect({String? address, int? newPort, String? newCode, String? name}) async {
    host = (address ?? host).trim();
    port = newPort ?? port;
    code = (newCode ?? code).trim();
    if (host.isEmpty) {
      error = '请填写 Mac 的 IP 地址';
      notifyListeners();
      return false;
    }
    if (port < 1 || port > 65535) {
      error = '端口必须在 1 到 65535 之间';
      notifyListeners();
      return false;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      error = '配对码是 6 位数字';
      notifyListeners();
      return false;
    }
    await _resetRecording();
    busy = true;
    error = null;
    _clearFrontFocus();
    phase = Phase.connecting;
    notifyListeners();
    try {
      await client.connect(host: host, port: port, code: code, name: name ?? '语音遥控', mid: deviceMid);
      await client.enableOpus();
      macName = client.macName;
      transportLabel = client.transportName;
      phase = Phase.connected;
      screen = AppScreen.home;
      markLocalNetworkVerified();
      unawaited(_requestNotificationPermission());
      _syncStatusNotification();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('host', host);
      await prefs.setInt('port', port);
      await LegacyCodeStore.saveActiveCode(code);
      await prefs.remove('code');
      await _rememberDevice(host: host, port: port, code: code, name: macName);
      return true;
    } catch (e) {
      phase = Phase.disconnected;
      error = e.toString();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> connectBle(BluetoothDevice device, {String? pairingCode}) async {
    final chosenCode = (pairingCode ?? code).trim();
    if (!RegExp(r'^\d{6}$').hasMatch(chosenCode)) {
      error = '配对码是 6 位数字';
      notifyListeners();
      return false;
    }
    if (!await requestBluetooth()) {
      error = '蓝牙权限未开启，无法连接';
      notifyListeners();
      return false;
    }
    await _resetRecording();
    busy = true;
    error = null;
    _clearFrontFocus();
    phase = Phase.connecting;
    notifyListeners();
    final transport = BleTransport(device: device);
    try {
      await transport.connect();
      await client.connectWith(transport, code: chosenCode, name: '语音遥控', label: '蓝牙', mid: deviceMid);
      await client.enableOpus();
      code = chosenCode;
      macName = client.macName;
      transportLabel = '蓝牙';
      bleDeviceId = device.remoteId.str;
      phase = Phase.connected;
      screen = AppScreen.home;
      unawaited(_requestNotificationPermission());
      _syncStatusNotification();
      final prefs = await SharedPreferences.getInstance();
      await LegacyCodeStore.saveActiveCode(code);
      await prefs.remove('code');
      await prefs.setString('bleDevice', bleDeviceId);
      return true;
    } catch (e) {
      error = e.toString();
      phase = Phase.disconnected;
      await transport.close();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    await _resetRecording();
    await client.close();
    _statusNotificationStarted = false;
    unawaited(_notifications.hide());
    phase = Phase.disconnected;
    screen = AppScreen.discover;
    notifyListeners();
  }

  Future<void> _requestNotificationPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Permission.notification.request();
    } catch (_) {}
  }

  void _syncStatusNotification() {
    if (!StatusNotifications.supported) return;
    if (!connected) {
      if (_statusNotificationStarted) {
        _statusNotificationStarted = false;
        unawaited(_notifications.hide());
      }
      return;
    }
    final mac = macName.isEmpty ? 'Mac' : macName;
    final (String title, String text) = switch (phase) {
      Phase.listening => ('正在收音…', '松手后自动识别并输入 Mac'),
      Phase.recognizing => ('正在识别…', '在 Mac 上处理，不会上传音频'),
      Phase.review => ('等待确认', '打开 VoiceRelay 检查发送内容'),
      _ => ('已连接 $mac', '按住手机说话，字会出现在 Mac 上'),
    };
    if (!_statusNotificationStarted) {
      _statusNotificationStarted = true;
      unawaited(_notifications.start(title, text));
    } else {
      unawaited(_notifications.update(title, text));
    }
  }

  Future<void> _rememberDevice(
      {required String host, required int port, required String code, String name = ''}) async {
    if (host.isEmpty) return;
    final device = SavedDevice(host: host, port: port, code: code, name: name.isEmpty ? host : name);
    final codes = await LegacyCodeStore.loadDeviceCodes();
    codes[device.id] = code;
    await LegacyCodeStore.saveDeviceCodes(codes);
    await _upsertSavedDevice(device);
  }

  /// Keeps one record per device, newest first, bounded to the last 10.
  Future<void> _upsertSavedDevice(SavedDevice device) async {
    savedDevices.removeWhere((item) => item.id == device.id);
    savedDevices.insert(0, device);
    if (savedDevices.length > 10) {
      savedDevices = savedDevices.sublist(0, 10);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('savedDevices', SavedDevice.encodeList(savedDevices));
    notifyListeners();
  }

  Future<bool> connectSaved(SavedDevice device) {
    if (device.isV2) return _connectV2(device);
    return connect(address: device.host, newPort: device.port, newCode: device.code, name: device.name);
  }

  Future<DeviceIdentity?> _ensureIdentity() async {
    if (_identity != null) return _identity;
    try {
      _identity = await DeviceIdentity.loadOrCreate();
      return _identity;
    } catch (e) {
      error = '本机安全存储不可用，无法建立设备身份：$e';
      notifyListeners();
      return null;
    }
  }

  Future<bool> _connectV2(SavedDevice device) async {
    final identity = await _ensureIdentity();
    final fingerprint = device.fingerprint;
    if (identity == null) return false;
    if (fingerprint == null || fingerprint.isEmpty) {
      error = '这条设备记录缺少证书指纹，请重新扫码配对';
      notifyListeners();
      return false;
    }
    await _resetRecording();
    busy = true;
    error = null;
    _clearFrontFocus();
    phase = Phase.connecting;
    notifyListeners();
    try {
      final winner = await _pickAddress(device.orderedAddresses, fingerprint);
      if (winner == null) {
        throw RelayException('连不上 ${device.label} 的任何一个地址');
      }
      final credentials = V2Credentials(
        fingerprint: fingerprint,
        publicKeyBase64: identity.publicKeyBase64,
        name: '语音遥控',
        deviceId: device.deviceId,
        signAuth: (mid, challenge) => identity.signAuth(mid: mid, challenge: challenge),
        pairProof: (secret, mid, challenge) => identity.pairProof(secret: secret, mid: mid, challenge: challenge),
      );
      await client.connectV2(
        host: winner.host,
        port: winner.port,
        credentials: credentials,
        name: '语音遥控',
        mid: deviceMid,
      );
      await client.enableOpus();
      macName = client.macName;
      transportLabel = client.transportName;
      host = winner.host;
      port = winner.port;
      phase = Phase.connected;
      screen = AppScreen.home;
      markLocalNetworkVerified();
      unawaited(_requestNotificationPermission());
      _syncStatusNotification();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('host', host);
      await prefs.setInt('port', port);
      await prefs.remove('code');
      await _rememberConnected(device, winner);
      return true;
    } catch (e) {
      phase = Phase.disconnected;
      error = e.toString();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Scan-to-pair v2: the secret is single-use, so only one full handshake is
  /// attempted after a TLS reachability probe picks the address.
  Future<bool> pairScannedV2({
    required String host,
    required int port,
    required String fingerprint,
    required String secret,
    required List<SavedAddress> addresses,
    String name = '',
  }) async {
    final identity = await _ensureIdentity();
    if (identity == null) return false;
    await _resetRecording();
    busy = true;
    error = null;
    _clearFrontFocus();
    phase = Phase.connecting;
    notifyListeners();
    try {
      final primary = SavedAddress(
        host: host,
        port: port,
        family: host.contains(':') ? 'ipv6' : 'ipv4',
        scope: host.contains('%') ? 'linkLocal' : null,
      );
      final all = <SavedAddress>[primary, ...addresses];
      final dedup = <SavedAddress>[];
      for (final address in all) {
        if (!dedup.any((item) => item.host == address.host && item.port == address.port)) {
          dedup.add(address);
        }
      }
      final winner = await _pickAddress(dedup, fingerprint);
      if (winner == null) {
        throw RelayException('连不上二维码里的地址，请确认手机与 Mac 在同一网络');
      }
      final credentials = V2Credentials(
        fingerprint: fingerprint,
        publicKeyBase64: identity.publicKeyBase64,
        name: '语音遥控',
        pairSecretBase64Url: secret,
        signAuth: (mid, challenge) => identity.signAuth(mid: mid, challenge: challenge),
        pairProof: (secret, mid, challenge) => identity.pairProof(secret: secret, mid: mid, challenge: challenge),
      );
      await client.connectV2(
        host: winner.host,
        port: winner.port,
        credentials: credentials,
        name: '语音遥控',
        mid: deviceMid,
      );
      await client.enableOpus();
      final deviceId = client.pairedDeviceId;
      if (deviceId.isEmpty) throw RelayException('配对失败：没有拿到设备 ID');
      macName = client.macName;
      transportLabel = client.transportName;
      host = winner.host;
      port = winner.port;
      final device = SavedDevice(
        host: winner.host,
        port: winner.port,
        code: '',
        name: name.isNotEmpty ? name : client.macName,
        deviceId: deviceId,
        fingerprint: fingerprint,
        addresses: dedup,
        lastGood: winner.host,
      );
      await _upsertSavedDevice(device);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('host', host);
      await prefs.setInt('port', port);
      await prefs.remove('code');
      code = '';
      phase = Phase.connected;
      screen = AppScreen.home;
      markLocalNetworkVerified();
      unawaited(_requestNotificationPermission());
      _syncStatusNotification();
      return true;
    } catch (e) {
      phase = Phase.disconnected;
      error = e.toString();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _rememberConnected(SavedDevice original, SavedAddress winner) => _upsertSavedDevice(
        original.copyWith(host: winner.host, port: winner.port, code: '', lastGood: winner.host),
      );

  /// Probes addresses in plan order: last good, then IPv6 (GUA/ULA) with IPv4
  /// joining after 250 ms, then link-local. Total budget is 8 seconds.
  Future<SavedAddress?> _pickAddress(List<SavedAddress> addresses, String fingerprint) async {
    if (addresses.isEmpty) return null;
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    final probed = <String>{};
    bool fresh(SavedAddress address) => probed.add('${address.host}:${address.port}');

    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      return left.isNegative ? Duration.zero : left;
    }

    Future<bool> probe(SavedAddress address) async {
      final budget = remaining();
      if (budget == Duration.zero) return false;
      final expected = normalizeCertificateFingerprint(fingerprint);
      if (expected.isEmpty) return false;
      final timeout = budget < const Duration(seconds: 2) ? budget : const Duration(seconds: 2);
      try {
        final target = await _probeHost(address.host);
        final socket = await SecureSocket.connect(
          target,
          address.port,
          timeout: timeout,
          onBadCertificate: (certificate) => certificateMatchesFingerprint(certificate, expected),
        );
        // A platform-trusted certificate never reaches onBadCertificate, so
        // verify the pinned fingerprint again after the handshake.
        if (!certificateMatchesFingerprint(socket.peerCertificate, expected)) {
          socket.destroy();
          return false;
        }
        await socket.close();
        return true;
      } catch (_) {
        return false;
      }
    }

    final first = addresses.first;
    if (fresh(first) && await probe(first)) return first;

    final groups = groupAddressProbes(addresses);
    final v6 = groups.ipv6.where(fresh).toList();
    final v4 = groups.ipv4.where(fresh).toList();
    final link = groups.linkLocal.where(fresh).toList();
    final completer = Completer<SavedAddress?>();
    final timer = Timer(remaining(), () {
      if (!completer.isCompleted) completer.complete(null);
    });

    Future<void> run(List<SavedAddress> group, Duration delay) async {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      for (final address in group) {
        if (completer.isCompleted) return;
        if (await probe(address) && !completer.isCompleted) {
          completer.complete(address);
          return;
        }
      }
    }

    unawaited(run(v6, Duration.zero));
    unawaited(run(v4, const Duration(milliseconds: 250)));
    unawaited(run(link, const Duration(seconds: 2)));
    final winner = await completer.future;
    timer.cancel();
    if (winner != null) return winner;
    return null;
  }

  /// The QR carries the Mac's interface zone (`%en0`), which does not exist on
  /// Android (`wlan0`). Rewrite it to a local IPv6-capable interface before
  /// connecting, otherwise every link-local probe fails on Android.
  Future<String> _probeHost(String host) async {
    final zoneIndex = host.indexOf('%');
    if (zoneIndex < 0) return host;
    final bare = host.substring(0, zoneIndex);
    final preferred = host.substring(zoneIndex + 1);
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv6,
        includeLinkLocal: true,
      );
      NetworkInterface? match;
      for (final interface in interfaces) {
        if (interface.name == preferred) {
          match = interface;
          break;
        }
      }
      if (match == null) {
        for (final interface in interfaces) {
          if (interface.addresses.any((address) => address.isLinkLocal)) {
            match = interface;
            break;
          }
        }
      }
      if (match != null) return '$bare%${match.name}';
    } catch (_) {}
    return host;
  }

  Future<void> removeSavedDevice(String id) async {
    savedDevices = savedDevices.where((item) => item.id != id).toList();
    final codes = await LegacyCodeStore.loadDeviceCodes();
    if (codes.remove(id) != null) {
      await LegacyCodeStore.saveDeviceCodes(codes);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('savedDevices', SavedDevice.encodeList(savedDevices));
    notifyListeners();
  }

  Future<bool> requestMic() async {
    micGranted = await recorder.ensurePermission();
    notifyListeners();
    return micGranted;
  }

  Future<bool> requestLocalNetwork() async {
    notifyListeners();
    return localNetworkGranted;
  }

  void markLocalNetworkVerified() {
    localNetworkGranted = true;
    notifyListeners();
  }

  Future<bool> requestBluetooth() async {
    if (kIsWeb) {
      bluetoothGranted = false;
      notifyListeners();
      return false;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      final scan = await _requestPermission(Permission.bluetoothScan);
      final connect = await _requestPermission(Permission.bluetoothConnect);
      bluetoothGranted = scan && connect;
    } else {
      bluetoothGranted = await _requestPermission(Permission.bluetooth);
    }
    notifyListeners();
    return bluetoothGranted;
  }

  Future<bool> requestCamera() async {
    cameraGranted = await _requestPermission(Permission.camera);
    notifyListeners();
    return cameraGranted;
  }

  Future<void> refreshPermissions() async {
    micGranted = await _hasPermission(Permission.microphone);
    cameraGranted = await _hasPermission(Permission.camera);
    localNetworkGranted = connected || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
    if (kIsWeb) {
      bluetoothGranted = false;
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      final scan = await _hasPermission(Permission.bluetoothScan);
      final connect = await _hasPermission(Permission.bluetoothConnect);
      bluetoothGranted = scan && connect;
    } else {
      bluetoothGranted = await _hasPermission(Permission.bluetooth);
    }
    if (_disposed) return;
    permissionsLoaded = true;
    notifyListeners();
  }

  Future<bool> _hasPermission(Permission permission) async {
    try {
      return (await permission.status).isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestPermission(Permission permission) async {
    try {
      return (await permission.request()).isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<void> startRecording() async {
    if (!connected ||
        _recordingStarting ||
        phase == Phase.listening ||
        phase == Phase.recognizing ||
        phase == Phase.review) {
      return;
    }
    _recordingStarting = true;
    _pendingStop = null;
    _cancelBySwipe = false;
    error = null;
    notice = null;
    level = 0;
    partialText = '';
    try {
      client.startStream(livePreview: livePreview);
      await recorder.start((Uint8List chunk) => client.sendPcm(chunk));
      if (!connected) {
        await recorder.stop();
        return;
      }
      startedAt = DateTime.now();
      phase = Phase.listening;
      _syncStatusNotification();
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        final start = startedAt;
        if (start == null) return;
        if (DateTime.now().difference(start).inSeconds >= 60) {
          stopRecording();
        } else {
          notifyListeners();
        }
      });
      notifyListeners();
      final pendingStop = _pendingStop;
      if (pendingStop != null) {
        final cancel = pendingStop == _PendingStop.cancel || _cancelBySwipe;
        _pendingStop = null;
        _recordingStarting = false;
        await stopRecording(cancel: cancel);
      }
    } catch (e) {
      await recorder.stop();
      startedAt = null;
      _pendingStop = null;
      if (connected) phase = Phase.connected;
      error = '无法开始录音：$e';
    } finally {
      _recordingStarting = false;
    }
    notifyListeners();
  }

  void markSwipeCancel() {
    _cancelBySwipe = true;
  }

  Future<void> stopRecording({bool cancel = false}) async {
    if (_recordingStarting) {
      final requested = cancel || _cancelBySwipe ? _PendingStop.cancel : _PendingStop.stop;
      // Cancellation is stronger than an ordinary release if both arrive.
      if (_pendingStop != _PendingStop.cancel) _pendingStop = requested;
      return;
    }
    if (phase != Phase.listening) return;
    _ticker?.cancel();
    _ticker = null;
    await recorder.stop();
    startedAt = null;
    partialText = '';
    if (!connected) {
      phase = Phase.disconnected;
      error = '连接中断了，先检查 Mac 端是否在运行';
      notifyListeners();
      return;
    }
    if (cancel || _cancelBySwipe) {
      await client.cancelStream();
      phase = connected ? Phase.connected : Phase.disconnected;
      _syncStatusNotification();
      notifyListeners();
      return;
    }
    phase = Phase.recognizing;
    _syncStatusNotification();
    notifyListeners();
    try {
      final result = await client.stopStream(
        mode: textMode,
        lang: textMode == 'translate' ? translateLang : null,
        inject: !confirmMode,
      );
      if (!connected) {
        phase = Phase.disconnected;
        error = '连接中断了，先检查 Mac 端是否在运行';
        notifyListeners();
        return;
      }
      if (result.path == 'confirm') {
        if (result.text.isNotEmpty) {
          pendingText = result.text;
          pendingRaw = result.raw;
          pendingMode = result.mode;
          latencyMs = result.ms;
          recentAt = DateTime.now();
          phase = Phase.review;
          error = null;
        } else {
          phase = Phase.connected;
          error = humanReason('empty_text');
        }
        _syncStatusNotification();
        notifyListeners();
        return;
      }
      if (result.path == 'command') {
        latencyMs = result.ms;
        if (result.ok) {
          phase = Phase.delivered;
          notice = result.text.isEmpty ? '命令已执行' : result.text;
          error = null;
        } else {
          phase = Phase.failed;
          error = humanReason(result.reason ?? 'command_not_recognized');
        }
        notifyListeners();
        return;
      }
      final imeSubmitted = result.path == 'ime' && result.reason == 'ime_unconfirmed';
      if (result.text.isNotEmpty) recentText = result.text;
      await _recordHistory(result);
      latencyMs = result.ms;
      recentAt = DateTime.now();
      phase = result.ok ? Phase.delivered : (imeSubmitted ? Phase.submitted : Phase.failed);
      error = result.ok || imeSubmitted ? null : humanReason(result.reason);
      final prefs = await SharedPreferences.getInstance();
      if (recentText.isNotEmpty) {
        await prefs.setString('recentText', recentText);
      }
    } catch (e) {
      if (e is RecognitionCancelled) {
        // The user cancelled; fall back to idle without an error banner.
        phase = connected ? Phase.connected : Phase.disconnected;
        error = null;
        _syncStatusNotification();
        notifyListeners();
        return;
      }
      phase = connected ? Phase.failed : Phase.disconnected;
      error = connected ? e.toString() : '连接中断了，先检查 Mac 端是否在运行';
    }
    _syncStatusNotification();
    notifyListeners();
  }

  Future<void> _recordHistory(RelayResult result) async {
    final text = result.text.trim();
    if (text.isEmpty || !saveHistory) return;
    final now = DateTime.now();
    final entry = HistoryEntry(
      id: '${now.microsecondsSinceEpoch}',
      at: now,
      text: text,
      ok: result.ok,
      ms: result.ms,
      path: result.path,
      reason: result.reason,
      app: frontApp.isEmpty ? null : frontApp,
    );
    history.insert(0, entry);
    if (history.length > 100) {
      history = history.sublist(0, 100);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('history', HistoryEntry.encodeList(history));
    notifyListeners();
  }

  /// Confirm mode: inject the reviewed (possibly edited) text at the Mac cursor.
  Future<void> sendPending([String? edited]) async {
    final text = (edited ?? pendingText).trim();
    if (text.isEmpty) return;
    if (!connected) {
      error = '连接断了，先重连再发送';
      phase = Phase.disconnected;
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    try {
      await client.injectText(text);
      pendingText = '';
      pendingRaw = null;
      pendingMode = null;
      recentText = text;
      recentAt = DateTime.now();
      await _recordHistory(RelayResult(ok: true, text: text, ms: 0, len: text.length, path: 'confirm'));
      phase = Phase.delivered;
      error = null;
    } catch (e) {
      phase = Phase.failed;
      error = '发送失败：$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void discardPending() {
    if (phase != Phase.review) return;
    pendingText = '';
    pendingRaw = null;
    pendingMode = null;
    phase = connected ? Phase.connected : Phase.disconnected;
    notice = '已取消本次输入';
    notifyListeners();
  }

  /// Cancel an in-flight recognition: the Mac drops the utterance and the
  /// phone returns to the idle state instead of waiting for the timeout (v1.1).
  Future<void> cancelRecognition() async {
    if (phase != Phase.recognizing) return;
    await client.cancelRecognition();
    if (phase != Phase.recognizing) return;
    phase = connected ? Phase.connected : Phase.disconnected;
    error = null;
    notice = '已取消这次输入';
    _syncStatusNotification();
    notifyListeners();
  }

  /// Re-send a stored history entry to the Mac cursor.
  Future<void> reinjectHistory(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (!connected) {
      error = '还没连上 Mac';
      notifyListeners();
      return;
    }
    try {
      await client.injectText(trimmed);
      recentText = trimmed;
      recentAt = DateTime.now();
      await _recordHistory(RelayResult(ok: true, text: trimmed, ms: 0, len: trimmed.length, path: 'confirm'));
      phase = Phase.delivered;
      notice = '已重新输入到 Mac';
      error = null;
    } catch (e) {
      phase = Phase.failed;
      error = '重新输入失败：$e';
    }
    notifyListeners();
  }

  Future<void> setTextMode(String mode) async {
    textMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('textMode', mode);
    notifyListeners();
  }

  Future<void> setConfirmMode(bool enabled) async {
    confirmMode = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('confirmMode', enabled);
    notifyListeners();
  }

  Future<void> setLivePreview(bool enabled) async {
    livePreview = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('livePreview', enabled);
    notifyListeners();
  }

  Future<void> setTranslateLang(String lang) async {
    translateLang = lang.trim().isEmpty ? 'English' : lang.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('translateLang', translateLang);
    notifyListeners();
  }

  Future<void> addQuickPhrase(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || quickPhrases.contains(trimmed)) return;
    quickPhrases.add(trimmed);
    await _persistQuickPhrases();
  }

  Future<void> removeQuickPhrase(String text) async {
    quickPhrases.remove(text);
    await _persistQuickPhrases();
  }

  Future<void> _persistQuickPhrases() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('quickPhrases', jsonEncode(quickPhrases));
    notifyListeners();
  }

  /// Inject a preset phrase at the Mac cursor (quick phrases).
  Future<void> sendQuickPhrase(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (!connected) {
      error = '还没连上 Mac';
      notifyListeners();
      return;
    }
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await client.injectText(trimmed);
      recentText = trimmed;
      recentAt = DateTime.now();
      phase = Phase.delivered;
      notice = '已发送短语';
      error = null;
    } catch (e) {
      phase = Phase.failed;
      error = '发送短语失败：$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Cross-device clipboard: put phone clipboard text on the Mac pasteboard.
  Future<bool> sendClipboardToMac(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (!connected) {
      error = '还没连上 Mac';
      notifyListeners();
      return false;
    }
    try {
      final ack = await client.sendCommand(CommandSubtype.clipboardSetText, args: <String, dynamic>{'text': trimmed});
      final ok = ack['ok'] == true;
      if (!ok) error = '写入失败：${ack['code'] ?? '未知错误'}';
      return ok;
    } catch (e) {
      error = '写入失败：$e';
      return false;
    } finally {
      notifyListeners();
    }
  }

  /// Cross-device clipboard: fetch the Mac pasteboard text.
  Future<String?> fetchMacClipboard() async {
    if (!connected) {
      error = '还没连上 Mac';
      notifyListeners();
      return null;
    }
    try {
      final ack = await client.sendCommand(CommandSubtype.clipboardGetText);
      if (ack['ok'] == true) {
        return ack['detail'] as String?;
      }
      error = ack['code'] == 'clipboard_empty' ? 'Mac 剪贴板是空的' : '读取失败：${ack['code'] ?? ''}';
      return null;
    } catch (e) {
      error = '读取失败：$e';
      return null;
    } finally {
      notifyListeners();
    }
  }

  Future<void> setSaveHistory(bool enabled) async {
    saveHistory = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('saveHistory', enabled);
    notifyListeners();
  }

  Future<void> pruneHistory({int days = 30}) async {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    history = history.where((entry) => entry.at.isAfter(cutoff)).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('history', HistoryEntry.encodeList(history));
    notifyListeners();
  }

  Future<void> clearHistory() async {
    history = <HistoryEntry>[];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('history');
    notifyListeners();
  }

  Future<void> deleteHistory(String id) async {
    history = history.where((entry) => entry.id != id).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('history', HistoryEntry.encodeList(history));
    notifyListeners();
  }

  Future<void> sendCommand(int subtype, {Map<String, dynamic> args = const {}}) async {
    try {
      final ack = await client.sendCommand(subtype, args: args);
      notice = ack['ok'] == true ? '已发送' : '没发出去：${ack['code'] ?? ''}';
    } catch (e) {
      notice = '没发出去：$e';
    }
    notifyListeners();
  }

  Future<QuickCommandResult> sendQuickCommand(int subtype, {Map<String, dynamic> args = const {}}) async {
    if (!connected) {
      final result = QuickCommandResult(ok: false, message: '未连接 Mac', subtype: subtype);
      notice = result.message;
      notifyListeners();
      return result;
    }
    if (controlBusy) {
      return QuickCommandResult(ok: false, message: '正在处理上一条命令', subtype: subtype);
    }
    controlBusy = true;
    notice = '正在发送…';
    notifyListeners();
    var result = QuickCommandResult(ok: false, message: '操作失败', subtype: subtype);
    final isAppSwitch = CommandSubtype.isAppSwitch(subtype);
    try {
      final ack = await client.sendCommand(
        subtype,
        args: args,
        timeout: Duration(seconds: isAppSwitch || subtype == CommandSubtype.activateFocus ? 8 : 4),
      );
      final detail = ack['detail'] as String?;
      final ok = ack['ok'] == true;
      final message = ok ? (detail ?? '操作完成') : '操作失败：${detail ?? ack['code'] ?? '未知错误'}';
      result = QuickCommandResult(ok: ok, message: message, subtype: subtype);
      notice = message;
    } catch (e) {
      result = QuickCommandResult(ok: false, message: '操作失败：$e', subtype: subtype);
      notice = result.message;
    } finally {
      if (isAppSwitch) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      controlBusy = false;
      notifyListeners();
    }
    return result;
  }

  String get elapsedLabel {
    final start = startedAt;
    if (start == null) return '0:00';
    final seconds = DateTime.now().difference(start).inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  static String humanReason(String? reason) {
    switch (reason) {
      case 'no_accessibility':
        return 'Mac 没拿到辅助功能权限；请在 Mac 上授权后重试';
      case 'no_focus':
        return '当前没有可输入的位置';
      case 'secure_input':
        return '密码框不支持语音输入';
      case 'direct_injection_failed':
        return '这个输入框不支持直接写入，文字已保留';
      case 'focus_changed':
        return '输入过程中 Mac 前台窗口变了，请重新按一次';
      case 'ai_not_configured':
        return 'AI 未配置，已按原文输入';
      case 'command_not_recognized':
        return '没听清命令，请再说一次（例如「切换到 VS Code」）';
      case 'app_not_found':
        return '没找到这个 App，请先打开或换个别名';
      case 'asr_not_ready':
        return 'Mac 端识别引擎还没准备好';
      case 'empty_audio':
      case 'empty_text':
        return '没有识别到文字，再说一次';
      case 'timeout':
        return '识别超时，没拿到文字';
      case 'asr_failed':
        return 'Mac 识别失败，请再试一次';
      case 'ime_unconfirmed':
        return '已发送到输入法，上屏结果未确认';
      default:
        return reason ?? '上屏失败';
    }
  }

  Future<void> _resetRecording() async {
    _ticker?.cancel();
    _ticker = null;
    _recordingStarting = false;
    _pendingStop = null;
    _cancelBySwipe = false;
    startedAt = null;
    level = 0;
    try {
      await recorder.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    recorder.dispose();
    client.close();
    super.dispose();
  }
}

enum _PendingStop { stop, cancel }
