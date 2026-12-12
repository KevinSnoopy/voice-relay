import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/transport/transport.dart';

void main() {
  test('IME submission is not parsed as confirmed delivery', () {
    final result = RelayResult.fromJson(<String, dynamic>{
      'ok': false,
      'text': '',
      'ms': 12,
      'len': 0,
      'reason': 'ime_unconfirmed',
      'path': 'ime',
      'asrMs': 0,
      'injectMs': 0,
    });

    expect(result.ok, isFalse);
    expect(result.reason, 'ime_unconfirmed');
    expect(result.path, 'ime');
    expect(result.text, isEmpty);
  });

  test('confirmed AX delivery keeps its result metadata', () {
    final result = RelayResult.fromJson(<String, dynamic>{
      'ok': true,
      'text': '你好',
      'ms': 420,
      'len': 2,
      'reason': null,
      'path': 'ax',
      'asrMs': 300,
      'injectMs': 20,
    });

    expect(result.ok, isTrue);
    expect(result.text, '你好');
    expect(result.ms, 420);
    expect(result.asrMs, 300);
    expect(result.injectMs, 20);
  });

  test('confirm-mode result carries raw text and mode', () {
    final result = RelayResult.fromJson(<String, dynamic>{
      'ok': true,
      'text': '这是润色后的文本。',
      'ms': 900,
      'len': 9,
      'path': 'confirm',
      'asrMs': 300,
      'injectMs': 0,
      'raw': '呃那个这是润色后的文本',
      'mode': 'polish',
    });

    expect(result.path, 'confirm');
    expect(result.raw, '呃那个这是润色后的文本');
    expect(result.mode, 'polish');
  });

  test('a persisted mid is reused so saved Macs keep their device key', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机', mid: 'flutter-stable');
      async.flushMicrotasks();
      expect(client.isConnected, isTrue);
      expect(transport.lastHello?['mid'], 'flutter-stable');
    });
  });

  test('stopStream sends mode and confirm flag; injectText sends 0x10 command', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();
      expect(client.isConnected, isTrue);

      RelayResult? result;
      Object? failure;
      client
          .stopStream(mode: 'polish', inject: false)
          .then((value) => result = value, onError: (Object error) => failure = error);
      async.flushMicrotasks();
      expect(failure, isNull);
      expect(result?.path, 'confirm');
      expect(result?.mode, 'polish');
      final stopPayload = decodeJson(transport.lastStreamStop!);
      expect(stopPayload['mode'], 'polish');
      expect(stopPayload['inject'], false);

      var sent = false;
      client.injectText('确认后的文本').then((_) => sent = true, onError: (Object _) {});
      async.flushMicrotasks();
      expect(sent, isTrue);
      expect(transport.lastCommandSubtype, 0x10);
      final commandArgs = decodeJson(transport.lastCommandArgs!);
      expect(commandArgs['text'], '确认后的文本');

      client.close();
      async.flushMicrotasks();
    });
  });

  test('protocol version negotiation', () {
    expect(() => VoiceRelayClient.ensureProtocolVersion(null), returnsNormally);
    expect(() => VoiceRelayClient.ensureProtocolVersion(1), returnsNormally);
    expect(() => VoiceRelayClient.ensureProtocolVersion(2), returnsNormally);
    expect(
      () => VoiceRelayClient.ensureProtocolVersion(3),
      throwsA(isA<RelayException>()),
    );
  });

  test('live preview flag is sent and partial transcripts surface', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      final partials = <String>[];
      client.onPartial = partials.add;
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      client.startStream(livePreview: true);
      async.flushMicrotasks();
      expect(decodeJson(transport.lastStreamStart!)['partial'], true);

      transport.emit(Frame(
        type: MsgType.level,
        payload: encodeJson(<String, dynamic>{'level': 42, 'partial': '你好世界'}),
      ).encode());
      async.flushMicrotasks();
      expect(partials, <String>['你好世界']);

      client.close();
      async.flushMicrotasks();
    });
  });

  test('frame decoder accepts fragmented pong and state frames', () {
    final pong = Frame(type: MsgType.pong, payload: uint32le(123)).encode();
    final state = Frame(
      type: MsgType.state,
      payload: encodeJson(<String, dynamic>{
        'app': '备忘录',
        'bundleId': 'com.apple.TextEdit',
        'backend': 'A',
        'model': '已加载',
        'connected': true,
        'port': 8787,
        'focus': '正文',
        'editable': true,
      }),
    ).encode();
    final decoder = FrameDecoder();
    final bytes = <int>[...pong, ...state];

    expect(decoder.add(bytes.sublist(0, 3)), isEmpty);
    final frames = decoder.add(bytes.sublist(3));

    expect(frames.map((frame) => frame.type), [MsgType.pong, MsgType.state]);
    expect(decodeJson(frames[1].payload)['backend'], 'A');
    expect(decodeJson(frames[1].payload)['model'], '已加载');
  });

  test('wire JSON preserves Chinese text', () {
    final decoded = decodeJson(encodeJson(<String, dynamic>{'text': '已发送到输入法'}));
    expect(decoded['text'], '已发送到输入法');
    expect(jsonEncode(decoded), contains('已发送到输入法'));
  });

  test('missing pong disconnects after heartbeat timeout', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: false);
      var now = DateTime(2026, 1, 1);
      final client = VoiceRelayClient(now: () => now);
      var disconnected = false;
      String? error;
      client.onDisconnected = () => disconnected = true;
      client.onError = (message) => error = message;

      final connecting = client.connectWith(
        transport,
        code: '123456',
        name: '测试手机',
      );
      async.flushMicrotasks();
      expect(client.isConnected, isTrue);

      now = now.add(const Duration(seconds: 16));
      async.elapse(const Duration(seconds: 16));
      async.flushMicrotasks();

      expect(client.isConnected, isFalse);
      expect(disconnected, isTrue);
      expect(error, contains('心跳'));
      connecting.then((_) {}, onError: (Object _) {});
    });
  });

  test('pong keeps the connection alive', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true);
      var now = DateTime(2026, 1, 1);
      final client = VoiceRelayClient(now: () => now);
      var disconnected = false;
      client.onDisconnected = () => disconnected = true;

      final connecting = client.connectWith(
        transport,
        code: '123456',
        name: '测试手机',
      );
      async.flushMicrotasks();
      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(seconds: 5));
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
      }

      expect(client.isConnected, isTrue);
      expect(disconnected, isFalse);
      connecting.then((_) {}, onError: (Object _) {});
      client.close();
      async.flushMicrotasks();
    });
  });
}

class _FakeTransport implements RelayTransport {
  _FakeTransport({required this.respondToPing});

  final bool respondToPing;
  final _incoming = StreamController<List<int>>.broadcast(sync: true);
  final _decoder = FrameDecoder();
  List<int>? lastStreamStart;
  List<int>? lastStreamStop;
  List<int>? lastCommandArgs;
  int? lastCommandSubtype;
  Map<String, dynamic>? lastHello;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  void emit(List<int> bytes) => _incoming.add(bytes);

  @override
  Future<void> connect() async {}

  @override
  void send(List<int> bytes) {
    for (final frame in _decoder.add(bytes)) {
      switch (frame.type) {
        case MsgType.hello:
          lastHello = decodeJson(frame.payload);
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
        case MsgType.streamStart:
          lastStreamStart = frame.payload;
          break;
        case MsgType.streamStop:
          lastStreamStop = frame.payload;
          _incoming.add(Frame(
            type: MsgType.result,
            payload: encodeJson(<String, dynamic>{
              'ok': true,
              'text': '确认文本',
              'ms': 900,
              'len': 4,
              'path': 'confirm',
              'raw': '原文',
              'mode': 'polish',
            }),
          ).encode());
          break;
        case MsgType.command:
          lastCommandSubtype = frame.payload[0];
          lastCommandArgs = frame.payload.sublist(5);
          _incoming.add(Frame(
            type: MsgType.commandAck,
            payload: encodeJson(<String, dynamic>{
              'sub': frame.payload[0],
              'ok': true,
              'code': 'ax',
            }),
          ).encode());
          break;
        case MsgType.ping:
          if (respondToPing) {
            _incoming.add(Frame(type: MsgType.pong, payload: frame.payload).encode());
          }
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
