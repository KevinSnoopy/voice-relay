import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../screen/screen_client.dart';
import 'theme.dart';
import 'tokens.dart';

/// Inline screen preview on the main page. It owns one ScreenClient/WebRTC
/// renderer and keeps itself alive while the surrounding HomeScreen rebuilds.
class ScreenPreviewCard extends StatefulWidget {
  const ScreenPreviewCard({
    super.key,
    required this.host,
    required this.port,
    required this.screenPort,
    required this.code,
    this.deviceId,
    required this.macName,
    required this.enabled,
    this.mid,
  });

  final String host;
  final int port;
  final int screenPort;
  final String code;
  final String? deviceId;
  final String macName;
  final bool enabled;
  final String? mid;

  @override
  State<ScreenPreviewCard> createState() => _ScreenPreviewCardState();
}

class _ScreenPreviewCardState extends State<ScreenPreviewCard> with AutomaticKeepAliveClientMixin<ScreenPreviewCard>, WidgetsBindingObserver {
  ScreenClient? _client;
  RTCVideoRenderer? _renderer;
  final TransformationController _zoom = TransformationController();
  bool _busy = false;
  bool _active = false;
  String? _error;
  int _autoRetries = 0;

  bool get _canStart => widget.enabled && widget.host.isNotEmpty;

  @override
  bool get wantKeepAlive => _active;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_active) return;
    // iOS/Android suspend sockets in the background; re-establish the screen
    // session so the preview does not come back black.
    final client = _client;
    final needsRecovery = client == null || !client.connected || client.error != null || client.state?.state == 'stopped';
    if (needsRecovery) {
      unawaited(_restart());
    }
  }

  Future<void> _restart() async {
    if (_busy) return;
    await _disposeSession();
    if (!mounted) return;
    setState(() {
      _active = false;
      _error = null;
    });
    await _start();
  }

  /// Network changes / ICE failures surface as client errors; retry twice with
  /// a short backoff before leaving the manual restart button to the user.
  void _scheduleAutoRetry() {
    if (!_active || _autoRetries >= 2) return;
    _autoRetries += 1;
    final delay = Duration(seconds: 2 * _autoRetries);
    Future<void>.delayed(delay, () {
      if (!mounted || !_active || _busy) return;
      unawaited(_restart());
    });
  }

  @override
  void didUpdateWidget(covariant ScreenPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_active && (oldWidget.host != widget.host || oldWidget.port != widget.port || oldWidget.code != widget.code)) {
      unawaited(_stop());
    }
  }

  void _onClient() {
    if (!mounted) return;
    final stream = _client?.remoteStream;
    final renderer = _renderer;
    if (stream != null && renderer != null && renderer.srcObject != stream) {
      renderer.srcObject = stream;
    }
    if (_client?.error != null && _client!.error != _error) {
      _error = _client!.error;
      _scheduleAutoRetry();
    }
    final screenState = _client?.state?.state;
    if (screenState == 'blocked_blacklist') {
      _error = '当前 App 在屏幕共享屏蔽列表中，已保持上一帧';
    } else if (screenState == 'stopped') {
      final reason = _client?.state?.reason;
      _error = reason == 'timeout' ? '共享已到时长上限，自动停止' : '共享已停止';
    } else if (screenState == 'live' || screenState == 'paused' || screenState == 'paused_secure') {
      if (_error == '共享已到时长上限，自动停止' || _error == '共享已停止') {
        _error = null;
      }
    }
    setState(() {});
  }

  Future<void> _start() async {
    if (_busy || _active) return;
    if (!_canStart) {
      setState(() => _error = '请先通过局域网连接 Mac');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final renderer = RTCVideoRenderer();
      await renderer.initialize();
      final client = ScreenClient(
        host: widget.host,
        port: widget.screenPort,
        code: widget.code,
        mid: widget.mid,
        deviceId: widget.deviceId,
      );
      client.addListener(_onClient);
      if (!mounted) {
        await renderer.dispose();
        client.dispose();
        return;
      }
      setState(() {
        _renderer = renderer;
        _client = client;
      });
      await client.connect();
      await client.start();
      client.requestWindows();
      if (!mounted) return;
      setState(() {
        _active = true;
        _busy = false;
        _autoRetries = 0;
      });
    } catch (error) {
      await _disposeSession();
      if (mounted) {
        setState(() {
          _busy = false;
          _active = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _stop() async {
    await _disposeSession();
    if (mounted) {
      setState(() {
        _active = false;
        _busy = false;
        _error = null;
      });
    }
  }

  Future<void> _disposeSession() async {
    final client = _client;
    _client = null;
    client?.removeListener(_onClient);
    if (client != null) {
      try {
        await client.stop();
      } catch (_) {}
      client.dispose();
    }
    final renderer = _renderer;
    _renderer = null;
    await renderer?.dispose();
    _zoom.value = Matrix4.identity();
  }

  Future<void> _showTouchpad(ScreenClient client) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VRTokens.screenSurface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _TouchpadSheet(client: client),
    );
  }

  Future<void> _showWindows() async {
    final client = _client;
    if (client == null) return;
    client.requestWindows();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VRTokens.screenSurface,
      showDragHandle: true,
      builder: (context) {
        return AnimatedBuilder(
          animation: client,
          builder: (context, _) {
            final windows = client.windows;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '切换窗口',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '手动选择后会暂停“跟随输入光标”，可在预览卡片里重新打开。',
                      style: TextStyle(color: VRTokens.screenTextMuted, fontSize: 11),
                    ),
                    const SizedBox(height: 10),
                    if (windows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: windows.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, color: VRTokens.screenBorder),
                          itemBuilder: (context, index) {
                            final window = windows[index];
                            final thumb = client.thumbnails[window.id];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: _Thumb(data: thumb, selected: window.current),
                              title: Text(
                                window.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 13),
                              ),
                              subtitle: Text(
                                '${window.app} · ${window.width}×${window.height}${window.current ? ' · 正在共享' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: VRTokens.screenTextMuted, fontSize: 11),
                              ),
                              onTap: () {
                                client.switchWindow(window.id);
                                Navigator.of(context).pop();
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_disposeSession());
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final client = _client;
    final renderer = _renderer;
    final stream = client?.remoteStream;
    final state = client?.state;
    final follow = state?.follow ?? true;
    final paused = state?.paused ?? false;
    final control = state?.control ?? false;
    final title = state?.title?.isNotEmpty == true ? state!.title! : (state?.app?.isNotEmpty == true ? state!.app! : widget.macName);

    if (!_active) {
      return _CompactIdleCard(
        busy: _busy,
        error: _error,
        canStart: _canStart,
        onStart: _start,
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: VRTokens.screenPanel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _active ? VRTokens.screenAccent : vrBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (stream != null && renderer != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: () {
                      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.2;
                      _zoom.value = zoomed
                          ? Matrix4.identity()
                          : (Matrix4.identity()
                            ..setEntry(0, 0, 3.0)
                            ..setEntry(1, 1, 3.0));
                    },
                    child: InteractiveViewer(
                      transformationController: _zoom,
                      minScale: 1.0,
                      maxScale: 5.0,
                      boundaryMargin: const EdgeInsets.all(40),
                      clipBehavior: Clip.hardEdge,
                      child: RTCVideoView(
                        renderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                        mirror: false,
                      ),
                    ),
                  )
                else
                  const Center(
                    child: Text('等待画面…', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ),
                if (_active)
                  Positioned(
                    left: 10,
                    top: 10,
                    child: _Badge(text: title, icon: Icons.screen_share_outlined),
                  ),
                if (_active)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: _Badge(
                      text: follow ? '跟随光标' : '已锁定',
                      icon: follow ? Icons.my_location_rounded : Icons.lock_outline_rounded,
                      color: follow ? VRTokens.emerald : VRTokens.amber,
                    ),
                  ),
                if (_active && paused)
                  Positioned(
                    left: 10,
                    right: 10,
                    top: 44,
                    child: Center(
                      child: _Badge(
                        text: state?.state == 'paused_secure' ? '检测到密码输入 · 画面已暂停' : '画面已暂停',
                        icon: Icons.pause_circle_filled_rounded,
                        color: VRTokens.amber,
                      ),
                    ),
                  ),
                if (_active && _error != null)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xCC7F1D1D),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _error!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 10),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_active)
            Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              color: VRTokens.screenSurface,
              child: Row(
                children: [
                  const Text(
                    '只看不控 · 双指放大',
                    style: TextStyle(color: VRTokens.screenTextMuted, fontSize: 10),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '跟随输入光标',
                    onPressed: client == null ? null : () => client.setFollow(!follow),
                    icon: Icon(
                      follow ? Icons.my_location_rounded : Icons.lock_outline_rounded,
                      size: 18,
                      color: follow ? VRTokens.emerald : VRTokens.screenTextMuted,
                    ),
                  ),
                  IconButton(
                    tooltip: paused ? '继续共享' : '暂停画面',
                    onPressed: client == null ? null : () => paused ? client.resume() : client.pause(),
                    icon: Icon(
                      paused ? Icons.play_circle_outline_rounded : Icons.pause_circle_outline_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                  if (control)
                    IconButton(
                      tooltip: '触控板',
                      onPressed: client == null ? null : () => _showTouchpad(client),
                      icon: const Icon(Icons.touch_app_rounded, size: 18, color: Colors.white),
                    ),
                  IconButton(
                    tooltip: '切换窗口',
                    onPressed: client == null ? null : _showWindows,
                    icon: const Icon(Icons.window_rounded, size: 18, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: '停止共享',
                    onPressed: _busy ? null : _stop,
                    icon: const Icon(Icons.stop_circle_outlined, size: 18, color: VRTokens.danger),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TouchpadSheet extends StatefulWidget {
  const _TouchpadSheet({required this.client});

  final ScreenClient client;

  @override
  State<_TouchpadSheet> createState() => _TouchpadSheetState();
}

class _TouchpadSheetState extends State<_TouchpadSheet> {
  Offset _lastDrag = Offset.zero;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '触控板',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '向上滚动',
                  onPressed: () => widget.client.mouse(type: 'scroll', dy: -60),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white70),
                ),
                IconButton(
                  tooltip: '向下滚动',
                  onPressed: () => widget.client.mouse(type: 'scroll', dy: 60),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70),
                ),
              ],
            ),
            const Text(
              '轻点 = 点击 · 滑动 = 移动光标 · 长按拖动 = 按住鼠标',
              style: TextStyle(color: VRTokens.screenTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 10),
            Container(
              height: 300,
              decoration: BoxDecoration(
                color: VRTokens.screenPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: VRTokens.screenBorder),
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) => widget.client.mouse(
                  type: 'move',
                  dx: details.delta.dx * 1.6,
                  dy: details.delta.dy * 1.6,
                ),
                onTap: () => widget.client.mouse(type: 'click'),
                onLongPressStart: (_) {
                  _lastDrag = Offset.zero;
                  widget.client.mouse(type: 'down');
                },
                onLongPressMoveUpdate: (details) {
                  final delta = details.offsetFromOrigin - _lastDrag;
                  _lastDrag = details.offsetFromOrigin;
                  widget.client.mouse(type: 'move', dx: delta.dx * 1.2, dy: delta.dy * 1.2);
                },
                onLongPressEnd: (_) => widget.client.mouse(type: 'up'),
                child: const Center(
                  child: Icon(Icons.touch_app_rounded, size: 34, color: Colors.white24),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '需要在 Mac 设置 › 语音 › 屏幕共享里开启「允许手机控制鼠标」。',
              style: TextStyle(color: VRTokens.screenTextMuted, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactIdleCard extends StatelessWidget {
  const _CompactIdleCard({
    required this.busy,
    required this.error,
    required this.canStart,
    required this.onStart,
  });

  final bool busy;
  final String? error;
  final bool canStart;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final hasError = error != null && error!.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: vrSurfaceOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: vrBorderOf(context)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: vrPrimary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.monitor_rounded, color: vrPrimary, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '屏幕共享',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: vrInkOf(context)),
                ),
                const SizedBox(height: 2),
                Text(
                  busy
                      ? '正在连接…'
                      : hasError
                          ? error!
                          : (canStart ? '只看不控 · 点击开启' : '先通过局域网连接 Mac'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: hasError ? vrRecording : vrMutedOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (busy)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            FilledButton.tonal(
              onPressed: canStart ? onStart : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size(58, 34),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              child: Text(hasError ? '重试' : '开启', style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.icon, this.color = Colors.white});

  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 210),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xCC111827),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.data, required this.selected});

  final Uint8List? data;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      height: 45,
      decoration: BoxDecoration(
        color: VRTokens.screenBorder,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: selected ? VRTokens.emerald : VRTokens.screenRail),
      ),
      clipBehavior: Clip.antiAlias,
      child: data == null
          ? const Icon(Icons.window_rounded, color: VRTokens.screenTextSubtle, size: 20)
          : Image.memory(data!, fit: BoxFit.cover, gaplessPlayback: true),
    );
  }
}
