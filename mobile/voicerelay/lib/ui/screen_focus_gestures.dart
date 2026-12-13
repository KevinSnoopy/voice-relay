import 'package:flutter/widgets.dart';

/// Classifies multi-finger gestures on the screen video surface.
///
/// InteractiveViewer owns scale/pan. This tracker only recognizes deliberate
/// two-finger horizontal swipes and two-finger taps. Pinch-to-zoom wins, and a
/// gesture can emit at most one focus command.
class ScreenFocusGestureTracker {
  ScreenFocusGestureTracker({
    required double Function() scale,
    this.onSwipe,
    this.onTwoFingerTap,
    this.swipeThreshold = 72,
    this.directionRatio = 1.5,
    this.tapSlop = 24,
    this.tapTimeout = const Duration(milliseconds: 350),
  }) : _scale = scale;

  final double Function() _scale;
  final void Function(bool next)? onSwipe;
  final VoidCallback? onTwoFingerTap;
  final double swipeThreshold;
  final double directionRatio;
  final double tapSlop;
  final Duration tapTimeout;

  final Map<int, _PointerSample> _pointers = <int, _PointerSample>{};
  Offset? _startCentroid;
  double _startDistance = 0;
  Duration? _startTime;
  bool _hadTwoPointers = false;
  bool _pinched = false;
  bool _consumed = false;

  void pointerDown(int id, Offset position, {Duration timeStamp = Duration.zero}) {
    if (_pointers.isEmpty) _resetGesture();
    _pointers[id] = _PointerSample(position);
    if (_pointers.length == 2) {
      _hadTwoPointers = true;
      _startCentroid = _centroid;
      _startDistance = _fingerDistance;
      _startTime = timeStamp;
      if (_scale() > 1.15) _pinched = true;
    } else if (_pointers.length > 2) {
      _consumed = true;
    }
  }

  void pointerMove(int id, Offset position) {
    final sample = _pointers[id];
    if (sample == null) return;
    sample.moveTo(position);
    final start = _startCentroid;
    if (!_hadTwoPointers || _consumed || _pinched || start == null || _pointers.length != 2) {
      return;
    }

    final distance = _fingerDistance;
    final bothMoved = _pointers.values.every((sample) => sample.maxTravel > 6);
    if (!bothMoved) return;
    // Touch events arrive one pointer at a time. During a two-finger swipe the
    // first finger temporarily changes the inter-finger distance; only treat
    // that as a pinch once both fingers have actually moved.
    if (_startDistance > 1 && distance > 1) {
      final ratio = distance / _startDistance;
      if (ratio < 0.88 || ratio > 1.12) {
        _pinched = true;
        return;
      }
    }
    if (_scale() > 1.2) {
      _pinched = true;
      return;
    }

    final delta = _centroid - start;
    if (delta.dx.abs() >= swipeThreshold && delta.dx.abs() >= delta.dy.abs() * directionRatio) {
      _consumed = true;
      // Swipe left advances to the next field; swipe right goes back.
      onSwipe?.call(delta.dx < 0);
    }
  }

  void pointerUp(int id, {Duration timeStamp = Duration.zero}) {
    if (!_pointers.containsKey(id)) return;
    if (_hadTwoPointers && !_consumed && !_pinched && _pointers.length == 2) {
      final elapsed = timeStamp - (_startTime ?? timeStamp);
      final withinSlop = _pointers.values.every((sample) => sample.maxTravel <= tapSlop);
      if (elapsed <= tapTimeout && withinSlop) {
        _consumed = true;
        onTwoFingerTap?.call();
      }
    }
    _pointers.remove(id);
    if (_pointers.isEmpty) _resetGesture();
  }

  void pointerCancel(int id) {
    _pointers.remove(id);
    _consumed = true;
    if (_pointers.isEmpty) _resetGesture();
  }

  Offset get _centroid {
    var dx = 0.0;
    var dy = 0.0;
    for (final sample in _pointers.values) {
      dx += sample.position.dx;
      dy += sample.position.dy;
    }
    final count = _pointers.length;
    return count == 0 ? Offset.zero : Offset(dx / count, dy / count);
  }

  double get _fingerDistance {
    if (_pointers.length < 2) return 0;
    final values = _pointers.values.toList(growable: false);
    return (values[0].position - values[1].position).distance;
  }

  void _resetGesture() {
    _pointers.clear();
    _startCentroid = null;
    _startDistance = 0;
    _startTime = null;
    _hadTwoPointers = false;
    _pinched = false;
    _consumed = false;
  }
}

class _PointerSample {
  _PointerSample(this.position) : start = position;

  final Offset start;
  Offset position;
  double maxTravel = 0;

  void moveTo(Offset next) {
    position = next;
    final distance = (next - start).distance;
    if (distance > maxTravel) maxTravel = distance;
  }
}
