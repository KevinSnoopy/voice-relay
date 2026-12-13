import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/ui/screen_focus_gestures.dart';

void main() {
  test('two-finger horizontal swipe emits one focus command per gesture', () {
    final next = <bool>[];
    final tracker = ScreenFocusGestureTracker(scale: () => 1, onSwipe: next.add);

    tracker.pointerDown(1, const Offset(200, 300));
    tracker.pointerDown(2, const Offset(260, 300));
    tracker.pointerMove(1, const Offset(100, 305));
    tracker.pointerMove(2, const Offset(160, 305));
    tracker.pointerMove(1, const Offset(20, 305));
    tracker.pointerMove(2, const Offset(80, 305));

    expect(next, [true]);

    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 200));
    tracker.pointerUp(2, timeStamp: const Duration(milliseconds: 210));
    tracker.pointerDown(1, const Offset(260, 300));
    tracker.pointerDown(2, const Offset(320, 300));
    tracker.pointerMove(1, const Offset(380, 300));
    tracker.pointerMove(2, const Offset(440, 300));

    expect(next, [true, false]);
  });

  test('vertical movement does not switch fields', () {
    final swipes = <bool>[];
    final tracker = ScreenFocusGestureTracker(scale: () => 1, onSwipe: swipes.add);

    tracker.pointerDown(1, const Offset(200, 300));
    tracker.pointerDown(2, const Offset(260, 300));
    tracker.pointerMove(1, const Offset(180, 420));
    tracker.pointerMove(2, const Offset(240, 420));

    expect(swipes, isEmpty);
  });

  test('pinch to zoom wins over horizontal swipe and tap', () {
    var taps = 0;
    final swipes = <bool>[];
    final tracker = ScreenFocusGestureTracker(
      scale: () => 1,
      onSwipe: swipes.add,
      onTwoFingerTap: () => taps++,
    );

    tracker.pointerDown(1, const Offset(200, 300));
    tracker.pointerDown(2, const Offset(260, 300));
    tracker.pointerMove(1, const Offset(120, 300));
    tracker.pointerMove(2, const Offset(340, 300));
    tracker.pointerMove(1, const Offset(20, 300));
    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 200));
    tracker.pointerUp(2, timeStamp: const Duration(milliseconds: 210));

    expect(swipes, isEmpty);
    expect(taps, 0);
  });

  test('an already zoomed surface never swipes fields', () {
    final swipes = <bool>[];
    final tracker = ScreenFocusGestureTracker(scale: () => 2, onSwipe: swipes.add);

    tracker.pointerDown(1, const Offset(200, 300));
    tracker.pointerDown(2, const Offset(260, 300));
    tracker.pointerMove(1, const Offset(80, 300));
    tracker.pointerMove(2, const Offset(140, 300));

    expect(swipes, isEmpty);
  });

  test('two-finger tap activates focus only when movement and duration are small', () {
    var taps = 0;
    final tracker = ScreenFocusGestureTracker(
      scale: () => 1,
      onTwoFingerTap: () => taps++,
    );

    tracker.pointerDown(1, const Offset(200, 300), timeStamp: Duration.zero);
    tracker.pointerDown(2, const Offset(260, 300), timeStamp: const Duration(milliseconds: 20));
    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 100));
    tracker.pointerUp(2, timeStamp: const Duration(milliseconds: 110));
    expect(taps, 1);

    tracker.pointerDown(1, const Offset(200, 300), timeStamp: Duration.zero);
    tracker.pointerDown(2, const Offset(260, 300), timeStamp: const Duration(milliseconds: 20));
    tracker.pointerMove(1, const Offset(250, 300));
    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 100));
    tracker.pointerUp(2, timeStamp: const Duration(milliseconds: 110));
    expect(taps, 1);

    tracker.pointerDown(1, const Offset(200, 300), timeStamp: Duration.zero);
    tracker.pointerDown(2, const Offset(260, 300), timeStamp: const Duration(milliseconds: 20));
    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 500));
    tracker.pointerUp(2, timeStamp: const Duration(milliseconds: 510));
    expect(taps, 1);
  });

  test('pointer cancel consumes the gesture', () {
    final swipes = <bool>[];
    var taps = 0;
    final tracker = ScreenFocusGestureTracker(
      scale: () => 1,
      onSwipe: swipes.add,
      onTwoFingerTap: () => taps++,
    );

    tracker.pointerDown(1, const Offset(200, 300));
    tracker.pointerDown(2, const Offset(260, 300));
    tracker.pointerCancel(2);
    tracker.pointerUp(1, timeStamp: const Duration(milliseconds: 100));

    expect(swipes, isEmpty);
    expect(taps, 0);
  });
}
