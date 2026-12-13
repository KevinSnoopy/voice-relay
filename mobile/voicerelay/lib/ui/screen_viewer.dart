import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../protocol/wire.dart';
import '../screen/screen_client.dart';
import '../screen/screen_session_controller.dart';
import '../state/app_state.dart';
import 'focus_status.dart';
import 'screen_floating_controls.dart';
import 'screen_focus_gestures.dart';
import 'screen_point_mapper.dart';
import 'tokens.dart';

/// 深色弹出菜单里的文字样式。菜单底色是 [VRTokens.screenSurface]，
/// 必须显式指定浅色，否则会继承浅色主题的 onSurface 变成深底深字。
const WidgetStateProperty<TextStyle?> _menuLabelStyle = WidgetStatePropertyAll(
  TextStyle(color: VRTokens.screenTextBright, fontSize: 14),
);

/// 顶栏一行的高度与外边距。状态胶囊挂在这一行的正下方，
/// 用同一套常量推导，不写死绝对坐标。
const double _chromeHeight = 48;
const double _chromeMargin = 8;
const double _belowTopBarGap = 6;

/// 顶部动作组展开成独立图标的最小宽度。窄于此宽度折叠成"更多"菜单。
const double _wideChromeBreakpoint = 560;

/// 悬浮控件的占位尺寸（含附属说明文字），用于边界裁剪与吸附计算。
/// 麦克风这一组比按钮本身宽：说明文字与录音中的实时文字都比按钮宽。
const Size _micFootprint = Size(140, 140);
const Size _focusFootprint = Size(168, 60);

class ScreenFullscreenPage extends StatefulWidget {
  const ScreenFullscreenPage({
    super.key,
    required this.session,
    required this.appState,
  });

  final ScreenSessionController session;
  final AppState appState;

  @override
  State<ScreenFullscreenPage> createState() => _ScreenFullscreenPageState();
}

class _ScreenFullscreenPageState extends State<ScreenFullscreenPage> {
  final TransformationController _zoom = TransformationController();
  final FloatingControlController _micControl = FloatingControlController();
  final FloatingControlController _focusControl = FloatingControlController();
  late final ScreenFocusGestureTracker _focusGestures;

  bool _showChrome = true;
  bool _stopping = false;
  /// 触控模式：画面上的点按/拖动直接作用到 Mac 的光标。
  bool _touchMode = false;
  Timer? _hideTimer;
  Timer? _feedbackTimer;
  String? _feedback;
  bool _feedbackError = false;
  bool _feedbackWarning = false;
  Phase? _lastPhase;
  String? _lastError;
  DateTime? _lastReturnAt;

  // 触控手势状态：只用第一根手指驱动，长按进入「按住」模式。
  int? _touchPointer;
  Offset? _touchStart;
  Offset? _tapPosition;
  Timer? _touchHoldTimer;
  bool _touchHolding = false;
  bool _touchDragging = false;
  // 落下第二根手指：手势交给双指（切换输入框），别再挪光标。
  bool _touchMultiFinger = false;

  int? _voicePointer;
  Timer? _longPressTimer;
  bool _pressPending = false;
  bool _longPressTriggered = false;
  bool _pressDiscarded = false;
  bool _cancelRecording = false;
  Offset? _pressStart;

  ScreenSessionController get _session => widget.session;
  AppState get _app => widget.appState;

  bool get _recognitionBusy =>
      _app.recordingStarting ||
      _app.phase == Phase.listening ||
      _app.phase == Phase.recognizing ||
      _app.phase == Phase.review;

  bool get _commandBlocked => !_app.connected || _app.busy || _app.controlBusy || _recognitionBusy;

  bool get _mustKeepChrome => _recognitionBusy || _app.busy || _app.controlBusy || _stopping;

  /// 录音中不允许挪动麦克风：此时上滑是"取消本次输入"，不是拖动。
  bool get _micLocked => _longPressTriggered || _app.phase == Phase.listening;

  @override
  void initState() {
    super.initState();
    _lastPhase = _app.phase;
    _lastError = _app.error;
    _app.addListener(_onAppState);
    _session.addListener(_onSessionChanged);
    _focusGestures = ScreenFocusGestureTracker(
      scale: () => _zoom.value.getMaxScaleOnAxis(),
      onSwipe: (next) => _runFocusCommand(
        next ? CommandSubtype.focusNext : CommandSubtype.focusPrevious,
        quiet: true,
      ),
      onTwoFingerTap: () => _runFocusCommand(CommandSubtype.activateFocus, quiet: true),
    );
    unawaited(_enterImmersive());
    _scheduleHide();
  }

  Future<void> _enterImmersive() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      // 观看页固定横屏：Mac 画面在横屏下能占满高度，
      // 悬浮控件也有左右横向腾挪的余地。
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } catch (_) {
      // Platform channel unavailable in widget tests or embedded contexts.
    }
  }

  Future<void> _restoreSystemUI() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      // 恢复成 App 级方向契约里的竖屏（见 main.dart），而不是各页自己定义。
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
    } catch (_) {}
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  void _onAppState() {
    if (!mounted) return;
    final phase = _app.phase;
    if (phase != _lastPhase) {
      _lastPhase = phase;
      if (_recognitionBusy) {
        _showChrome = true;
        _scheduleHide();
      } else if (phase == Phase.delivered || phase == Phase.submitted || phase == Phase.failed) {
        final message = phase == Phase.submitted ? '已交给输入法，但尚未确认文字进入输入框；请先检查画面再回车' : _app.error ?? _app.notice;
        if (message != null && message.isNotEmpty) {
          _showFeedback(message, error: phase == Phase.failed, warning: phase == Phase.submitted);
        }
      }
    }
    final error = _app.error;
    if (error != null && error.isNotEmpty && error != _lastError && phase != Phase.failed) {
      _showFeedback(error, error: true);
    }
    _lastError = error;
    setState(() {});
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      if (_mustKeepChrome || _touchMode) {
        // 触控模式下顶栏常驻：单击画面已经用来操作电脑，
        // 自动隐藏会让「停止共享」这类按钮摸不到。
        _scheduleHide();
        return;
      }
      setState(() => _showChrome = false);
    });
  }

  void _wakeChrome() {
    setState(() => _showChrome = true);
    _scheduleHide();
  }

  void _toggleChrome() {
    if (_showChrome) {
      _hideTimer?.cancel();
      setState(() => _showChrome = false);
    } else {
      _wakeChrome();
    }
  }

  void _showFeedback(String message, {bool error = false, bool warning = false}) {
    if (!mounted) return;
    _feedbackTimer?.cancel();
    setState(() {
      _feedback = message;
      _feedbackError = error;
      _feedbackWarning = warning;
      _showChrome = true;
    });
    _feedbackTimer = Timer(Duration(seconds: error || warning ? 4 : 2), () {
      if (mounted) setState(() => _feedback = null);
    });
    _scheduleHide();
  }

  Future<void> _runFocusCommand(int subtype, {bool quiet = false}) async {
    if (_commandBlocked) {
      if (!quiet) {
        _showFeedback(
          !_app.connected ? 'Mac 控制连接已断开' : '正在处理语音或上一条命令，请稍候',
          error: true,
        );
      }
      return;
    }
    final result = await _app.sendQuickCommand(subtype);
    if (!mounted) return;
    // 静默手势（双指滑动/双指点击）只在失败时提示，成功时不打扰用户。
    if (quiet && result.ok) return;
    _showFeedback(result.message, error: !result.ok);
  }

  Future<void> _sendReturn() async {
    final now = DateTime.now();
    final last = _lastReturnAt;
    if (last != null && now.difference(last) < const Duration(milliseconds: 500)) {
      return;
    }
    if (_commandBlocked) {
      _showFeedback(
        _recognitionBusy ? '语音识别或确认尚未完成，暂不能回车' : '正在处理上一条命令，请稍候',
        error: true,
      );
      return;
    }
    _lastReturnAt = now;
    final result = await _app.sendQuickCommand(CommandSubtype.returnKey);
    if (mounted) _showFeedback(result.message, error: !result.ok);
  }

  void _onVoiceDown(PointerDownEvent event) {
    if (_voicePointer != null) return;
    _wakeChrome();
    if (_commandBlocked) {
      _showFeedback(
        _recognitionBusy ? '请先完成或取消当前语音' : '正在处理上一条命令，请稍候',
        error: true,
      );
      return;
    }
    _voicePointer = event.pointer;
    _pressStart = event.position;
    _pressPending = true;
    _longPressTriggered = false;
    _pressDiscarded = false;
    _cancelRecording = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _voicePointer == null || _pressDiscarded) return;
      if (_commandBlocked) {
        _resetPress();
        _showFeedback('现在无法开始录音，请稍后再试', error: true);
        return;
      }
      _pressPending = false;
      _longPressTriggered = true;
      HapticFeedback.mediumImpact();
      unawaited(_app.startRecording());
      _scheduleHide();
    });
  }

  void _onVoiceMove(PointerMoveEvent event) {
    if (event.pointer != _voicePointer) return;
    final start = _pressStart;
    if (start == null) return;
    final upward = event.position.dy - start.dy < -64;
    if (_longPressTriggered) {
      if (upward && !_cancelRecording) {
        _cancelRecording = true;
        _app.markSwipeCancel();
        HapticFeedback.mediumImpact();
      }
      return;
    }
    // 手指离开起点超过 28px 就不再是"轻点"。
    // 用总位移而不是只看竖直方向：横向挪动按钮同样不该被当成回车。
    if ((event.position - start).distance > 28) {
      _pressDiscarded = true;
      _pressPending = false;
      _longPressTimer?.cancel();
    }
  }

  void _onVoiceUp(PointerUpEvent event) {
    if (event.pointer != _voicePointer) return;
    _longPressTimer?.cancel();
    if (_longPressTriggered) {
      unawaited(_app.stopRecording(cancel: _cancelRecording));
    } else if (_pressPending && !_pressDiscarded) {
      unawaited(_sendReturn());
    }
    _resetPress();
  }

  void _onVoiceCancel(PointerCancelEvent event) {
    if (event.pointer != _voicePointer) return;
    _longPressTimer?.cancel();
    if (_longPressTriggered) unawaited(_app.stopRecording(cancel: true));
    _resetPress();
  }

  /// 拖动麦克风按钮时调用：手指已经移动，不能再当成"轻点回车"。
  void _cancelPendingPress() {
    _pressPending = false;
    _pressDiscarded = true;
    _longPressTimer?.cancel();
  }

  void _resetPress() {
    _voicePointer = null;
    _pressStart = null;
    _pressPending = false;
    _longPressTriggered = false;
    _pressDiscarded = false;
    _cancelRecording = false;
  }

  /// 把悬浮控件放回默认位置。
  void _resetFloatingControls() {
    _micControl.reset();
    _focusControl.reset();
    _showFeedback('按钮位置已复位');
  }

  // MARK: - 触控模式（点画面即操作 Mac）

  /// 切换触控模式。Mac 端没开「允许手机控制鼠标」时不进，
  /// 否则点了没反应会让人以为坏了。
  void _toggleTouch() {
    final client = _session.client;
    if (client == null) {
      _showFeedback('屏幕会话还没连上', error: true);
      return;
    }
    if (!(_session.state?.control ?? false)) {
      _showFeedback('Mac 未开启鼠标控制：Mac 端 设置 › 屏幕共享 › 允许手机控制鼠标', error: true);
      return;
    }
    setState(() => _touchMode = !_touchMode);
    _showFeedback(_touchMode ? '触控已开启：点画面即操作电脑' : '触控已关闭');
    if (_touchMode) {
      // 触控模式下顶栏常驻：单击画面已经用来操作电脑，
      // 自动隐藏会让「停止共享」这类按钮摸不到。
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
  }

  /// 视口坐标 → 视频归一化坐标；点在黑边上返回 null。
  Offset? _toVideoNormalized(Offset viewportPoint) {
    final aspect = _session.state?.aspect ?? 0;
    if (aspect <= 0) return null;
    return VideoPointMapper.toNormalized(
      viewportPoint: viewportPoint,
      viewportSize: MediaQuery.sizeOf(context),
      videoAspect: aspect,
      transform: _zoom.value,
    );
  }

  void _sendTouchPoint(Offset viewportPoint) {
    final client = _session.client;
    if (client == null) return;
    final normalized = _toVideoNormalized(viewportPoint);
    if (normalized == null) return;
    client.point(normalized.dx, normalized.dy);
  }

  void _sendTouch(String type) {
    _session.client?.mouse(type: type);
  }

  void _onTouchDown(PointerDownEvent event) {
    if (_touchPointer != null) {
      // 第二根手指：双指手势（切换输入框）优先，触控让位，
      // 否则滑动切输入框时光标会在画面上乱窜。
      _touchHoldTimer?.cancel();
      _touchMultiFinger = true;
      return;
    }
    _touchPointer = event.pointer;
    _touchStart = event.position;
    _touchHolding = false;
    _touchDragging = false;
    _touchMultiFinger = false;
    _touchHoldTimer?.cancel();
    _touchHoldTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _touchPointer == null || _touchDragging || _touchMultiFinger) return;
      // 长按 = 按住不放，之后移动就是在 Mac 上拖选。
      _touchHolding = true;
      _sendTouchPoint(event.position);
      _sendTouch('down');
      HapticFeedback.mediumImpact();
    });
  }

  void _onTouchMove(PointerMoveEvent event) {
    if (event.pointer != _touchPointer || _touchMultiFinger) return;
    final start = _touchStart;
    if (start == null) return;
    if (_touchHolding) {
      _sendTouchPoint(event.position);
      return;
    }
    if (_touchDragging) {
      _sendTouchPoint(event.position);
      return;
    }
    if ((event.position - start).distance > 12) {
      // 拖动 = 只移动光标，不按鼠标键。
      _touchDragging = true;
      _touchHoldTimer?.cancel();
      _sendTouchPoint(event.position);
    }
  }

  void _onTouchUp(PointerUpEvent event) {
    if (event.pointer != _touchPointer) return;
    _touchHoldTimer?.cancel();
    if (_touchHolding) {
      _sendTouch('up');
    }
    _touchPointer = null;
    _touchStart = null;
    _touchHolding = false;
    _touchDragging = false;
    _touchMultiFinger = false;
  }

  void _onTouchCancel(PointerCancelEvent event) {
    if (event.pointer != _touchPointer) return;
    _touchHoldTimer?.cancel();
    if (_touchHolding) {
      _sendTouch('up');
    }
    _touchPointer = null;
    _touchStart = null;
    _touchHolding = false;
    _touchDragging = false;
    _touchMultiFinger = false;
  }

  /// 轻点画面 = 移动光标并点击。挪和点合成一条消息，
  /// 免得 Mac 还没把光标挪过去就点了旧位置。
  void _onTouchTap() {
    final position = _tapPosition;
    if (position == null) return;
    final client = _session.client;
    if (client == null) return;
    final normalized = _toVideoNormalized(position);
    if (normalized == null) return;
    client.mouse(type: 'click', x: normalized.dx, y: normalized.dy);
  }

  Future<void> _exit() async {
    if (_app.recordingStarting || _app.phase == Phase.listening) {
      _cancelRecording = true;
      await _app.stopRecording(cancel: true);
      if (mounted && _app.phase != Phase.recognizing) Navigator.of(context).pop();
      return;
    }
    if (_app.phase == Phase.recognizing) {
      _showFeedback('请先取消识别，再退出全屏', error: true);
      return;
    }
    if (_app.phase == Phase.review && _app.pendingText.isNotEmpty) {
      // 待确认文字尚未上屏，退出会丢弃它。先问清楚再走。
      final discard = await _confirmDiscard();
      if (discard != true) return;
      _app.discardPending();
      if (!mounted) return;
      Navigator.of(context).pop();
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// 退出全屏时确认是否丢弃尚未发送的识别文字。
  Future<bool?> _confirmDiscard() async {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: VRTokens.screenSurface,
        title: const Text(
          '放弃这段文字？',
          style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: const Text(
          '识别结果还没有输入到 Mac，退出后会丢失。',
          style: TextStyle(color: VRTokens.screenTextMuted, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            key: const Key('fullscreenDiscardCancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: TextButton.styleFrom(foregroundColor: VRTokens.screenTextBright),
            child: const Text('继续编辑'),
          ),
          TextButton(
            key: const Key('fullscreenDiscardConfirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: VRTokens.danger),
            child: const Text('放弃并退出'),
          ),
        ],
      ),
    );
  }

  Future<void> _stopSharing() async {
    if (_stopping) return;
    if (_app.phase == Phase.listening) {
      await _app.stopRecording(cancel: true);
    } else if (_app.phase == Phase.recognizing) {
      await _app.cancelRecognition();
    }
    if (!mounted) return;
    setState(() => _stopping = true);
    await _session.stop();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openWindows() async {
    final client = _session.client;
    if (client == null) return;
    client.requestWindows();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VRTokens.screenSurface,
      showDragHandle: true,
      builder: (context) => _WindowSheet(client: client),
    );
    _wakeChrome();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    _longPressTimer?.cancel();
    _touchHoldTimer?.cancel();
    _app.removeListener(_onAppState);
    if (_app.phase == Phase.listening) {
      unawaited(_app.stopRecording(cancel: true));
    }
    _zoom.dispose();
    _micControl.dispose();
    _focusControl.dispose();
    unawaited(_restoreSystemUI());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = _session.client;
    final state = _session.state;
    final follow = state?.follow ?? true;
    final paused = state?.paused ?? false;
    final title = state?.title?.isNotEmpty == true
        ? state!.title!
        : (state?.app?.isNotEmpty == true ? state!.app! : _session.macName);
    final chromeVisible = _showChrome || _mustKeepChrome;
    // 状态胶囊挂在顶栏正下方，用安全区推导，避免刘海屏与顶栏重叠。
    final safeTop = MediaQuery.paddingOf(context).top;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_exit());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _buildVideo(),
            // 顶部信息与动作：纯信息，允许自动隐藏。
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: AnimatedOpacity(
                  opacity: chromeVisible ? 1 : 0,
                  duration: VRTokens.motionBase,
                  child: IgnorePointer(
                    ignoring: !chromeVisible,
                    child: _buildTopBar(title, follow, paused, client),
                  ),
                ),
              ),
            ),
            // 状态胶囊：顶栏正下方居中，暂停 / 反馈 / 焦点状态三选一，永不叠字。
            Positioned(
              top: safeTop + _chromeHeight + _belowTopBarGap,
              left: 16,
              right: 16,
              child: Center(child: _buildStatusSlot(paused)),
            ),
            // 悬浮控件：常驻、可拖动，永远压在画面之上。
            _buildFloatingControls(),
            if (_app.phase == Phase.review && _app.pendingText.isNotEmpty)
              _buildReviewCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildVideo() {
    final renderer = _session.renderer;
    return Listener(
      onPointerDown: (event) {
        _focusGestures.pointerDown(event.pointer, event.localPosition, timeStamp: event.timeStamp);
        if (_touchMode) _onTouchDown(event);
      },
      onPointerMove: (event) {
        _focusGestures.pointerMove(event.pointer, event.localPosition);
        if (_touchMode) _onTouchMove(event);
      },
      onPointerUp: (event) {
        _focusGestures.pointerUp(event.pointer, timeStamp: event.timeStamp);
        if (_touchMode) _onTouchUp(event);
      },
      onPointerCancel: (event) {
        _focusGestures.pointerCancel(event.pointer);
        if (_touchMode) _onTouchCancel(event);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) => _tapPosition = details.localPosition,
        onTap: _touchMode ? _onTouchTap : _toggleChrome,
        onDoubleTap: () {
          final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.2;
          _zoom.value = zoomed
              ? Matrix4.identity()
              : (Matrix4.identity()
                ..setEntry(0, 0, 3.0)
                ..setEntry(1, 1, 3.0));
          _wakeChrome();
        },
        child: InteractiveViewer(
          transformationController: _zoom,
          minScale: 1,
          maxScale: 5,
          boundaryMargin: const EdgeInsets.all(40),
          clipBehavior: Clip.hardEdge,
          child: renderer == null
              ? const Center(
                  child: Text('正在恢复画面…', style: TextStyle(color: Colors.white70, fontSize: 12)),
                )
              : RTCVideoView(
                  renderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  mirror: false,
                ),
        ),
      ),
    );
  }

  Widget _buildTopBar(String title, bool follow, bool paused, ScreenClient? client) {
    final wide = MediaQuery.sizeOf(context).width >= _wideChromeBreakpoint;
    return Container(
      key: const Key('fullscreenTopBar'),
      height: _chromeHeight,
      padding: const EdgeInsets.symmetric(horizontal: _chromeMargin),
      child: Row(
        children: [
          Flexible(
            child: _InfoChip(
              title: title,
              subtitle: follow ? '跟随光标 · 双指滑动切输入框' : '窗口已锁定 · 双指滑动切输入框',
              leading: IconButton(
                key: const Key('fullscreenBack'),
                tooltip: '退出全屏（保持共享）',
                onPressed: _exit,
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _ActionGroup(
            wide: wide,
            follow: follow,
            paused: paused,
            client: client,
            onFollow: () => client?.setFollow(!follow),
            onWindows: _openWindows,
            onPause: () => client == null ? null : (paused ? client.resume() : client.pause()),
            onReset: _resetFloatingControls,
            onStop: _stopping ? null : _stopSharing,
            touchEnabled: _touchMode,
            onToggleTouch: _toggleTouch,
            onMoreSelected: (value) {
              if (value == 'follow') client?.setFollow(!follow);
              if (value == 'windows') _openWindows();
              if (value == 'pause') {
                if (paused) {
                  client?.resume();
                } else {
                  client?.pause();
                }
              }
              if (value == 'reset') _resetFloatingControls();
              if (value == 'touch') _toggleTouch();
              _wakeChrome();
            },
          ),
        ],
      ),
    );
  }

  /// 顶栏正下方的状态胶囊。暂停提示 / 操作反馈 / 焦点状态共用一个位置，
  /// 按优先级替换，避免几块浮层叠在一起。
  Widget _buildStatusSlot(bool paused) {
    final feedback = _feedback;
    if (feedback != null) {
      return _StatusPill(
        text: feedback,
        icon: _feedbackError
            ? Icons.error_outline_rounded
            : _feedbackWarning
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline_rounded,
        color: _feedbackError
            ? VRTokens.danger
            : _feedbackWarning
                ? VRTokens.amber
                : Colors.white,
      );
    }
    if (paused) {
      return const _StatusPill(
        text: '画面已暂停',
        icon: Icons.pause_circle_filled_rounded,
        color: VRTokens.amber,
      );
    }
    return _FocusStatusChip(
      app: _app,
      onTap: () => _showFeedback(macFocusStatusText(_app), error: !_app.frontEditable),
    );
  }

  Widget _buildFloatingControls() {
    // 确认阶段只需要确认卡片：麦克风与焦点胶囊先让位，
    // 位置保留，离开确认阶段后回到原处。
    if (_app.phase == Phase.review && _app.pendingText.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: DraggableFloatingControl(
                key: const Key('fullscreenFocusDock'),
                controller: _focusControl,
                footprint: _focusFootprint,
                defaultAlignment: Alignment.bottomLeft,
                child: _buildFocusDock(),
              ),
            ),
            Positioned.fill(
              child: DraggableFloatingControl(
                key: const Key('fullscreenMicDock'),
                controller: _micControl,
                footprint: _micFootprint,
                defaultAlignment: Alignment.bottomRight,
                canDrag: () => !_micLocked,
                onDragStart: _cancelPendingPress,
                child: _buildMicDock(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 焦点控制胶囊：上一个 / 下一个 / 聚焦，整体可拖动。
  Widget _buildFocusDock() {
    return AnimatedBuilder(
      animation: _focusControl,
      builder: (context, child) {
        return AnimatedScale(
          scale: _focusControl.dragging ? 1.04 : 1,
          duration: VRTokens.motionFast,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: _focusControl.dragging ? VRTokens.screenScrimActive : VRTokens.screenScrim,
              borderRadius: BorderRadius.circular(VRTokens.radiusChip),
              border: Border.all(color: VRTokens.screenHairline),
            ),
            child: child,
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _GhostControl(
            key: const Key('focusPreviousButton'),
            tooltip: '上一个输入框',
            icon: Icons.keyboard_arrow_left_rounded,
            onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.focusPrevious),
          ),
          _GhostControl(
            key: const Key('focusNextButton'),
            tooltip: '下一个输入框',
            icon: Icons.keyboard_arrow_right_rounded,
            onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.focusNext),
          ),
          _GhostControl(
            key: const Key('activateFocusButton'),
            tooltip: '聚焦输入框',
            icon: Icons.center_focus_strong_rounded,
            onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.activateFocus),
          ),
        ],
      ),
    );
  }

  /// 麦克风：核心动作，独立成个可拖动的悬浮件。
  Widget _buildMicDock() {
    final phase = _app.phase;
    final listening = phase == Phase.listening;
    final recognizing = phase == Phase.recognizing;

    return AnimatedBuilder(
      animation: _micControl,
      builder: (context, child) {
        return AnimatedScale(
          scale: _micControl.dragging ? 1.06 : 1,
          duration: VRTokens.motionFast,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (listening && _app.partialText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _PartialTextPill(text: _app.partialText),
                ),
              child!,
              const SizedBox(height: 8),
              _MicHint(
                text: listening
                    ? (_cancelRecording ? '松开取消本次输入' : '松手识别 · 上滑取消')
                    : recognizing
                        ? '正在识别并输入到 Mac…'
                        : '长按说话 · 轻点回车',
                color: _cancelRecording ? VRTokens.recordLight : VRTokens.screenTextMuted,
              ),
            ],
          ),
        );
      },
      child: Listener(
        key: const Key('fullscreenVoiceButton'),
        onPointerDown: _onVoiceDown,
        onPointerMove: _onVoiceMove,
        onPointerUp: _onVoiceUp,
        onPointerCancel: _onVoiceCancel,
        child: Semantics(
          button: true,
          label: listening ? '正在录音，松手结束，上滑取消' : '长按语音输入，轻点发送回车',
          hint: listening ? '松手结束录音，向上滑动取消本次输入' : '长按开始录音，轻点只发送回车',
          child: _MicButton(listening: listening, level: _app.level),
        ),
      ),
    );
  }

  Widget _buildReviewCard() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: _FullscreenReview(
                initialText: _app.pendingText,
                busy: _app.busy,
                onCancel: _app.discardPending,
                onSend: (text) => _app.sendPending(text),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏左侧：返回 + 窗口信息。
class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.title, required this.subtitle, required this.leading});

  final String title;
  final String subtitle;
  final Widget leading;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
      decoration: BoxDecoration(
        color: VRTokens.screenScrim,
        borderRadius: BorderRadius.circular(VRTokens.radiusSheet),
        border: Border.all(color: VRTokens.screenHairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          const SizedBox(width: 4),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: VRTokens.screenTextMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶栏右侧：画面控制与停止共享。
class _ActionGroup extends StatelessWidget {
  const _ActionGroup({
    required this.wide,
    required this.follow,
    required this.paused,
    required this.client,
    required this.onFollow,
    required this.onWindows,
    required this.onPause,
    required this.onReset,
    required this.onStop,
    required this.onMoreSelected,
    this.touchEnabled = false,
    this.onToggleTouch,
  });

  final bool wide;
  final bool follow;
  final bool paused;
  final ScreenClient? client;
  final VoidCallback onFollow;
  final VoidCallback onWindows;
  final VoidCallback? onPause;
  final VoidCallback onReset;
  final VoidCallback? onStop;
  final ValueChanged<String> onMoreSelected;
  final bool touchEnabled;
  final VoidCallback? onToggleTouch;

  @override
  Widget build(BuildContext context) {
    // 宽屏渲染成图标按钮、窄屏渲染成菜单项，两边共用同一份动作定义：
    // 新增一个画面控制时只改这里，不会出现"宽屏有、窄屏没有"。
    final actions = <_ChromeAction>[
      _ChromeAction(
        id: 'follow',
        label: follow ? '暂停跟随光标' : '恢复跟随光标',
        tooltip: follow ? '暂停跟随' : '恢复跟随',
        icon: follow ? Icons.my_location_rounded : Icons.lock_outline_rounded,
        color: follow ? VRTokens.emerald : VRTokens.amber,
        onPressed: client == null ? null : onFollow,
      ),
      _ChromeAction(
        id: 'windows',
        label: '切换窗口',
        tooltip: '切换窗口',
        icon: Icons.window_rounded,
        color: Colors.white,
        onPressed: onWindows,
      ),
      _ChromeAction(
        id: 'pause',
        label: paused ? '继续画面' : '暂停画面',
        tooltip: paused ? '继续画面' : '暂停画面',
        icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
        color: Colors.white,
        onPressed: onPause,
      ),
      _ChromeAction(
        id: 'reset',
        label: '按钮复位',
        tooltip: '按钮复位',
        icon: Icons.restart_alt_rounded,
        color: Colors.white,
        onPressed: onReset,
      ),
      _ChromeAction(
        id: 'touch',
        label: touchEnabled ? '关闭触控' : '开启触控',
        tooltip: touchEnabled ? '关闭触控：点画面不再操作电脑' : '开启触控：点画面直接操作电脑',
        icon: touchEnabled ? Icons.touch_app_rounded : Icons.touch_app_outlined,
        color: touchEnabled ? VRTokens.emerald : Colors.white,
        onPressed: onToggleTouch,
      ),
    ];

    final children = <Widget>[
      if (wide)
        for (final action in actions)
          IconButton(
            key: Key('fullscreenAction_${action.id}'),
            tooltip: action.tooltip,
            onPressed: action.onPressed,
            icon: Icon(action.icon, size: 19, color: action.color),
          )
      else
        PopupMenuButton<String>(
          key: const Key('fullscreenMore'),
          tooltip: '更多画面控制',
          color: VRTokens.screenSurface,
          onSelected: onMoreSelected,
          itemBuilder: (context) => [
            // 菜单底色是深色，文字必须显式给浅色，否则会继承浅色主题的
            // onSurface 变成深底深字。M3 下只有 labelTextStyle 生效。
            for (final action in actions)
              PopupMenuItem(
                value: action.id,
                labelTextStyle: _menuLabelStyle,
                enabled: action.onPressed != null,
                child: Text(action.label),
              ),
          ],
          icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
        ),
      IconButton(
        key: const Key('fullscreenStop'),
        tooltip: '停止共享并退出',
        onPressed: onStop,
        icon: const Icon(Icons.stop_circle_outlined, size: 20, color: VRTokens.danger),
      ),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: VRTokens.screenScrim,
        borderRadius: BorderRadius.circular(VRTokens.radiusSheet),
        border: Border.all(color: VRTokens.screenHairline),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// 顶栏动作的唯一定义处：宽屏画成图标按钮、窄屏画成菜单项。
class _ChromeAction {
  const _ChromeAction({
    required this.id,
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  /// 菜单项的值，与 [ScreenFullscreenPage] 的分支判断一一对应。
  final String id;

  /// 窄屏菜单里显示的整句文案。
  final String label;

  /// 宽屏图标按钮的 tooltip。
  final String tooltip;

  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
}

/// 胶囊里的图标按钮：靠胶囊本身承载分组，不再套一层底色。
class _GhostControl extends StatelessWidget {
  const _GhostControl({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 22, color: onPressed == null ? Colors.white30 : Colors.white),
    );
  }
}

/// 状态胶囊：暂停提示 / 操作反馈 / 焦点状态共用同一形态。
class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.text,
    required this.icon,
    required this.color,
    this.onTap,
  });

  final String text;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      constraints: const BoxConstraints(maxWidth: 560),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: VRTokens.screenScrim,
        borderRadius: BorderRadius.circular(VRTokens.radiusChip),
        border: Border.all(color: VRTokens.screenHairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Flexible(
            child:
                Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 11)),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: '$text，点按查看说明',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// 焦点状态胶囊：点按可看详细说明。
class _FocusStatusChip extends StatelessWidget {
  const _FocusStatusChip({required this.app, required this.onTap});

  final AppState app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = app.frontFieldCount;
    final index = app.frontFocusedIndex;
    final focusLabel = count != null && count > 0
        ? (index != null && index > 0 ? '输入框 $index/$count' : '$count 个输入框')
        : (app.frontEditable ? '输入框已就绪' : '点按聚焦输入框');
    return _StatusPill(
      text: app.frontApp.isEmpty ? focusLabel : '${app.frontApp} · $focusLabel',
      icon: app.frontEditable ? Icons.edit_rounded : Icons.warning_amber_rounded,
      color: app.frontEditable ? VRTokens.screenTextBright : VRTokens.amber,
      onTap: onTap,
    );
  }
}

/// 麦克风按钮本体。录音时按钮外圈用音量画一圈进度，避免额外占用横向空间。
class _MicButton extends StatelessWidget {
  const _MicButton({required this.listening, required this.level});

  final bool listening;
  final int level;

  @override
  Widget build(BuildContext context) {
    final size = listening ? 82.0 : 74.0;
    final fill = listening ? VRTokens.recordDeep : VRTokens.emeraldDeep;
    final glow = listening ? VRTokens.recording : VRTokens.emerald;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedContainer(
            duration: VRTokens.motionFast,
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fill,
              boxShadow: [
                BoxShadow(
                  color: glow.withValues(alpha: 0.32),
                  blurRadius: listening ? 26 : 16,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
          if (listening)
            SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(
                value: (level / 100).clamp(0.02, 1),
                strokeWidth: 3,
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          Icon(listening ? Icons.stop_rounded : Icons.mic_rounded, color: Colors.white, size: 34),
        ],
      ),
    );
  }
}

/// 麦克风下方的实时识别文字。
class _PartialTextPill extends StatelessWidget {
  const _PartialTextPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: VRTokens.screenScrim,
        borderRadius: BorderRadius.circular(VRTokens.radiusChip),
        border: Border.all(color: VRTokens.screenHairline),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}

/// 麦克风下方的一句操作提示，跟着按钮一起移动。
class _MicHint extends StatelessWidget {
  const _MicHint({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: VRTokens.screenScrim,
        borderRadius: BorderRadius.circular(VRTokens.radiusChip),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 11),
      ),
    );
  }
}

class _FullscreenReview extends StatefulWidget {
  const _FullscreenReview({
    required this.initialText,
    required this.busy,
    required this.onCancel,
    required this.onSend,
  });

  final String initialText;
  final bool busy;
  final VoidCallback onCancel;
  final ValueChanged<String> onSend;

  @override
  State<_FullscreenReview> createState() => _FullscreenReviewState();
}

class _FullscreenReviewState extends State<_FullscreenReview> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void didUpdateWidget(covariant _FullscreenReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText != oldWidget.initialText && _controller.text != widget.initialText) {
      _controller.text = widget.initialText;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: VRTokens.screenScrimActive,
        borderRadius: BorderRadius.circular(VRTokens.radiusSheet),
        border: Border.all(color: VRTokens.screenHairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('识别完成，确认后输入；发送不会自动回车',
              style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            minLines: 1,
            maxLines: 3,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              filled: true,
              fillColor: Colors.white10,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('fullscreenReviewCancel'),
                onPressed: widget.busy ? null : widget.onCancel,
                style: TextButton.styleFrom(foregroundColor: VRTokens.screenTextBright),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('fullscreenReviewSend'),
                onPressed: widget.busy ? null : () => widget.onSend(_controller.text),
                style: FilledButton.styleFrom(
                  backgroundColor: VRTokens.screenAccent,
                  foregroundColor: Colors.white,
                ),
                child: widget.busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('发送文字'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WindowSheet extends StatelessWidget {
  const _WindowSheet({required this.client});

  final ScreenClient client;

  @override
  Widget build(BuildContext context) {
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
                const Text('切换窗口', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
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
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(window.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 13)),
                          subtitle: Text(
                            '${window.app} · ${window.width}×${window.height}${window.current ? ' · 正在共享' : ''}',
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
  }
}
