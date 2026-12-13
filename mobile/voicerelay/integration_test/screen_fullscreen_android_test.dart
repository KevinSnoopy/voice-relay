import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/screen/screen_client.dart';
import 'package:voicerelay/screen/screen_session_controller.dart';
import 'package:voicerelay/state/app_state.dart';
import 'package:voicerelay/ui/screen_viewer.dart';

/// 在真实 Android 运行时（模拟器/真机）上验证共享屏幕全屏页。
///
/// 这些用例刻意不复用 test/ui/ 下的 host 侧 widget 测试：后者跑在无真实
/// 屏幕尺寸、无真实系统 UI 插图的测试环境里，测不出刘海遮挡与安全区问题。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<_Harness> pumpFullscreen(
    WidgetTester tester, {
    _FakeAppState? app,
    _FakeSession? session,
  }) async {
    final state = app ?? _FakeAppState();
    final controller = session ?? _FakeSession();
    await tester.pumpWidget(
      MaterialApp(
        home: ScreenFullscreenPage(session: controller, appState: state),
      ),
    );
    await tester.pump();
    return _Harness(state, controller);
  }

  testWidgets('顶栏自动隐藏后，语音主按钮仍可命中并能发送回车', (tester) async {
    final harness = await pumpFullscreen(tester);

    // 顶栏 4 秒后自动淡出。等待其真正隐藏。
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));

    final voice = find.byKey(const Key('fullscreenVoiceButton'));
    expect(voice, findsOneWidget);
    // 核心回归点：chrome 隐藏后语音按钮必须仍可命中。
    expect(voice.hitTestable(), findsOneWidget);

    await tester.tap(voice);
    await tester.pump();

    expect(harness.state.commands, contains(CommandSubtype.returnKey));
  });

  testWidgets('顶栏自动隐藏后，焦点按钮仍可命中', (tester) async {
    await pumpFullscreen(tester);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('focusNextButton')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('focusPreviousButton')).hitTestable(), findsOneWidget);
  });

  testWidgets('暂停提示不与顶栏重叠，且位于安全区之下', (tester) async {
    final session = _FakeSession(
      overrideState: ScreenState(state: 'paused', follow: true, fps: 30),
    );
    await pumpFullscreen(tester, session: session);

    final pill = find.text('画面已暂停');
    expect(pill, findsOneWidget);

    final pillRect = tester.getRect(pill);
    final topBarRect = tester.getRect(find.byKey(const Key('fullscreenTopBar')));

    // 胶囊必须完全落在顶栏下方，不能压住顶栏。
    expect(pillRect.top, greaterThanOrEqualTo(topBarRect.bottom));
  });

  testWidgets('更多菜单在深色底上使用浅色文字', (tester) async {
    await pumpFullscreen(tester);

    await tester.tap(find.byKey(const Key('fullscreenMore')));
    await tester.pumpAndSettle();

    final item = find.text('切换窗口');
    expect(item, findsOneWidget);

    // M3 的 PopupMenuItem 通过 AnimatedDefaultTextStyle 下发 labelTextStyle，
    // 所以取实际生效的 DefaultTextStyle，而不是 Text.style。
    final ctx = tester.element(item);
    final resolved = DefaultTextStyle.of(ctx).style;
    final color = resolved.color;
    expect(color, isNotNull);

    // 深色菜单底 (#111827) 上的文字必须足够亮，否则深底深字不可读。
    expect(color!.computeLuminance(), greaterThan(0.2));
  });

  testWidgets('确认阶段按返回键弹出放弃确认，文字未被丢弃', (tester) async {
    final app = _FakeAppState()..phase = Phase.review;
    app.pendingText = '尚未上屏的识别结果';
    await pumpFullscreen(tester, app: app);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('放弃这段文字？'), findsOneWidget);
    // 关键回归点：不能再静默丢弃待确认文字。
    expect(app.pendingText, '尚未上屏的识别结果');
    expect(app.discardCalls, 0);
  });

  testWidgets('确认阶段选择「继续编辑」后文字保留', (tester) async {
    final app = _FakeAppState()..phase = Phase.review;
    app.pendingText = '尚未上屏的识别结果';
    await pumpFullscreen(tester, app: app);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fullscreenDiscardCancel')));
    await tester.pumpAndSettle();

    expect(find.text('放弃这段文字？'), findsNothing);
    expect(app.pendingText, '尚未上屏的识别结果');
    expect(app.discardCalls, 0);
  });

  testWidgets('双指滑动切换焦点时保持静默，不弹出反馈气泡', (tester) async {
    final harness = await pumpFullscreen(tester);

    final first = await tester.startGesture(const Offset(150, 400));
    final second = await tester.startGesture(const Offset(230, 400));
    await tester.pump();
    await first.moveBy(const Offset(-120, 0));
    await second.moveBy(const Offset(-120, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump(const Duration(milliseconds: 500));

    // 命令照发。
    expect(harness.state.commands, contains(CommandSubtype.focusNext));
    // 但成功时不得冒出反馈气泡。
    expect(find.text('ok'), findsNothing);
  });

  testWidgets('横屏下顶栏与状态胶囊不重叠', (tester) async {
    // 模拟真实横屏尺寸（iPhone 14 横屏逻辑像素 852×393）。
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(2556, 1179);
    addTearDown(tester.view.reset);

    final session = _FakeSession(
      overrideState: ScreenState(state: 'paused', follow: true, fps: 30),
    );
    await pumpFullscreen(tester, session: session);

    final pill = tester.getRect(find.text('画面已暂停'));
    final topBar = tester.getRect(find.byKey(const Key('fullscreenTopBar')));

    expect(pill.top, greaterThanOrEqualTo(topBar.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏下悬浮控件落在安全区内，不被刘海与圆角切到', (tester) async {
    // 模拟真实横屏尺寸 + 左侧刘海安全区。
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(2556, 1179);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(left: 47, bottom: 21)),
          child: ScreenFullscreenPage(
            session: _FakeSession(),
            appState: _FakeAppState(),
          ),
        ),
      ),
    );
    await tester.pump();

    final voice = tester.getRect(find.byKey(const Key('fullscreenVoiceButton')));
    final focus = tester.getRect(find.byKey(const Key('focusNextButton')));

    // 两个悬浮控件都必须整块落在安全区内。
    expect(voice.left, greaterThanOrEqualTo(47));
    expect(voice.bottom, lessThanOrEqualTo(393 - 21));
    expect(focus.left, greaterThanOrEqualTo(47));
    expect(focus.bottom, lessThanOrEqualTo(393 - 21));
    expect(tester.takeException(), isNull);
  });
}

class _Harness {
  _Harness(this.state, this.session);

  final _FakeAppState state;
  final _FakeSession session;
}

class _FakeAppState extends AppState {
  _FakeAppState() : super(injectedClient: VoiceRelayClient());

  final List<int> commands = <int>[];
  int discardCalls = 0;

  @override
  bool get connected => true;

  @override
  Future<QuickCommandResult> sendQuickCommand(
    int subtype, {
    Map<String, dynamic> args = const {},
  }) async {
    commands.add(subtype);
    return QuickCommandResult(ok: true, message: 'ok', subtype: subtype);
  }

  @override
  void discardPending() {
    discardCalls++;
    super.discardPending();
  }

  @override
  void dispose() {
    // The fake never opened the recorder or a socket.
    super.dispose();
  }
}

class _FakeSession extends ScreenSessionController {
  _FakeSession({this.overrideState})
    : super(host: '127.0.0.1', port: 8788, code: '123456');

  final ScreenState? overrideState;

  @override
  ScreenState? get state => overrideState;

  @override
  Future<void> stop() async {}

  @override
  void dispose() {
    // Avoid touching platform WebRTC resources on device.
    super.dispose();
  }
}
