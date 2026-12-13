import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/state/app_state.dart';
import 'package:voicerelay/ui/screens.dart';
import 'package:voicerelay/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'create') return null;
      return null;
    });
    const permission = MethodChannel('baseflow.com/flutter_permission_handler');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(permission, (call) async => <int, int>{});
  });

  test('focus status distinguishes ready, selectable and blocked states', () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.refreshPermissions();

    state.frontEditable = true;
    state.frontFieldCount = 4;
    state.frontFocusedIndex = 2;
    expect(macFocusStatusText(state), '可直接输入 · 输入框 2/4');

    state.frontEditable = false;
    state.frontFocusReason = 'no_focus';
    state.frontFieldCount = 3;
    state.frontFocusedIndex = null;
    expect(macFocusStatusText(state), '当前未输入 · 有 3 个可选输入框');

    state.frontFieldCount = 0;
    expect(macFocusStatusText(state), contains('未发现可编辑输入框'));

    state.frontFieldCount = null;
    expect(macFocusStatusText(state), contains('可尝试自动选择输入框'));

    state.frontFocusReason = 'no_accessibility';
    expect(macFocusStatusText(state), contains('辅助功能权限'));

    state.frontFocusReason = 'secure_input';
    expect(macFocusStatusText(state), contains('安全输入'));

    state.frontFocusReason = 'not_editable';
    state.frontFieldCount = 3;
    expect(macFocusStatusText(state), '当前焦点不是文本框 · 发现 3 个可选输入框');
    state.frontFieldCount = null;
    expect(macFocusStatusText(state), contains('不是可编辑文本框'));
  });

  test('legacy state without a reason keeps the original conservative copy', () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.refreshPermissions();
    state.frontEditable = false;

    expect(macFocusStatusText(state), '当前 App 没有可输入焦点');
  });

  testWidgets('state update renders focus and selection command reaches Mac', (tester) async {
    final client = _FocusClient();
    final state = AppState(injectedClient: client);
    state.screen = AppScreen.home;
    state.host = '';
    state.phase = Phase.connected;
    addTearDown(state.dispose);
    await tester.runAsync(state.refreshPermissions);

    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: AnimatedBuilder(animation: state, builder: (context, _) => RootScreen(state: state)),
    ));
    await tester.pump();

    client.emitFocus(editable: false, reason: 'no_focus', count: 3);
    await tester.pump();
    expect(find.text('当前未输入 · 有 3 个可选输入框'), findsOneWidget);
    expect(find.text('选输入框'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('selectInputField')));
    await tester.tap(find.byKey(const Key('selectInputField')));
    await tester.pump();
    expect(client.commands, [CommandSubtype.activateFocus]);
    await tester.pump(const Duration(milliseconds: 500));

    client.emitFocus(editable: true, count: 3, index: 1, focus: '文本区 · 搜索');
    await tester.pump();
    expect(find.text('可直接输入 · 输入框 1/3'), findsOneWidget);
    expect(find.text('焦点：文本区 · 搜索'), findsOneWidget);
    expect(find.text('选输入框'), findsNothing);

    client.emitFocus(editable: false, reason: 'no_accessibility', count: 3);
    await tester.pump();
    expect(find.textContaining('缺少辅助功能权限'), findsOneWidget);
    expect(find.byKey(const Key('selectInputField')), findsNothing);
  });
}

class _FocusClient extends VoiceRelayClient {
  final List<int> commands = <int>[];

  @override
  bool get isConnected => true;

  @override
  String get transportName => '测试';

  @override
  String get codecLabel => 'pcm16';

  @override
  Future<Map<String, dynamic>> sendCommand(
    int subtype, {
    Map<String, dynamic> args = const {},
    Duration timeout = const Duration(seconds: 3),
  }) async {
    commands.add(subtype);
    return <String, dynamic>{'sub': subtype, 'ok': true, 'detail': '已选择首个输入框'};
  }

  void emitFocus({
    required bool editable,
    String? reason,
    int? count,
    int? index,
    String focus = '',
  }) {
    onFrontApp?.call(
      'Safari',
      'com.apple.Safari',
      focus,
      editable,
      reason: reason,
      fieldCount: count,
      focusedIndex: index,
    );
  }
}
