import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/transport/transport.dart';

/// Transport that never answers streamStop, so the client stays in the
/// "waiting for recognition" state the way a busy Mac would.
class _SilentResultTransport implements RelayTransport {
  final _incoming = StreamController<List<int>>.broadcast(sync: true);
  final _decoder = FrameDecoder();
  final List<int> sent = <int>[];

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {}

  @override
  void send(List<int> bytes) {
    sent.addAll(bytes);
    for (final frame in _decoder.add(bytes)) {
      switch (frame.type) {
        case MsgType.hello:
          _incoming.add(Frame(
            type: MsgType.helloAck,
            payload: encodeJson(<String, dynamic>{
              'v': 1,
              'name': '测试 Mac',
              'mid': 'test-mac',
              'backend': 'A',
              'perms': <String, bool>{'accessibility': true},
              'challenge': base64Encode(List<int>.filled(32, 1)),
              'model': '已加载',
            }),
          ).encode());
          break;
        case MsgType.auth:
          _incoming.add(Frame(
            type: MsgType.authOk,
            payload: encodeJson(<String, dynamic>{'session': 'test-session'}),
          ).encode());
          break;
        case MsgType.command:
          _incoming.add(Frame(
            type: MsgType.commandAck,
            payload: encodeJson(<String, dynamic>{
              'sub': frame.payload[0],
              'ok': true,
              'code': 'ok',
            }),
          ).encode());
          break;
        case MsgType.ping:
          _incoming.add(Frame(type: MsgType.pong, payload: frame.payload).encode());
          break;
        default:
          break;
      }
    }
  }

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) await _incoming.close();
  }
}

void main() {
  test('cancelRecognition abandons the pending result wait', () async {
    final transport = _SilentResultTransport();
    final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
    client.connectWith(transport, code: '123456', name: '测试手机');
    await Future<void>.delayed(Duration.zero);
    expect(client.isConnected, isTrue);

    Object? failure;
    final pending = client
        .stopStream(mode: 'raw')
        .then<RelayResult?>((value) => value, onError: (Object error) {
      failure = error;
      return null;
    });
    await Future<void>.delayed(Duration.zero);
    expect(failure, isNull, reason: '识别尚未返回时不应有错误');

    await client.cancelRecognition();
    await pending;
    await Future<void>.delayed(Duration.zero);

    expect(failure, isA<RecognitionCancelled>());

    client.close();
    await Future<void>.delayed(Duration.zero);
  });

  test('cancelRecognition asks the Mac to drop the utterance', () async {
    final transport = _SilentResultTransport();
    final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
    client.connectWith(transport, code: '123456', name: '测试手机');
    await Future<void>.delayed(Duration.zero);

    client.stopStream(mode: 'raw').then<RelayResult?>((value) => value, onError: (Object _) => null);
    await Future<void>.delayed(Duration.zero);

    await client.cancelRecognition();
    await Future<void>.delayed(Duration.zero);

    final decoder = FrameDecoder();
    bool sawCancel = false;
    for (final frame in decoder.add(transport.sent)) {
      if (frame.type == MsgType.command && frame.payload.isNotEmpty && frame.payload[0] == 0x07) {
        sawCancel = true;
      }
    }
    expect(sawCancel, isTrue, reason: '应向 Mac 发送 0x07 取消指令');

    client.close();
    await Future<void>.delayed(Duration.zero);
  });

  test('a dropped connection fails a pending result wait immediately', () async {
    final transport = _SilentResultTransport();
    final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
    await client.connectWith(transport, code: '123456', name: '测试手机');
    await Future<void>.delayed(Duration.zero);
    expect(client.isConnected, isTrue);

    Object? failure;
    final pending = client
        .stopStream(mode: 'raw')
        .then<RelayResult?>((value) => value, onError: (Object error) {
      failure = error;
      return null;
    });
    await Future<void>.delayed(Duration.zero);
    expect(failure, isNull);

    // Simulate the socket dying mid-recognition. The waiter must fail now,
    // not after the 25 s result timeout.
    await transport.close();
    await pending.timeout(const Duration(seconds: 3));
    expect(failure, isA<RelayException>());
    expect(client.isConnected, isFalse);

    await client.close();
  });
}
