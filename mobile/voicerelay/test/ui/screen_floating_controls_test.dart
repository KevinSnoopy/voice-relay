import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/ui/screen_floating_controls.dart';

/// 直接驱动可拖动悬浮控件的边界数学：
/// 默认位置、拖动、越界裁剪、边缘吸附、复位、以及 canDrag 禁用拖动。
/// 这些分支在全屏页用例里只能间接覆盖，单独钉住更容易定位回归。
void main() {
  const area = Size(400, 300);
  const footprint = Size(60, 60);
  const targetKey = Key('target');

  Widget harness(
    FloatingControlController controller, {
    Alignment alignment = Alignment.topLeft,
    Size box = area,
    Size boxFootprint = footprint,
    bool? canDrag,
    VoidCallback? onDragStart,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: box.width,
          height: box.height,
          child: DraggableFloatingControl(
            controller: controller,
            footprint: boxFootprint,
            defaultAlignment: alignment,
            canDrag: canDrag == null ? null : () => canDrag,
            onDragStart: onDragStart,
            child: Container(
              key: targetKey,
              width: 40,
              height: 40,
              color: const Color(0xFFFF0000),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('the control starts at the aligned corner with the edge inset', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    // 占位 60×60、边距 12：左上角时中心在 (42,42)，控件 40×40 落在 (22,22)。
    final rect = tester.getRect(find.byKey(targetKey));
    expect(rect.left, closeTo(22, 0.5));
    expect(rect.top, closeTo(22, 0.5));
  });

  testWidgets('dragging moves the control with the finger', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    final before = tester.getRect(find.byKey(targetKey));
    final gesture = await tester.startGesture(before.center);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(120, 60));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final after = tester.getRect(find.byKey(targetKey));
    expect(after.left - before.left, closeTo(120, 1));
    expect(after.top - before.top, closeTo(60, 1));
    expect(controller.center, isNotNull);
  });

  testWidgets('dragging outside the area is clamped back inside', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(targetKey)));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(2000, 2000));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final rect = tester.getRect(find.byKey(targetKey));
    expect(rect.right, lessThanOrEqualTo(area.width));
    expect(rect.bottom, lessThanOrEqualTo(area.height));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));
  });

  testWidgets('releasing near an edge snaps the control flush to it', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    // 拖到离左边 6px 的位置（小于 24px 的吸附阈值）。
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(targetKey)));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(-14, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 吸附后占位左边贴容器左边：中心 x = 30，控件左边缘 = 10。
    final rect = tester.getRect(find.byKey(targetKey));
    expect(rect.left, closeTo(10, 1));
  });

  testWidgets('a footprint larger than the area never produces a negative position', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(
      controller,
      box: const Size(200, 120),
      boxFootprint: const Size(600, 600),
    ));
    await tester.pump();

    final rect = tester.getRect(find.byKey(targetKey));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(targetKey)));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(-500, -500));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final moved = tester.getRect(find.byKey(targetKey));
    expect(moved.left, greaterThanOrEqualTo(0));
    expect(moved.top, greaterThanOrEqualTo(0));
  });

  testWidgets('reset puts the control back at its default position', (tester) async {
    final controller = FloatingControlController();
    await tester.pumpWidget(harness(controller));
    await tester.pump();

    final before = tester.getRect(find.byKey(targetKey));
    final gesture = await tester.startGesture(before.center);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(150, 90));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(tester.getRect(find.byKey(targetKey)).left, greaterThan(before.left));

    controller.reset();
    await tester.pump();

    final after = tester.getRect(find.byKey(targetKey));
    expect(after.left, closeTo(before.left, 0.5));
    expect(after.top, closeTo(before.top, 0.5));
  });

  testWidgets('canDrag false ignores the drag and keeps the position', (tester) async {
    final controller = FloatingControlController();
    var dragStarted = false;
    await tester.pumpWidget(harness(
      controller,
      canDrag: false,
      onDragStart: () => dragStarted = true,
    ));
    await tester.pump();

    final before = tester.getRect(find.byKey(targetKey));
    final gesture = await tester.startGesture(before.center);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(140, 80));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final after = tester.getRect(find.byKey(targetKey));
    expect(after.left, closeTo(before.left, 0.5));
    expect(after.top, closeTo(before.top, 0.5));
    expect(dragStarted, isFalse);
    expect(controller.center, isNull);
  });
}
