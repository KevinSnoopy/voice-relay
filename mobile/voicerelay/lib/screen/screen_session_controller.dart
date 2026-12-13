import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'screen_client.dart';

/// Owns the screen signaling session and video renderer for both the inline
/// preview and the fullscreen route. The fullscreen page must never start or
/// dispose a session itself: both pages show the same Mac stream.
class ScreenSessionController extends ChangeNotifier with WidgetsBindingObserver {
  ScreenSessionController({
    required this.host,
    required this.port,
    required this.code,
    this.deviceId,
    this.mid,
    this.macName = '',
    ScreenClient Function()? clientFactory,
    RTCVideoRenderer Function()? rendererFactory,
  })  : _clientFactory = clientFactory,
        _rendererFactory = rendererFactory ?? RTCVideoRenderer.new {
    WidgetsBinding.instance.addObserver(this);
  }

  final ScreenClient Function()? _clientFactory;
  final RTCVideoRenderer Function() _rendererFactory;

  String host;
  int port;
  String code;
  String? deviceId;
  String? mid;
  String macName;

  ScreenClient? _client;
  RTCVideoRenderer? _renderer;
  bool _active = false;
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  int _autoRetries = 0;
  int _generation = 0;
  Timer? _retryTimer;

  ScreenClient? get client => _client;
  RTCVideoRenderer? get renderer => _renderer;
  ScreenState? get state => _client?.state;
  bool get active => _active;
  bool get busy => _busy;
  bool get isDisposed => _disposed;
  String? get error => _error;
  bool get canStart => host.isNotEmpty && port > 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_active || _disposed) return;
    final client = _client;
    final needsRecovery =
        client == null || !client.connected || client.error != null || client.state?.state == 'stopped';
    if (needsRecovery) unawaited(restart());
  }

  Future<void> start() async {
    if (_busy || _active || _disposed) return;
    if (!canStart) {
      _error = host.isEmpty ? '请先通过局域网连接 Mac' : '屏幕共享端口无效';
      notifyListeners();
      return;
    }
    _busy = true;
    _error = null;
    final generation = _generation;
    notifyListeners();

    RTCVideoRenderer? renderer;
    ScreenClient? client;
    try {
      renderer = _rendererFactory();
      await renderer.initialize();
      if (_disposed || generation != _generation) {
        await renderer.dispose();
        return;
      }
      client = _clientFactory?.call() ??
          ScreenClient(
            host: host,
            port: port,
            code: code,
            mid: mid,
            deviceId: deviceId,
          );
      client.addListener(_onClient);
      if (_disposed) {
        client.removeListener(_onClient);
        client.dispose();
        await renderer.dispose();
        return;
      }
      _renderer = renderer;
      _client = client;
      await client.connect();
      // Once registered, _disposeSession owns these objects. A stop/restart
      // may already have disposed them while connect() was awaiting.
      if (_disposed || generation != _generation) return;
      await client.start();
      if (_disposed || generation != _generation) return;
      client.requestWindows();
      _active = true;
      _busy = false;
      _autoRetries = 0;
      _attachStream();
      notifyListeners();
    } catch (error) {
      final wasRegistered = client != null && identical(_client, client);
      if (wasRegistered) {
        client.removeListener(_onClient);
        _client = null;
        _renderer = null;
      }
      if (!wasRegistered && !_disposed && generation == _generation) {
        client?.removeListener(_onClient);
        client?.dispose();
        await renderer?.dispose();
      }
      if (_disposed || generation != _generation) return;
      if (wasRegistered) {
        client.dispose();
        await renderer?.dispose();
      }
      _active = false;
      _busy = false;
      _error = error.toString();
      notifyListeners();
    }
  }

  Future<void> restart() async {
    if (_busy || _disposed) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _disposeSession();
    if (_disposed) return;
    _active = false;
    _error = null;
    notifyListeners();
    await start();
  }

  Future<void> stop() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    await _disposeSession();
    if (_disposed) return;
    _active = false;
    _busy = false;
    _error = null;
    notifyListeners();
  }

  /// Called when the saved connection changes. The old stream is stopped; the
  /// user explicitly starts sharing with the new Mac from the preview card.
  Future<void> resetForNewConnection({
    required String host,
    required int port,
    required String code,
    String? deviceId,
    String? mid,
    String macName = '',
  }) async {
    this.host = host;
    this.port = port;
    this.code = code;
    this.deviceId = deviceId;
    this.mid = mid;
    this.macName = macName;
    _autoRetries = 0;
    await stop();
  }

  void _onClient() {
    if (_disposed) return;
    _attachStream();
    final client = _client;
    if (client == null) return;
    if (client.error != null && client.error != _error) {
      _error = client.error;
      _scheduleAutoRetry();
    }
    final screenState = client.state?.state;
    if (screenState == 'blocked_blacklist') {
      _error = '当前 App 在屏幕共享屏蔽列表中，已保持上一帧';
    } else if (screenState == 'stopped') {
      final reason = client.state?.reason;
      _error = reason == 'timeout' ? '共享已到时长上限，自动停止' : '共享已停止';
    } else if (screenState == 'live' || screenState == 'paused' || screenState == 'paused_secure') {
      if (_error == '共享已到时长上限，自动停止' || _error == '共享已停止') {
        _error = null;
      }
    }
    notifyListeners();
  }

  void _attachStream() {
    final renderer = _renderer;
    final stream = _client?.remoteStream;
    if (renderer != null && stream != null && renderer.srcObject != stream) {
      renderer.srcObject = stream;
    }
  }

  void _scheduleAutoRetry() {
    if (!_active || _autoRetries >= 2 || _disposed) return;
    _autoRetries += 1;
    final delay = Duration(seconds: 2 * _autoRetries);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (!_active || _busy || _disposed) return;
      unawaited(restart());
    });
  }

  Future<void> _disposeSession() async {
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    final client = _client;
    final renderer = _renderer;
    // Clear references before awaiting teardown. Both pages must stop using the
    // renderer immediately; otherwise a rebuild could draw a disposed object.
    _client = null;
    _renderer = null;
    if (!_disposed) notifyListeners();
    client?.removeListener(_onClient);
    if (client != null) {
      try {
        client.stop();
      } catch (_) {}
      client.dispose();
    }
    await renderer?.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _retryTimer?.cancel();
    unawaited(_disposeSession());
    super.dispose();
  }
}
