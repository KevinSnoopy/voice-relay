import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/ui/screen_point_mapper.dart';

/// 视口坐标 → 视频归一化坐标的换算：
/// contain 铺满的黑边、缩放平移的还原、以及黑边上的点要被丢掉。
void main() {
  testWidgets('a viewport matching the video aspect maps 1:1', (tester) async {
    const size = Size(800, 500); // 16:10，与 1600x1000 同比例
    final center = VideoPointMapper.toNormalized(
      viewportPoint: const Offset(400, 250),
      viewportSize: size,
      videoAspect: 1.6,
      transform: Matrix4.identity(),
    );
    expect(center, const Offset(0.5, 0.5));

    final topLeft = VideoPointMapper.toNormalized(
      viewportPoint: Offset.zero,
      viewportSize: size,
      videoAspect: 1.6,
      transform: Matrix4.identity(),
    );
    expect(topLeft, const Offset(0, 0));
  });

  testWidgets('letterboxed areas do not map to a video position', (tester) async {
    // 视口 800x600 比视频更"高"，contain 后上下各留 50px 黑边。
    const size = Size(800, 600);
    final inVideo = VideoPointMapper.toNormalized(
      viewportPoint: const Offset(400, 300),
      viewportSize: size,
      videoAspect: 1.6,
      transform: Matrix4.identity(),
    );
    expect(inVideo, const Offset(0.5, 0.5));

    // 上方黑边：没有对应的画面内容。
    final onBar = VideoPointMapper.toNormalized(
      viewportPoint: const Offset(400, 20),
      viewportSize: size,
      videoAspect: 1.6,
      transform: Matrix4.identity(),
    );
    expect(onBar, isNull);
  });

  testWidgets('the zoom transform is undone before mapping', (tester) async {
    // 放大 3 倍并平移：视口左上角对应的视频坐标不再是 (0,0)。
    final transform = Matrix4.identity()
      ..setEntry(0, 0, 3)
      ..setEntry(1, 1, 3)
      ..setEntry(0, 3, -200)
      ..setEntry(1, 3, -100);
    final point = VideoPointMapper.toNormalized(
      viewportPoint: const Offset(200, 150),
      viewportSize: const Size(800, 500),
      videoAspect: 1.6,
      transform: transform,
    );
    // 逆变换后落在视频坐标 (400/3, 250/3) = (133, 83)。
    expect(point!.dx, closeTo(133.3 / 800, 0.001));
    expect(point.dy, closeTo(83.3 / 500, 0.001));
  });

  testWidgets('invalid inputs are rejected instead of throwing', (tester) async {
    expect(
      VideoPointMapper.toNormalized(
        viewportPoint: Offset.zero,
        viewportSize: const Size(800, 500),
        videoAspect: 0,
        transform: Matrix4.identity(),
      ),
      isNull,
    );
    expect(
      VideoPointMapper.toNormalized(
        viewportPoint: Offset.zero,
        viewportSize: Size.zero,
        videoAspect: 1.6,
        transform: Matrix4.identity(),
      ),
      isNull,
    );
  });

  test('containSize keeps the aspect and fits inside', () {
    final wide = VideoPointMapper.containSize(videoAspect: 1.6, viewport: const Size(800, 600));
    expect(wide.width, 800);
    expect(wide.height, 500);

    final tall = VideoPointMapper.containSize(videoAspect: 0.5, viewport: const Size(800, 600));
    expect(tall.height, 600);
    expect(tall.width, 300);
  });
}
