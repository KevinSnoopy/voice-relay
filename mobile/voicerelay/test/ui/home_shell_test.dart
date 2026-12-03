import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/state/app_state.dart';
import 'package:voicerelay/ui/screens.dart';
import 'package:voicerelay/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('connected shell exposes four tabs and switches pages', (tester) async {
    final state = AppState();
    state.screen = AppScreen.home;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: RootScreen(state: state),
    ));
    await tester.pump();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    for (final label in ['输入', '历史', '设备', '设置']) {
      expect(
        find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
        findsOneWidget,
      );
    }

    Future<void> tapTab(String label) async {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await tester.pumpAndSettle();
    }

    await tapTab('历史');
    expect(find.text('历史记录'), findsOneWidget);

    await tapTab('设备');
    expect(find.text('已保存的 Mac'), findsOneWidget);
    expect(find.text('断开这台 Mac'), findsNothing);
    expect(find.text('添加 / 切换 Mac'), findsOneWidget);

    await tapTab('设置');
    expect(find.text('Mac IP'), findsOneWidget);
    expect(find.text('历史记录'), findsNothing);
    expect(find.text('断开这台 Mac'), findsNothing);

    await tapTab('输入');
    expect(find.text('未连接 Mac'), findsWidgets);

    state.dispose();
  });
}