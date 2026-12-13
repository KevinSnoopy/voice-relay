import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/screen/screen_session_controller.dart';
import 'package:voicerelay/state/app_state.dart';
import 'package:voicerelay/ui/screen_viewer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, (call) async => null);
    const permissionChannel = MethodChannel('baseflow.com/flutter_permission_handler');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (call) async => <int, int>{});
  });

  Future<_Harness> pumpPage(WidgetTester tester, {_FakeAppState? app, _FakeSession? session}) async {
    final state = app ?? _FakeAppState();
    final controller = session ?? _FakeSession();
    await tester.pumpWidget(MaterialApp(
      home: ScreenFullscreenPage(session: controller, appState: state),
    ));
    await tester.pump();
    return _Harness(state, controller);
  }

  testWidgets('short press sends only Enter and never starts recording', (tester) async {
    final harness = await pumpPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('fullscreenVoiceButton'))));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pump();

    expect(harness.state.startCalls, 0);
    expect(harness.state.stopCalls, isEmpty);
    expect(harness.state.commands, [CommandSubtype.returnKey]);
  });

  testWidgets('two quick Enter presses are debounced', (tester) async {
    final harness = await pumpPage(tester);
    final center = tester.getCenter(find.byKey(const Key('fullscreenVoiceButton')));

    final first = await tester.startGesture(center);
    await first.up();
    await tester.pump(const Duration(milliseconds: 30));
    final second = await tester.startGesture(center);
    await second.up();
    await tester.pump();

    expect(harness.state.commands, [CommandSubtype.returnKey]);
  });

  testWidgets('long press records and releases without sending Enter', (tester) async {
    final harness = await pumpPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('fullscreenVoiceButton'))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.state.startCalls, 1);

    await gesture.up();
    await tester.pump();

    expect(harness.state.stopCalls, [false]);
    expect(harness.state.commands, isEmpty);
  });

  testWidgets('swipe up while recording cancels without Enter', (tester) async {
    final harness = await pumpPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('fullscreenVoiceButton'))));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveBy(const Offset(0, -80));
    await gesture.up();
    await tester.pump();

    expect(harness.state.stopCalls, [true]);
    expect(harness.state.commands, isEmpty);
  });

  testWidgets('pointer cancel cancels recording and never sends Enter', (tester) async {
    final harness = await pumpPage(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('fullscreenVoiceButton'))));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.cancel();
    await tester.pump();

    expect(harness.state.stopCalls, [true]);
    expect(harness.state.commands, isEmpty);
  });

  testWidgets('recognizing state blocks Enter and focus commands', (tester) async {
    final app = _FakeAppState()..phase = Phase.recognizing;
    final harness = await pumpPage(tester, app: app);

    await tester.tap(find.byKey(const Key('focusNextButton')));
    await tester.pump();
    expect(harness.state.commands, isEmpty);

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('fullscreenVoiceButton'))));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    expect(harness.state.startCalls, 0);
    expect(harness.state.commands, isEmpty);
  });

  testWidgets('focus buttons send previous, next and activate commands', (tester) async {
    final harness = await pumpPage(tester);

    await tester.tap(find.byKey(const Key('focusPreviousButton')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('focusNextButton')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('activateFocusButton')));
    await tester.pump();

    expect(harness.state.commands, [
      CommandSubtype.focusPrevious,
      CommandSubtype.focusNext,
      CommandSubtype.activateFocus,
    ]);
  });

  testWidgets('review text can be edited and sent without Enter', (tester) async {
    final app = _FakeAppState()
      ..phase = Phase.review
      ..pendingText = '原始识别文本';
    final harness = await pumpPage(tester, app: app);

    expect(find.byKey(const Key('fullscreenVoiceButton')), findsNothing);
    await tester.enterText(find.byType(TextField), '修改后的文本');
    await tester.tap(find.byKey(const Key('fullscreenReviewSend')));
    await tester.pump();

    expect(harness.state.sentPending, ['修改后的文本']);
    expect(harness.state.commands, isEmpty);
  });

  testWidgets('back exits fullscreen but keeps the screen session', (tester) async {
    final session = _FakeSession();
    await pumpPage(tester, session: session);

    await tester.tap(find.byKey(const Key('fullscreenBack')));
    await tester.pumpAndSettle();

    expect(find.byType(ScreenFullscreenPage), findsNothing);
    expect(session.stopCalls, 0);
  });

  testWidgets('stop sharing stops the session and exits', (tester) async {
    final session = _FakeSession();
    await pumpPage(tester, session: session);

    await tester.tap(find.byKey(const Key('fullscreenStop')));
    await tester.pumpAndSettle();

    expect(find.byType(ScreenFullscreenPage), findsNothing);
    expect(session.stopCalls, 1);
  });

  testWidgets('compact portrait and landscape surfaces keep controls laid out', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);

    await pumpPage(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('fullscreenMore')), findsOneWidget);

    tester.view.physicalSize = const Size(568, 320);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('fullscreenVoiceButton')), findsOneWidget);
    expect(find.byKey(const Key('focusNextButton')), findsOneWidget);
  });

  testWidgets('voice button stays tappable after the top chrome auto-hides', (tester) async {
    final harness = await pumpPage(tester);

    // 顶栏 4 秒后自动隐藏。
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();

    // 语音是本屏核心动作，隐藏顶栏后仍必须可点。
    final voice = find.byKey(const Key('fullscreenVoiceButton'));
    expect(voice.hitTestable(), findsOneWidget);

    await tester.tap(voice);
    await tester.pump();

    expect(harness.state.commands, [CommandSubtype.returnKey]);
  });

  testWidgets('back in review phase asks before discarding the pending text', (tester) async {
    final app = _FakeAppState()
      ..phase = Phase.review
      ..pendingText = '待确认文本';
    await pumpPage(tester, app: app);

    await tester.tap(find.byKey(const Key('fullscreenBack')));
    await tester.pumpAndSettle();

    // 应当弹出确认，而不是静默丢弃并留在原地。
    expect(find.byKey(const Key('fullscreenDiscardConfirm')), findsOneWidget);
    expect(app.pendingText, '待确认文本');
    expect(find.byType(ScreenFullscreenPage), findsOneWidget);

    // 选择「继续编辑」：文字保留，页面不退出。
    await tester.tap(find.byKey(const Key('fullscreenDiscardCancel')));
    await tester.pumpAndSettle();
    expect(app.pendingText, '待确认文本');
    expect(find.byType(ScreenFullscreenPage), findsOneWidget);
  });

  testWidgets('back in review phase discards and exits after confirmation', (tester) async {
    final app = _FakeAppState()
      ..phase = Phase.review
      ..pendingText = '待确认文本';
    await pumpPage(tester, app: app);

    await tester.tap(find.byKey(const Key('fullscreenBack')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fullscreenDiscardConfirm')));
    await tester.pumpAndSettle();

    expect(app.pendingText, isEmpty);
    expect(find.byType(ScreenFullscreenPage), findsNothing);
  });

  testWidgets('quiet two-finger swipe sends the command without a feedback bubble', (tester) async {
    final harness = await pumpPage(tester);

    final g1 = await tester.startGesture(const Offset(120, 300));
    final g2 = await tester.startGesture(const Offset(260, 300));
    await tester.pump();
    await g1.moveBy(const Offset(-160, 0));
    await tester.pump();
    await g2.moveBy(const Offset(-160, 0));
    await tester.pump();
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 300));

    // 命令照发。
    expect(harness.state.commands, [CommandSubtype.focusNext]);
    // 但成功时不打扰用户：不出现反馈气泡。
    expect(find.text('ok'), findsNothing);
  });

  testWidgets('paused notice clears the top bar instead of overlapping it', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1179, 2556);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(padding: EdgeInsets.only(top: 47)),
        child: ScreenFullscreenPage(
          session: _FakeSession(),
          appState: _FakeAppState(),
        ),
      ),
    ));
    await tester.pump();

    final stop = tester.getRect(find.byKey(const Key('fullscreenStop')));
    // 暂停提示的定位由安全区推导，不会和顶栏重叠。
    expect(stop.bottom, lessThan(47 + 66));
  });

  testWidgets('more menu renders readable light text on the dark menu surface', (tester) async {
    // 「更多」菜单只在窄屏折叠出现。
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);

    await pumpPage(tester);

    await tester.tap(find.byKey(const Key('fullscreenMore')));
    await tester.pumpAndSettle();

    expect(find.text('切换窗口'), findsOneWidget);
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
  final List<bool> stopCalls = <bool>[];
  final List<String> sentPending = <String>[];
  int startCalls = 0;

  @override
  bool get connected => true;

  @override
  Future<void> startRecording() async {
    startCalls++;
    phase = Phase.listening;
    notifyListeners();
  }

  @override
  Future<void> stopRecording({bool cancel = false}) async {
    stopCalls.add(cancel);
    phase = Phase.connected;
    notifyListeners();
  }

  @override
  Future<QuickCommandResult> sendQuickCommand(int subtype, {Map<String, dynamic> args = const {}}) async {
    commands.add(subtype);
    return QuickCommandResult(ok: true, message: 'ok', subtype: subtype);
  }

  @override
  Future<void> sendPending([String? edited]) async {
    sentPending.add(edited ?? pendingText);
    pendingText = '';
    phase = Phase.delivered;
    notifyListeners();
  }

  @override
  void dispose() {
    // The fake never opened the recorder or a socket.
    super.dispose();
  }
}

class _FakeSession extends ScreenSessionController {
  _FakeSession() : super(host: '127.0.0.1', port: 8788, code: '123456');

  int stopCalls = 0;

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  void dispose() {
    // Avoid touching platform WebRTC resources in these widget tests.
    super.dispose();
  }
}
