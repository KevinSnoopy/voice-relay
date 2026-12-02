import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/services/status_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('show/hide use the native notification channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      StatusNotifications.channel,
      (call) async {
        calls.add(call);
        return null;
      },
    );

    final notifications = StatusNotifications();
    await notifications.start('已连接 Mac', '按住手机说话');
    await notifications.update('正在收音…', '松手后识别');
    await notifications.hide();

    expect(calls.length, 3);
    expect(calls[0].method, 'start');
    expect(calls[0].arguments['title'], '已连接 Mac');
    expect(calls[0].arguments['text'], '按住手机说话');
    expect(calls[1].method, 'update');
    expect(calls[1].arguments['title'], '正在收音…');
    expect(calls[2].method, 'stop');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StatusNotifications.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('not a no-op on iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      StatusNotifications.channel,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    final notifications = StatusNotifications();
    await notifications.start('x', 'y');
    await notifications.hide();
    expect(calls, isEmpty);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StatusNotifications.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });
}