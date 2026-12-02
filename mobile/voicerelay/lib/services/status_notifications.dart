import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ongoing Android notification for connection / recording state.
/// Implemented natively in MainActivity.kt (channel `com.voicerelay/notify`).
class StatusNotifications {
  static const MethodChannel channel = MethodChannel('com.voicerelay/notify');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Starts the foreground service that owns the ongoing notification.
  Future<void> start(String title, String text) => _invoke('start', title, text);

  /// Updates the notification shown by the running foreground service.
  Future<void> update(String title, String text) => _invoke('update', title, text);

  Future<void> _invoke(String method, String title, String text) async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>(method, <String, dynamic>{
        'title': title,
        'text': text,
      });
    } catch (_) {
      // Missing plugin or permission denied: notifications are best effort.
    }
  }

  Future<void> hide() async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}