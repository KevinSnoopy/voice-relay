import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/state/history_entry.dart';
import 'package:voicerelay/ui/components.dart';
import 'package:voicerelay/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shared UI atoms render', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: const Scaffold(
        body: Column(
          children: [
            VrSectionTitle('设备', large: true, trailing: Icon(Icons.add)),
            VrCardSurface(child: Text('卡片内容')),
            VrEmptyState(
              icon: Icons.history_rounded,
              title: '还没有记录',
              message: '识别后会出现在这里。',
            ),
            VrStatusDot(active: true),
            VrStatusDot(active: false),
          ],
        ),
      ),
    ));

    expect(find.text('设备'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.text('卡片内容'), findsOneWidget);
    expect(find.text('还没有记录'), findsOneWidget);
    expect(find.text('识别后会出现在这里。'), findsOneWidget);
    expect(find.byType(VrStatusDot), findsNWidgets(2));
  });

  testWidgets('business components render and fire callbacks', (tester) async {
    var copied = 0;
    var injected = 0;
    final entry = HistoryEntry(
      id: '1',
      at: DateTime(2026, 1, 1, 9, 30),
      text: '你好世界',
      ok: true,
      ms: 320,
      path: 'ax',
      app: '备忘录',
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: Column(
          children: [
            const VrStatusPill(label: '已连接', color: vrSuccess),
            const VrDeviceCard(name: 'My MacBook Pro', subtitle: '已连接 · 局域网', online: true),
            VrHistoryTile(
              entry: entry,
              onCopy: () => copied++,
              onInject: () => injected++,
              onDelete: () {},
            ),
          ],
        ),
      ),
    ));

    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('My MacBook Pro'), findsOneWidget);
    expect(find.text('你好世界'), findsOneWidget);
    expect(find.text('已上屏'), findsOneWidget);

    await tester.tap(find.byTooltip('复制'));
    await tester.tap(find.byTooltip('重新输入到 Mac'));
    expect(copied, 1);
    expect(injected, 1);
  });

  testWidgets('mode selector and record button', (tester) async {
    String? picked;
    bool? confirm;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: Column(
          children: [
            VrModeSelector(
              options: const [
                VrModeOption(id: 'a', label: '模式A', hint: '提示A'),
                VrModeOption(id: 'b', label: '模式B', hint: '提示B'),
              ],
              selectedId: 'a',
              onSelect: (id) => picked = id,
              confirmMode: false,
              onConfirmChanged: (value) => confirm = value,
            ),
            VrRecordButton(
              listening: false,
              enabled: true,
              level: 0,
              onDown: (_) {},
              onMove: (_) {},
              onUp: (_) {},
              onCancel: (_) {},
            ),
          ],
        ),
      ),
    ));

    expect(find.text('输入模式'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

    await tester.tap(find.text('模式B'));
    await tester.pumpAndSettle();
    expect(picked, 'b');
    await tester.tap(find.text('确认后发送'));
    await tester.pumpAndSettle();
    expect(confirm, isTrue);
  });

  testWidgets('review card, level bar and quick phrases', (tester) async {
    String? sent;
    var cancelled = false;
    String? phrase;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: Column(
          children: [
            VrReviewCard(
              initialText: '草稿文本',
              rawText: '原始识别',
              latencyMs: 300,
              modeLabel: '润色+翻译',
              busy: false,
              onCancel: () => cancelled = true,
              onSend: (text) => sent = text,
            ),
            const VrLevelBar(value: 250),
            VrQuickPhrases(
              phrases: const ['收到', '好的'],
              busy: false,
              onTap: (value) => phrase = value,
            ),
          ],
        ),
      ),
    ));

    expect(find.text('确认后发送'), findsOneWidget);
    expect(find.text('润色+翻译'), findsOneWidget);
    expect(find.text('原文：原始识别'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1.0);

    await tester.enterText(find.byType(TextField), '修改后的文本');
    await tester.tap(find.text('发送到 Mac'));
    await tester.pumpAndSettle();
    expect(sent, '修改后的文本');

    await tester.tap(find.text('取消'));
    expect(cancelled, isTrue);

    await tester.tap(find.text('好的'));
    await tester.pumpAndSettle();
    expect(phrase, '好的');
  });

  testWidgets('recent inputs card shows latest items and callbacks', (tester) async {
    HistoryEntry entry(String id, String text) => HistoryEntry(
          id: id,
          at: DateTime(2026, 1, 1, 9, 0),
          text: text,
          ok: true,
          ms: 200,
          path: 'ax',
          app: '备忘录',
        );
    final entries = [entry('1', '第一条'), entry('2', '第二条'), entry('3', '第三条')];
    var opened = false;
    HistoryEntry? tapped;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: VrRecentInputs(
          entries: entries,
          onOpenAll: () => opened = true,
          onTapEntry: (value) => tapped = value,
        ),
      ),
    ));

    expect(find.text('最近输入'), findsOneWidget);
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
    expect(find.text('第三条'), findsNothing);

    await tester.tap(find.text('第一条'));
    expect(tapped?.id, '1');

    await tester.tap(find.text('查看全部'));
    expect(opened, isTrue);
  });
}
