import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 悬浮控件的位置与交互状态。
///
/// 页面持有它，用于读取当前位置、判断是否被移动过，以及一键复位。
class FloatingControlController extends ChangeNotifier {
  Offset? _center;
  Offset? _defaultCenter;
  bool _dragging = false;

  /// 用户拖动后的位置；null 表示仍在默认位置。
  Offset? get center => _center;

  /// 默认位置，由控件在布局时按容器尺寸算出。
  Offset? get defaultCenter => _defaultCenter;

  bool get dragging => _dragging;

  /// 布局阶段写入默认位置。刻意不触发通知：调用发生在 build 中。
  void updateDefaultCenter(Offset? value) => _defaultCenter = value;

  void place(Offset value) {
    if (_center == value) return;
    _center = value;
    notifyListeners();
  }

  void setDragging(bool value) {
    if (_dragging == value) return;
    _dragging = value;
    notifyListeners();
  }

  /// 回到默认位置。
  void reset() {
    if (_center == null) return;
    _center = null;
    notifyListeners();
  }
}

/// 可拖动的悬浮控件。
///
/// - 位置由用户决定，拖动后停留在原地；靠近边缘时吸附到该边。
/// - 任何时刻都留在容器内，不会被刘海或圆角裁掉。
/// - [canDrag] 返回 false 时（例如录音中）忽略拖动，把手势留给控件自己。
class DraggableFloatingControl extends StatefulWidget {
  const DraggableFloatingControl({
    super.key,
    required this.child,
    required this.footprint,
    required this.defaultAlignment,
    this.controller,
    this.canDrag,
    this.onDragStart,
    this.onDragEnd,
    this.edgeInset = 12,
    this.snapDistance = 24,
  });

  /// 控件内容。
  final Widget child;

  /// 控件占位尺寸（含说明文字等附属内容），用于边界裁剪与吸附计算。
  final Size footprint;

  /// 默认位置，值为 -1 / 0 / 1，分别表示贴左、居中、贴右。
  final Alignment defaultAlignment;

  final FloatingControlController? controller;

  /// 拖动是否允许。返回 false 时本次拖动被忽略。
  final bool Function()? canDrag;

  /// 拖动真正开始（越过手势阈值）时回调，用于打断控件自身的按压状态。
  final VoidCallback? onDragStart;

  final VoidCallback? onDragEnd;

  /// 默认位置距离容器边缘的距离。
  final double edgeInset;

  /// 距离边缘小于该值时吸附。
  final double snapDistance;

  @override
  State<DraggableFloatingControl> createState() =>
      _DraggableFloatingControlState();
}

class _DraggableFloatingControlState extends State<DraggableFloatingControl> {
  Size _area = Size.zero;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant DraggableFloatingControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = constraints.biggest;
        _area = area;
        final controller = widget.controller;
        if (controller != null) {
          controller.updateDefaultCenter(_defaultCenter(area));
        }
        final center = _effectiveCenter(area);
        return CustomSingleChildLayout(
          delegate: _FloatingLayoutDelegate(position: _clamp(center, area)),
          child: GestureDetector(
            behavior: HitTestBehavior.deferToChild,
            // down：拖动从落点开始，第一段位移原样跟随手指。
            // start 会把第一段位移吞进起始点，控件会跟手滞后。
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            onPanCancel: _onPanCancel,
            child: widget.child,
          ),
        );
      },
    );
  }

  Offset _effectiveCenter(Size area) {
    final controller = widget.controller;
    return controller?.center ?? controller?.defaultCenter ?? _defaultCenter(area);
  }

  Offset _defaultCenter(Size area) {
    final width = widget.footprint.width;
    final height = widget.footprint.height;
    final inset = widget.edgeInset;
    final alignment = widget.defaultAlignment;
    final double x;
    if (alignment.x < 0) {
      x = inset + width / 2;
    } else if (alignment.x > 0) {
      x = math.max(inset + width / 2, area.width - inset - width / 2);
    } else {
      x = area.width / 2;
    }
    final double y;
    if (alignment.y < 0) {
      y = inset + height / 2;
    } else if (alignment.y > 0) {
      y = math.max(inset + height / 2, area.height - inset - height / 2);
    } else {
      y = area.height / 2;
    }
    return Offset(x, y);
  }

  Offset _clamp(Offset center, Size area) {
    final width = widget.footprint.width;
    final height = widget.footprint.height;
    final minX = math.min(width / 2, area.width / 2);
    final maxX = math.max(width / 2, area.width - width / 2);
    final minY = math.min(height / 2, area.height / 2);
    final maxY = math.max(height / 2, area.height - height / 2);
    return Offset(center.dx.clamp(minX, maxX), center.dy.clamp(minY, maxY));
  }

  /// 释放时吸附到最近的边，避免控件停在"差一点贴边"的尴尬位置。
  Offset _snap(Offset center, Size area) {
    final width = widget.footprint.width;
    final height = widget.footprint.height;
    final threshold = widget.snapDistance;
    var x = center.dx;
    var y = center.dy;
    if (center.dx - width / 2 < threshold) {
      x = width / 2;
    } else if (area.width - (center.dx + width / 2) < threshold) {
      x = area.width - width / 2;
    }
    if (center.dy - height / 2 < threshold) {
      y = height / 2;
    } else if (area.height - (center.dy + height / 2) < threshold) {
      y = area.height - height / 2;
    }
    return _clamp(Offset(x, y), area);
  }

  void _onPanStart(DragStartDetails details) {
    // 刻意不在这里开始拖动：当本控件是手势竞技场里唯一的成员时，
    // 指针抬起后的清扫也会让 pan 胜出，轻点同样会触发 onPanStart。
    // 真正的拖动以第一次 onPanUpdate（确实移动过）为准。
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (!_dragging) {
      if (widget.canDrag?.call() == false) return;
      _dragging = true;
      widget.controller?.setDragging(true);
      widget.onDragStart?.call();
    }
    final controller = widget.controller;
    if (controller == null) return;
    final current = _effectiveCenter(_area);
    controller.place(_clamp(current + details.delta, _area));
  }

  void _onPanEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final controller = widget.controller;
    controller?.setDragging(false);
    final current = controller?.center;
    if (current != null) controller?.place(_snap(current, _area));
    widget.onDragEnd?.call();
  }
  void _onPanCancel() {
    if (!_dragging) return;
    _dragging = false;
    widget.controller?.setDragging(false);
    widget.onDragEnd?.call();
  }
}

/// 把子控件按中心点定位，并按子控件实际尺寸做偏移。
class _FloatingLayoutDelegate extends SingleChildLayoutDelegate {
  _FloatingLayoutDelegate({required this.position});

  final Offset position;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    position.dx - childSize.width / 2,
    position.dy - childSize.height / 2,
  );

  @override
  bool shouldRelayout(covariant _FloatingLayoutDelegate oldDelegate) =>
      oldDelegate.position != position;
}
