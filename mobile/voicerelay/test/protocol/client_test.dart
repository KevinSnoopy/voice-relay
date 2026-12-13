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

  test('new Macs correlate concurrent results by request id', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true, requestIds: true, autoResult: false);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      RelayResult? first;
      RelayResult? second;
      client.stopStream().then((value) => first = value, onError: (Object _) {});
      client.stopStream().then((value) => second = value, onError: (Object _) {});
      async.flushMicrotasks();

      transport.emitResult(2, '第二次');
      async.flushMicrotasks();
      expect(second?.text, '第二次');
      expect(first, isNull);

      transport.emitResult(1, '第一次');
      async.flushMicrotasks();
      expect(first?.text, '第一次');

      client.close();
      async.flushMicrotasks();
    });
  });

  test('an asynchronous error does not fail an unrelated recognition wait', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true, requestIds: true, autoResult: false);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      RelayResult? result;
      Object? failure;
      client.stopStream().then((value) => result = value, onError: (Object error) {
        failure = error;
      });
      async.flushMicrotasks();

      transport.emit(Frame(
        type: MsgType.error,
        payload: encodeJson(<String, dynamic>{'code': 0x21, 'message': '音频缓冲已溢出'}),
      ).encode());
      async.flushMicrotasks();
      expect(failure, isNull);

      transport.emitResult(1, '正常结果');
      async.flushMicrotasks();
      expect(failure, isNull);
      expect(result?.text, '正常结果');

      client.close();
      async.flushMicrotasks();
    });
  });

  test('a fatal command error fails fast while audio overflow is ignored', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true, autoAck: false);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      Object? overflowFailure;
      Map<String, dynamic>? ack;
      client.sendCommand(CommandSubtype.cancel).then((value) => ack = value, onError: (Object error) {
        overflowFailure = error;
      });
      async.flushMicrotasks();
      transport.emit(Frame(
        type: MsgType.error,
        payload: encodeJson(<String, dynamic>{'code': 0x21, 'message': '音频缓冲已溢出'}),
      ).encode());
      async.flushMicrotasks();
      expect(overflowFailure, isNull);

      transport.emitAck(CommandSubtype.cancel, 1);
      async.flushMicrotasks();
      expect(ack, isNotNull);

      Object? fatalFailure;
      client.sendCommand(CommandSubtype.cancel).then((_) {}, onError: (Object error) {
        fatalFailure = error;
      });
      async.flushMicrotasks();
      transport.emit(Frame(
        type: MsgType.error,
        payload: encodeJson(<String, dynamic>{'code': 0x22, 'message': '消息过大'}),
      ).encode());
      async.flushMicrotasks();
      expect(fatalFailure, isA<RelayException>());

      client.close();
      async.flushMicrotasks();
    });
  });

  test('concurrent commands of the same subtype accept only their own ack', () {
    fakeAsync((async) {
      final transport = _FakeTransport(
        respondToPing: true,
        requestIds: true,
        autoAck: false,
      );
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      Map<String, dynamic>? first;
      Map<String, dynamic>? second;
      client.sendCommand(CommandSubtype.cancel).then((value) => first = value);
      client.sendCommand(CommandSubtype.cancel).then((value) => second = value);
      async.flushMicrotasks();
      expect(transport.commands, hasLength(2));

      final firstCounter = transport._counterFromCommand(transport.commands[0]);
      final secondCounter = transport._counterFromCommand(transport.commands[1]);
      transport.emitAck(CommandSubtype.cancel, secondCounter);
      async.flushMicrotasks();
      expect(second, isNotNull);
      expect(first, isNull);

      transport.emitAck(CommandSubtype.cancel, firstCounter);
      async.flushMicrotasks();
      expect(first, isNotNull);

      client.close();
      async.flushMicrotasks();
    });
  });

  test('legacy same-subtype waiters cannot both consume one ack', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true, autoAck: false);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      final completions = <int>[];
      final failures = <Object>[];
      client
          .sendCommand(CommandSubtype.cancel)
          .then((_) => completions.add(1), onError: (Object error) => failures.add(error));
      client
          .sendCommand(CommandSubtype.cancel)
          .then((_) => completions.add(2), onError: (Object error) => failures.add(error));
      async.flushMicrotasks();

      transport.emitAck(CommandSubtype.cancel, 1);
      async.flushMicrotasks();
      expect(completions, hasLength(1));

      transport.emitAck(CommandSubtype.cancel, 2);
      async.flushMicrotasks();
      expect(completions, hasLength(2));
      expect(failures, isEmpty);

      client.close();
      async.flushMicrotasks();
    });
  });

  test('cancel releases every concurrent recognition wait', () {
    fakeAsync((async) {
      final transport = _FakeTransport(
        respondToPing: true,
        requestIds: true,
        autoResult: false,
      );
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      final failures = <Object>[];
      client.stopStream().then((_) {}, onError: (Object error) => failures.add(error));
      client.stopStream().then((_) {}, onError: (Object error) => failures.add(error));
      async.flushMicrotasks();
      expect(failures, isEmpty);

      unawaited(client.cancelRecognition());
      async.flushMicrotasks();
      expect(failures, hasLength(2));
      expect(failures.whereType<RecognitionCancelled>(), hasLength(2));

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

  test('front app state carries focus reason and field position', () {
    fakeAsync((async) {
      final transport = _FakeTransport(respondToPing: true);
      final client = VoiceRelayClient(now: () => DateTime(2026, 1, 1));
      String? lastReason;
      int? lastCount;
      int? lastIndex;
      client.onFrontApp = (app, bundle, focus, editable, {focusedIndex, fieldCount, reason}) {
        lastReason = reason;
        lastCount = fieldCount;
        lastIndex = focusedIndex;
      };
      client.connectWith(transport, code: '123456', name: '测试手机');
      async.flushMicrotasks();

      transport.emit(Frame(
        type: MsgType.state,
        payload: encodeJson(<String, dynamic>{
          'app': 'Safari',
          'editable': false,
          'focusReason': 'no_focus',
          'fieldCount': 4,
          'focusedIndex': 2,
        }),
      ).encode());
      async.flushMicrotasks();

      expect(lastReason, 'no_focus');
      expect(lastCount, 4);
      expect(lastIndex, 2);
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
  _FakeTransport({
    required this.respondToPing,
    this.requestIds = false,
    this.autoResult = true,
    this.autoAck = true,
  });

  final bool respondToPing;
  final bool requestIds;
  final bool autoResult;
  final bool autoAck;
  final List<List<int>> commands = <List<int>>[];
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

  void emitResult(
    int? requestId,
    String text, {
    String? raw,
    String? mode,
  }) {
    _incoming.add(Frame(
      type: MsgType.result,
      payload: encodeJson(<String, dynamic>{
        'ok': true,
        'text': text,
        'ms': 900,
        'len': text.length,
        'path': 'confirm',
        if (requestId != null) 'requestId': requestId,
        if (raw != null) 'raw': raw,
        if (mode != null) 'mode': mode,
      }),
    ).encode());
  }

  void emitAck(int subtype, int counter) {
    _incoming.add(Frame(
      type: MsgType.commandAck,
      payload: encodeJson(<String, dynamic>{
        'sub': subtype,
        'ok': true,
        'code': 'ax',
        if (requestIds) 'counter': counter,
      }),
    ).encode());
  }

  int _counterFromCommand(List<int> payload) =>
      payload[1] | (payload[2] << 8) | (payload[3] << 16) | (payload[4] << 24);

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
              if (requestIds) 'requestIds': true,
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
          if (autoResult) {
            final requestId = decodeJson(frame.payload)['requestId'] as int?;
            emitResult(requestId, '确认文本', raw: '原文', mode: 'polish');
          }
          break;
        case MsgType.command:
          lastCommandSubtype = frame.payload[0];
          lastCommandArgs = frame.payload.sublist(5);
          commands.add(List<int>.from(frame.payload));
          if (autoAck) {
            emitAck(frame.payload[0], _counterFromCommand(frame.payload));
          }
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
