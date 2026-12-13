import 'package:flutter/widgets.dart';

/// 全屏观看页的「点到哪」坐标换算。
///
/// 画面是 contain 铺满视口的：视频按原比例缩放，多余的部分留成黑边。
/// 页面还能双指缩放平移，所以还要先把视口坐标还原成视频视图的坐标。
/// 换算本身是纯计算，单独放这里便于单测。
class VideoPointMapper {
  const VideoPointMapper._();

  /// 把视口里的点换算成视频内的归一化坐标（0..1）。
  ///
  /// - [viewportPoint] 视口坐标（与 InteractiveViewer 的视口一致）。
  /// - [viewportSize] 视口尺寸，视频视图未缩放时与它相同。
  /// - [videoAspect] 视频宽高比（Mac 端推的编码尺寸）。
  /// - [transform] InteractiveViewer 当前的变换矩阵，用于还原缩放平移。
  /// - 返回 null 表示点落在黑边上，没有对应的画面内容。
  static Offset? toNormalized({
    required Offset viewportPoint,
    required Size viewportSize,
    required double videoAspect,
    required Matrix4 transform,
  }) {
    if (videoAspect <= 0 || viewportSize.isEmpty) return null;

    // 还原缩放/平移：矩阵是「视频视图 → 视口」，取逆变换得到视频视图坐标。
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0) return null;
    final local = MatrixUtils.transformPoint(inverse, viewportPoint);

    final videoSize = containSize(videoAspect: videoAspect, viewport: viewportSize);
    final videoRect = Rect.fromCenter(
      center: viewportSize.center(Offset.zero),
      width: videoSize.width,
      height: videoSize.height,
    );
    if (videoRect.width <= 0 || videoRect.height <= 0) return null;

    final nx = (local.dx - videoRect.left) / videoRect.width;
    final ny = (local.dy - videoRect.top) / videoRect.height;
    // 黑边上没有画面内容，交给调用方忽略。
    if (nx < 0 || nx > 1 || ny < 0 || ny > 1) return null;
    return Offset(nx, ny);
  }

  /// contain 铺满时视频在视口里的实际尺寸。
  static Size containSize({required double videoAspect, required Size viewport}) {
    if (videoAspect <= 0 || viewport.isEmpty) return Size.zero;
    final viewportAspect = viewport.width / viewport.height;
    if (viewportAspect > videoAspect) {
      // 视口更宽：上下留黑边。
      final height = viewport.height;
      return Size(height * videoAspect, height);
    }
    // 视口更高：左右留黑边。
    final width = viewport.width;
    return Size(width, width / videoAspect);
  }
}
