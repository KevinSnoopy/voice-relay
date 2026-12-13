import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voicerelay/audio/recorder.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const channel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });

  test('cancel requested while recorder starts does not recognize or inject', () async {
    final harness = await _startAndRequestStop(cancel: true);

    expect(harness.client.cancelCalls, 1);
    expect(harness.client.stopStreamCalls, 0);
    expect(harness.state.phase, Phase.connected);
  });

  test('swipe cancellation requested while recorder starts also wins', () async {
    final harness = await _startAndRequestStop(cancel: false, swipeCancel: true);

    expect(harness.client.cancelCalls, 1);
    expect(harness.client.stopStreamCalls, 0);
  });

  test('ordinary release while recorder starts still stops and recognizes', () async {
    final harness = await _startAndRequestStop(cancel: false);

    expect(harness.client.cancelCalls, 0);
    expect(harness.client.stopStreamCalls, 1);
    expect(harness.state.phase, Phase.delivered);
  });
}

Future<_Harness> _startAndRequestStop({required bool cancel, bool swipeCancel = false}) async {
  final client = _FakeClient();
  final recorder = _ControllableRecorder();
  final state = AppState(injectedClient: client, injectedRecorder: recorder);
  addTearDown(state.dispose);
  state.phase = Phase.connected;

  final starting = state.startRecording();
  await Future<void>.delayed(Duration.zero);
  expect(state.recordingStarting, isTrue);

  if (swipeCancel) state.markSwipeCancel();
  final stopping = state.stopRecording(cancel: cancel);
  recorder.releaseStart();
  await starting;
  await stopping;
  return _Harness(state, client);
}

class _Harness {
  _Harness(this.state, this.client);

  final AppState state;
  final _FakeClient client;
}

class _FakeClient extends VoiceRelayClient {
  int cancelCalls = 0;
  int stopStreamCalls = 0;

  @override
  bool get isConnected => true;

  @override
  void startStream({bool livePreview = false}) {}

  @override
  void sendPcm(List<int> chunk) {}

  @override
  Future<void> cancelStream() async {
    cancelCalls++;
  }

  @override
  Future<RelayResult> stopStream({String mode = 'raw', String? lang, bool inject = true}) async {
    stopStreamCalls++;
    return RelayResult(ok: true, text: '已输入', ms: 1, len: 3);
  }

  @override
  Future<void> close() async {}
}

class _ControllableRecorder extends MicRecorder {
  final Completer<void> _startGate = Completer<void>();
  int stopCalls = 0;

  void releaseStart() => _startGate.complete();

  @override
  Future<void> start(void Function(Uint8List chunk) onData) => _startGate.future;

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}
}
