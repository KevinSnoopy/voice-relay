import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../protocol/wire.dart';
import '../screen/screen_client.dart';
import '../screen/screen_session_controller.dart';
import '../state/app_state.dart';
import 'focus_status.dart';
import 'screen_focus_gestures.dart';
import 'tokens.dart';

/// 深色弹出菜单里的文字样式。菜单底色是 [VRTokens.screenSurface]，
/// 必须显式指定浅色，否则会继承浅色主题的 onSurface 变成深底深字。
const WidgetStateProperty<TextStyle?> _menuLabelStyle = WidgetStatePropertyAll(
  TextStyle(color: VRTokens.screenTextBright, fontSize: 14),
);

/// 浮层面板底色。alpha 取 0xE6（90%）是倒推出来的：面板要叠在任意视频内容上，
/// 按最坏情况（纯白视频）计算，muted 文字需 ≥4.5:1，0xE6 时实测 5.30:1。
/// 三处面板共用此值，避免调透明度时各自漂移。
const Color _panelScrim = Color(0xE6111827);

/// 顶栏高度（margin 6 + IconButton 48 + margin 4）与暂停提示的间距，
/// 用于把暂停提示排在顶栏正下方而不是写死绝对坐标。
const double _topBarHeight = 58;
const double _belowTopBarGap = 8;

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
  late final ScreenFocusGestureTracker _focusGestures;

  bool _showChrome = true;
  bool _landscape = false;
  bool _stopping = false;
  Timer? _hideTimer;
  Timer? _feedbackTimer;
  String? _feedback;
  bool _feedbackError = false;
  bool _feedbackWarning = false;
  Phase? _lastPhase;
  String? _lastError;
  DateTime? _lastReturnAt;

  int? _voicePointer;
  Timer? _longPressTimer;
  bool _pressPending = false;
  bool _longPressTriggered = false;
  bool _pressDiscarded = false;
  bool _cancelRecording = false;
  double? _pressStartY;

  ScreenSessionController get _session => widget.session;
  AppState get _app => widget.appState;

  bool get _recognitionBusy =>
      _app.recordingStarting ||
      _app.phase == Phase.listening ||
      _app.phase == Phase.recognizing ||
      _app.phase == Phase.review;

  bool get _commandBlocked => !_app.connected || _app.busy || _app.controlBusy || _recognitionBusy;

  bool get _mustKeepChrome => _recognitionBusy || _app.busy || _app.controlBusy || _stopping;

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
    } catch (_) {
      // Platform channel unavailable in widget tests or embedded contexts.
    }
  }

  Future<void> _restoreSystemUI() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(<DeviceOrientation>[]);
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
      if (_mustKeepChrome) {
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

  Future<void> _toggleOrientation() async {
    setState(() => _landscape = !_landscape);
    try {
      await SystemChrome.setPreferredOrientations(
        _landscape
            ? <DeviceOrientation>[DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : <DeviceOrientation>[DeviceOrientation.portraitUp],
      );
    } catch (_) {}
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
    _pressStartY = event.position.dy;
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
    final startY = _pressStartY;
    if (startY == null) return;
    final upward = event.position.dy - startY < -64;
    if (_longPressTriggered) {
      if (upward && !_cancelRecording) {
        _cancelRecording = true;
        _app.markSwipeCancel();
        HapticFeedback.mediumImpact();
      }
    } else if ((event.position.dy - startY).abs() > 28) {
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

  void _resetPress() {
    _voicePointer = null;
    _pressStartY = null;
    _pressPending = false;
    _longPressTriggered = false;
    _pressDiscarded = false;
    _cancelRecording = false;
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
    _app.removeListener(_onAppState);
    if (_app.phase == Phase.listening) {
      unawaited(_app.stopRecording(cancel: true));
    }
    _zoom.dispose();
    unawaited(_restoreSystemUI());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = _session.client;
    final renderer = _session.renderer;
    final state = _session.state;
    final follow = state?.follow ?? true;
    final paused = state?.paused ?? false;
    final title = state?.title?.isNotEmpty == true
        ? state!.title!
        : (state?.app?.isNotEmpty == true ? state!.app! : _session.macName);
    final chromeVisible = _showChrome || _mustKeepChrome;
    // 暂停提示挂在顶栏正下方，用安全区推导，避免刘海屏与顶栏重叠。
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
            Listener(
              onPointerDown: (event) =>
                  _focusGestures.pointerDown(event.pointer, event.localPosition, timeStamp: event.timeStamp),
              onPointerMove: (event) => _focusGestures.pointerMove(event.pointer, event.localPosition),
              onPointerUp: (event) => _focusGestures.pointerUp(event.pointer, timeStamp: event.timeStamp),
              onPointerCancel: (event) => _focusGestures.pointerCancel(event.pointer),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleChrome,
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
            ),
            if (paused)
              Positioned(
                top: safeTop + _topBarHeight + _belowTopBarGap,
                left: 20,
                right: 20,
                child: const Center(
                  child: _ScreenPill(
                    text: '画面已暂停',
                    icon: Icons.pause_circle_filled_rounded,
                    color: VRTokens.amber,
                  ),
                ),
              ),
            // 顶部信息条：纯信息，允许自动隐藏。
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: AnimatedOpacity(
                  opacity: chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: !chromeVisible,
                    child: _buildTopBar(title, follow, paused, client),
                  ),
                ),
              ),
            ),
            // 底部控制区：语音是本屏的核心动作，必须始终可见且可点，
            // 因此不参与 chrome 自动隐藏。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_feedback != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _ScreenPill(
                          text: _feedback!,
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
                        ),
                      ),
                    if (_app.phase == Phase.review && _app.pendingText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: _FullscreenReview(
                          initialText: _app.pendingText,
                          busy: _app.busy,
                          onCancel: _app.discardPending,
                          onSend: (text) => _app.sendPending(text),
                        ),
                      )
                    else
                      _buildVoiceAndFocusBar(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(String title, bool follow, bool paused, ScreenClient? client) {
    return Container(
      key: const Key('fullscreenTopBar'),
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      decoration: BoxDecoration(color: _panelScrim, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          IconButton(
            key: const Key('fullscreenBack'),
            tooltip: '退出全屏（保持共享）',
            onPressed: _exit,
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 21),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                Text(follow ? '跟随光标 · 双指滑动切输入框' : '窗口已锁定 · 双指滑动切输入框',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: VRTokens.screenTextMuted, fontSize: 11)),
              ],
            ),
          ),
          if (MediaQuery.sizeOf(context).width >= 560) ...[
            IconButton(
              tooltip: follow ? '暂停跟随' : '恢复跟随',
              onPressed: client == null ? null : () => client.setFollow(!follow),
              icon: Icon(follow ? Icons.my_location_rounded : Icons.lock_outline_rounded,
                  size: 18, color: follow ? VRTokens.emerald : VRTokens.amber),
            ),
            IconButton(
              tooltip: '切换窗口',
              onPressed: _openWindows,
              icon: const Icon(Icons.window_rounded, size: 19, color: Colors.white),
            ),
            IconButton(
              tooltip: paused ? '继续画面' : '暂停画面',
              onPressed: client == null ? null : () => paused ? client.resume() : client.pause(),
              icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 20, color: Colors.white),
            ),
            IconButton(
              tooltip: _landscape ? '竖屏' : '横屏',
              onPressed: _toggleOrientation,
              icon: Icon(_landscape ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
                  size: 19, color: Colors.white),
            ),
          ] else
            PopupMenuButton<String>(
              key: const Key('fullscreenMore'),
              tooltip: '更多画面控制',
              color: VRTokens.screenSurface,
              onSelected: (value) {
                if (value == 'follow') client?.setFollow(!follow);
                if (value == 'windows') _openWindows();
                if (value == 'pause') {
                  if (paused) {
                    client?.resume();
                  } else {
                    client?.pause();
                  }
                }
                if (value == 'orientation') _toggleOrientation();
                _wakeChrome();
              },
              itemBuilder: (context) => [
                // 菜单底色是深色，文字必须显式给浅色，否则会继承浅色主题的
                // onSurface 变成深底深字。M3 下只有 labelTextStyle 生效。
                PopupMenuItem(
                  value: 'follow',
                  labelTextStyle: _menuLabelStyle,
                  child: Text(follow ? '暂停跟随光标' : '恢复跟随光标'),
                ),
                const PopupMenuItem(
                  value: 'windows',
                  labelTextStyle: _menuLabelStyle,
                  child: Text('切换窗口'),
                ),
                PopupMenuItem(
                  value: 'pause',
                  labelTextStyle: _menuLabelStyle,
                  child: Text(paused ? '继续画面' : '暂停画面'),
                ),
                PopupMenuItem(
                  value: 'orientation',
                  labelTextStyle: _menuLabelStyle,
                  child: Text(_landscape ? '切换为竖屏' : '切换为横屏'),
                ),
              ],
              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
            ),
          IconButton(
            key: const Key('fullscreenStop'),
            tooltip: '停止共享并退出',
            onPressed: _stopping ? null : _stopSharing,
            icon: const Icon(Icons.stop_circle_outlined, size: 20, color: VRTokens.danger),
          ),
        ],
      ),
    );
  }

  Widget _buildVoiceAndFocusBar() {
    final phase = _app.phase;
    final listening = phase == Phase.listening;
    final recognizing = phase == Phase.recognizing;
    final count = _app.frontFieldCount;
    final index = _app.frontFocusedIndex;
    final focusLabel = count != null && count > 0
        ? (index != null && index > 0 ? '输入框 $index/$count' : '$count 个输入框')
        : (_app.frontEditable ? '输入框已就绪' : '点按聚焦输入框');

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: _panelScrim, borderRadius: BorderRadius.circular(18)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(_app.frontEditable ? Icons.edit_rounded : Icons.warning_amber_rounded,
                  size: 12, color: _app.frontEditable ? VRTokens.emerald : VRTokens.amber),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  _app.frontApp.isEmpty ? focusLabel : '${_app.frontApp} · $focusLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: VRTokens.screenTextBright, fontSize: 11),
                ),
              ),
              if (recognizing) ...[
                const SizedBox(width: 8),
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: VRTokens.emerald),
                ),
                TextButton(
                  onPressed: _app.cancelRecognition,
                  style: TextButton.styleFrom(minimumSize: const Size(44, 32)),
                  child: const Text('取消', style: TextStyle(fontSize: 11)),
                ),
              ],
            ],
          ),
          if (listening && _app.partialText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('“${_app.partialText}”',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          if (listening)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(
                width: 180,
                child: LinearProgressIndicator(
                  value: (_app.level / 100).clamp(0.02, 1),
                  minHeight: 3,
                  color: VRTokens.recording,
                  backgroundColor: Colors.white12,
                ),
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _CircleControl(
                      key: const Key('focusPreviousButton'),
                      tooltip: '上一个输入框',
                      icon: Icons.keyboard_arrow_left_rounded,
                      onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.focusPrevious),
                    ),
                    const SizedBox(width: 6),
                    _CircleControl(
                      key: const Key('focusNextButton'),
                      tooltip: '下一个输入框',
                      icon: Icons.keyboard_arrow_right_rounded,
                      onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.focusNext),
                    ),
                  ],
                ),
              ),
              Listener(
                key: const Key('fullscreenVoiceButton'),
                onPointerDown: _onVoiceDown,
                onPointerMove: _onVoiceMove,
                onPointerUp: _onVoiceUp,
                onPointerCancel: _onVoiceCancel,
                child: Semantics(
                  button: true,
                  label: listening ? '正在录音，松手结束，上滑取消' : '长按语音输入，轻点发送回车',
                  hint: listening ? '松手结束录音，向上滑动取消本次输入' : '长按开始录音，轻点只发送回车',
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: listening ? 82 : 74,
                    height: listening ? 82 : 74,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: listening
                            ? const [VRTokens.recordLight, VRTokens.recordDeep]
                            : const [VRTokens.emerald, Color(0xFF0F9F76)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (listening ? VRTokens.recording : VRTokens.emerald).withValues(alpha: 0.32),
                          blurRadius: listening ? 26 : 16,
                          spreadRadius: 3,
                        ),
                      ],
                    ),
                    child: Icon(listening ? Icons.stop_rounded : Icons.mic_rounded, color: Colors.white, size: 34),
                  ),
                ),
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _CircleControl(
                      key: const Key('activateFocusButton'),
                      tooltip: '聚焦输入框',
                      icon: Icons.center_focus_strong_rounded,
                      onPressed: _commandBlocked ? null : () => _runFocusCommand(CommandSubtype.activateFocus),
                    ),
                    const SizedBox(width: 6),
                    _CircleControl(
                      tooltip: macFocusStatusText(_app),
                      icon: Icons.help_outline_rounded,
                      onPressed: () => _showFeedback(macFocusStatusText(_app), error: !_app.frontEditable),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            listening
                ? (_cancelRecording ? '松开取消本次输入' : '松手识别 · 上滑取消')
                : recognizing
                    ? '正在识别并输入到 Mac…'
                    : phase == Phase.review
                        ? '确认文字后才会发送'
                        : '长按说话 · 轻点回车',
            style: TextStyle(
              color: _cancelRecording ? VRTokens.recording : VRTokens.screenTextMuted,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleControl extends StatelessWidget {
  const _CircleControl({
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
      style: IconButton.styleFrom(
        backgroundColor: Colors.white.withValues(alpha: 0.08),
        disabledBackgroundColor: Colors.white.withValues(alpha: 0.03),
      ),
      icon: Icon(icon, size: 21, color: onPressed == null ? Colors.white30 : Colors.white),
    );
  }
}

class _ScreenPill extends StatelessWidget {
  const _ScreenPill({required this.text, required this.icon, required this.color});

  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 560),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: _panelScrim, borderRadius: BorderRadius.circular(18)),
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
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(color: const Color(0xF2111827), borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('识别完成，确认后输入；发送不会自动回车',
              style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            minLines: 1,
            maxLines: 4,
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
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('fullscreenReviewSend'),
                onPressed: widget.busy ? null : () => widget.onSend(_controller.text),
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
