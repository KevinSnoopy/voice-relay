import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../audio/opus_encoder.dart';
import '../transport/tcp_transport.dart';
import '../transport/tls_pinning.dart';
import '../transport/transport.dart';
import 'wire.dart';

class RelayException implements Exception {
  RelayException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Thrown when the user cancels an in-flight recognition (v1.1).
class RecognitionCancelled implements Exception {
  const RecognitionCancelled();

  @override
  String toString() => '识别已取消';
}

/// Everything the client needs for a v2 TLS handshake. Kept free of state-layer
/// types so the protocol layer stays testable.
class V2Credentials {
  const V2Credentials({
    required this.fingerprint,
    required this.publicKeyBase64,
    required this.name,
    required this.signAuth,
    required this.pairProof,
    this.deviceId,
    this.pairSecretBase64Url,
  });

  final String fingerprint;
  final String publicKeyBase64;
  final String name;
  final String? deviceId;
  final String? pairSecretBase64Url;
  final Future<List<int>> Function(String mid, List<int> challenge) signAuth;
  final List<int> Function(List<int> secret, String mid, List<int> challenge) pairProof;
}

class RelayResult {
  RelayResult({
    required this.ok,
    required this.text,
    required this.ms,
    required this.len,
    this.reason,
    this.path,
    this.asrMs,
    this.injectMs,
    this.raw,
    this.mode,
  });

  final bool ok;
  final String text;
  final int ms;
  final int len;
  final String? reason;
  final String? path;
  final int? asrMs;
  final int? injectMs;

  /// Original ASR text before AI processing.
  final String? raw;

  /// Applied text mode (raw/punctuation/polish/work/programmer/translate).
  final String? mode;

  factory RelayResult.fromJson(Map<String, dynamic> json) {
    return RelayResult(
      ok: json['ok'] as bool? ?? false,
      text: json['text'] as String? ?? '',
      ms: (json['ms'] as num?)?.toInt() ?? 0,
      len: (json['len'] as num?)?.toInt() ?? 0,
      reason: json['reason'] as String?,
      path: json['path'] as String?,
      asrMs: (json['asrMs'] as num?)?.toInt(),
      injectMs: (json['injectMs'] as num?)?.toInt(),
      raw: json['raw'] as String?,
      mode: json['mode'] as String?,
    );
  }
}

/// Implements docs/02 over any byte transport (TCP or BLE).
/// V1 sends 16 kHz mono PCM16 in 40 ms frames; the Mac also accepts Opus.
class VoiceRelayClient {
  /// Legacy Macs expose the screen channel immediately after the control port.
  /// New Macs advertise the actual port in HELLO_ACK.screenPort.
  // Keep in sync with RelayProtocol.screenPortOffset on macOS.
  static const int legacyScreenPortOffset = 1;
  static const int audioOverflowErrorCode = 0x21;
  static const int maxBufferedFrames = 64;

  VoiceRelayClient({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  RelayTransport? _transport;
  StreamSubscription<List<int>>? _subscription;
  final FrameDecoder _decoder = FrameDecoder();
  final List<Frame> _inbox = <Frame>[];
  final StreamController<Frame> _frames = StreamController<Frame>.broadcast();
  final List<int> _pcm = <int>[];
  final OpusFrameEncoder _opus = OpusFrameEncoder();
  bool _opusReady = false;
  Timer? _pingTimer;

  /// Completes when the user cancels an in-flight recognition (v1.1).
  final Set<Completer<void>> _recognitionCancels = <Completer<void>>{};

  String get codecLabel => _opusReady ? 'opus' : 'pcm16';

  /// Tries to prepare the Opus encoder; PCM16 stays in use when unavailable.
  Future<bool> enableOpus() async {
    if (_opusReady) return true;
    try {
      await _opus.init();
      _opusReady = _opus.available;
    } catch (_) {
      _opusReady = false;
    }
    return _opusReady;
  }

  int _audioSeq = 0;
  int _packets = 0;
  int _audioMs = 0;
  int _cmdCounter = 0;
  int _recognitionRequestCounter = 0;
  String _mid = '';
  String pairedDeviceId = '';
  bool _connected = false;
  bool _requestIdsSupported = false;
  DateTime? _lastPongAt;

  /// Waits that must fail immediately when the socket closes.
  final Set<Completer<Frame>> _waiters = <Completer<Frame>>{};
  bool _socketClosed = true;

  String macName = '';
  String backend = 'A';
  String model = '';
  String transportName = '';
  int screenPort = 0;

  void Function(int level)? onLevel;

  /// Live partial transcript pushed by the Mac while recording (opt-in).
  void Function(String text)? onPartial;
  void Function(
    String app,
    String bundleId,
    String focus,
    bool editable, {
    String? reason,
    int? fieldCount,
    int? focusedIndex,
  })? onFrontApp;
  void Function(String backend, String model)? onState;
  void Function()? onDisconnected;
  void Function(String message)? onError;

  bool get isConnected => _connected;

  Future<void> connect({
    required String host,
    required int port,
    required String code,
    required String name,
    String? mid,
  }) async {
    final transport = TcpTransport(host: host, port: port);
    await transport.connect();
    await connectWith(transport, code: code, name: name, label: '局域网', mid: mid);
  }

  /// TLS + pinned certificate. Uses the stored device signature when already
  /// paired, otherwise the one-time QR secret to enroll and then sign.
  Future<void> connectV2({
    required String host,
    required int port,
    required V2Credentials credentials,
    required String name,
    String? mid,
  }) async {
    if (normalizeCertificateFingerprint(credentials.fingerprint).isEmpty) {
      throw RelayException('缺少证书指纹，请重新扫码配对');
    }
    final transport = TcpTransport(host: host, port: port, fingerprint: credentials.fingerprint);
    await transport.connect();
    await connectWith(
      transport,
      code: '',
      name: name,
      label: 'TLS',
      mid: mid,
      v2: credentials,
    );
  }

  /// Protocol negotiation: an older Mac may omit `v`; a mismatched value means
  /// the two ends cannot talk, so fail fast with an actionable message.
  static void ensureProtocolVersion(int? macVersion) {
    if (macVersion == null || macVersion == 1 || macVersion == 2) return;
    throw RelayException('Mac 端协议版本 v$macVersion 不兼容，请升级 Mac 端或手机端');
  }

  Future<void> connectWith(
    RelayTransport transport, {
    required String code,
    required String name,
    String label = '传输',
    String? mid,
    V2Credentials? v2,
  }) async {
    await close();
    _socketClosed = false;
    _transport = transport;
    transportName = label;
    // A stable mid lets the Mac match the long-term device key after restarts;
    // without it every launch looks like a new device and saved Macs stop working.
    _mid = mid ?? 'flutter-${_now().millisecondsSinceEpoch.toRadixString(16)}';
    _subscription = transport.incoming.listen(
      _onData,
      onError: (Object error) => _fail('连接出错：$error'),
      onDone: _handleDisconnect,
      cancelOnError: true,
    );

    try {
      _sendJson(MsgType.hello, <String, dynamic>{
        'v': v2 == null ? protocolVersion : 2,
        'client': 'flutter/1.0',
        'mid': _mid,
        'name': name,
        'caps': <String>[if (v2 != null) 'sig', 'pcm16', 'cmd'],
      });

      final ack = await _waitFor(MsgType.helloAck, const Duration(seconds: 8));
      final ackJson = decodeJson(ack.payload);
      final macVersion = (ackJson['v'] as num?)?.toInt();
      ensureProtocolVersion(macVersion);
      _requestIdsSupported = ackJson['requestIds'] == true;
      macName = ackJson['name'] as String? ?? 'Mac';
      backend = ackJson['backend'] as String? ?? 'A';
      model = ackJson['model'] as String? ?? '';
      screenPort = (ackJson['screenPort'] as num?)?.toInt() ?? 0;
      final challenge = base64Decode(ackJson['challenge'] as String);
      final macMid = ackJson['mid'] as String? ?? _mid;
      if (v2 != null && macVersion == 2) {
        if (ackJson['auth'] != 'sig') {
          throw RelayException('Mac 端未启用设备签名认证，请升级 Mac 端');
        }
        await _authenticateV2(v2, macMid: macMid, challenge: challenge);
      } else {
        if (code.isEmpty) {
          throw RelayException('这台 Mac 只支持 6 位配对码，请手输配对码连接');
        }
        final key = hkdfSha256(
          ikm: utf8.encode(code),
          salt: utf8.encode(macMid),
          info: utf8.encode('VoiceRelay-Pairing-v1'),
        );
        _send(Frame(type: MsgType.auth, payload: hmacSha256(key, challenge)));
        await _waitFor(MsgType.authOk, const Duration(seconds: 8));
      }
      _connected = true;
      _lastPongAt = _now();
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        final lastPong = _lastPongAt;
        if (lastPong == null || _now().difference(lastPong).inSeconds >= 15) {
          _fail('连接超时，未收到 Mac 心跳');
          return;
        }
        _send(Frame(
          type: MsgType.ping,
          payload: uint32le(_now().millisecondsSinceEpoch ~/ 1000),
        ));
      });
    } catch (error) {
      await close();
      rethrow;
    }
  }

  Future<void> _authenticateV2(
    V2Credentials v2, {
    required String macMid,
    required List<int> challenge,
  }) async {
    if ((v2.deviceId == null || v2.deviceId!.isEmpty) && v2.pairSecretBase64Url != null) {
      final secret = _decodeBase64Url(v2.pairSecretBase64Url!);
      final proof = v2.pairProof(secret, macMid, challenge);
      _sendJson(MsgType.pair, <String, dynamic>{
        'device_pub': v2.publicKeyBase64,
        'name': v2.name,
        'proof': base64Encode(proof),
      });
      final ok = await _waitFor(MsgType.pairOK, const Duration(seconds: 8));
      pairedDeviceId = (decodeJson(ok.payload)['device_id'] as String?) ?? '';
      if (pairedDeviceId.isEmpty) {
        throw RelayException('配对失败：Mac 未返回设备 ID');
      }
    }
    final deviceId = v2.deviceId?.isNotEmpty == true ? v2.deviceId! : pairedDeviceId;
    if (deviceId.isEmpty) {
      throw RelayException('缺少设备身份，请重新扫码配对');
    }
    final signature = await v2.signAuth(macMid, challenge);
    _sendJson(MsgType.auth, <String, dynamic>{
      'device_id': deviceId,
      'sig': base64Encode(signature),
    });
    await _waitFor(MsgType.authOk, const Duration(seconds: 8));
  }

  List<int> _decodeBase64Url(String value) {
    var text = value.replaceAll('-', '+').replaceAll('_', '/');
    while (text.length % 4 != 0) {
      text += '=';
    }
    return base64Decode(text);
  }

  Future<void> close() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    // Mark the socket closed before awaiting teardown so pending waits fail now
    // rather than after a transport close that may itself block.
    _connected = false;
    _socketClosed = true;
    _requestIdsSupported = false;
    pairedDeviceId = '';
    _lastPongAt = null;
    _failPendingWaits();
    await _subscription?.cancel();
    _subscription = null;
    await _transport?.close();
    _transport = null;
    _inbox.clear();
    _decoder.reset();
    _pcm.clear();
    _opus.reset();
  }

  void startStream({bool livePreview = false}) {
    if (!_connected) throw RelayException('还没有连接 Mac');
    // Legacy Macs cannot correlate late results. New Macs keep all RESULTs so
    // a second concurrent request cannot discard the first request's response.
    if (!_requestIdsSupported) {
      _inbox.removeWhere((frame) => frame.type == MsgType.result);
    }
    _pcm.clear();
    _audioSeq = 0;
    _packets = 0;
    _audioMs = 0;
    _sendJson(MsgType.streamStart, <String, dynamic>{
      'sr': 16000,
      'ch': 1,
      'codec': _opusReady ? 'opus' : 'pcm16',
      if (livePreview) 'partial': true,
    });
  }

  /// Feed any-size PCM16 mono 16 kHz chunks. With Opus they are encoded into
  /// 40 ms packets; otherwise frames are cut to 40 ms PCM16.
  void sendPcm(List<int> chunk) {
    if (!_connected) return;
    if (_opusReady) {
      _opus.encode(chunk, (packet) => _sendAudio(packet));
      return;
    }
    _pcm.addAll(chunk);
    const frameBytes = 640 * 2;
    while (_pcm.length >= frameBytes) {
      final frame = _pcm.sublist(0, frameBytes);
      _pcm.removeRange(0, frameBytes);
      _sendAudio(frame);
    }
  }

  Future<RelayResult> stopStream({
    String mode = 'raw',
    String? lang,
    bool inject = true,
  }) async {
    if (!_connected) throw RelayException('连接已断开');
    if (_opusReady) {
      _opus.flush((packet) => _sendAudio(packet));
    } else if (_pcm.isNotEmpty) {
      final rest = List<int>.from(_pcm);
      _pcm.clear();
      _sendAudio(rest);
    }
    final requestId = ++_recognitionRequestCounter;
    _sendJson(MsgType.streamStop, <String, dynamic>{
      'n': _packets,
      'mode': mode,
      'inject': inject,
      if (lang != null && lang.isNotEmpty) 'lang': lang,
      if (_requestIdsSupported) 'requestId': requestId,
    });
    // The wait can be abandoned when the user cancels (v1.1).
    final cancel = Completer<void>();
    _recognitionCancels.add(cancel);
    try {
      final frame = await _waitFor(
        MsgType.result,
        const Duration(seconds: 25),
        ignoreAudioOverflow: true,
        cancellation: cancel.future,
        matches: !_requestIdsSupported ? null : (frame) => _jsonField(frame, 'requestId') == requestId,
      );
      return RelayResult.fromJson(decodeJson(frame.payload));
    } finally {
      _recognitionCancels.remove(cancel);
    }
  }

  /// Cancel an in-flight recognition: ask the Mac to drop the utterance and
  /// stop waiting for its result (v1.1). The command is best effort — the
  /// local wait is released immediately so the UI never blocks.
  Future<void> cancelRecognition() async {
    for (final cancel in List<Completer<void>>.of(_recognitionCancels)) {
      if (!cancel.isCompleted) cancel.complete();
    }
    unawaited(cancelStream());
  }

  /// Confirm mode: inject a reviewed/edited string at the Mac cursor.
  Future<void> injectText(String text) async {
    final ack = await sendCommand(
      CommandSubtype.injectText,
      args: <String, dynamic>{'text': text},
      timeout: const Duration(seconds: 8),
    );
    if (ack['ok'] != true) {
      throw RelayException('输入失败：${ack['code'] ?? '未知错误'}');
    }
  }

  Future<void> cancelStream() async {
    if (!_connected) return;
    _pcm.clear();
    try {
      await sendCommand(CommandSubtype.cancel);
    } catch (_) {
      // Cancelling is best effort.
    }
  }

  Future<Map<String, dynamic>> sendCommand(
    int subtype, {
    Map<String, dynamic> args = const <String, dynamic>{},
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!_connected) throw RelayException('连接已断开');
    final counter = ++_cmdCounter;
    final builder = BytesBuilder();
    builder.addByte(subtype);
    builder.add(uint32le(counter));
    builder.add(encodeJson(args));
    _send(Frame(type: MsgType.command, payload: builder.toBytes()));
    final frame = await _waitFor(
      MsgType.commandAck,
      timeout,
      ignoreAudioOverflow: true,
      matches: (frame) {
        final jsonSubtype = _jsonField(frame, 'sub');
        if (jsonSubtype is! num || jsonSubtype.toInt() != subtype) {
          return false;
        }
        final json = decodeJson(frame.payload);
        // New Macs echo the command counter. Legacy Macs only provide `sub`,
        // and are limited to the previous single-outstanding-command behavior.
        return !_requestIdsSupported || (json['counter'] as num?)?.toInt() == counter;
      },
    );
    final json = decodeJson(frame.payload);
    if ((json['sub'] as num?)?.toInt() != subtype) {
      throw RelayException('指令回执不匹配');
    }
    return json;
  }

  Object? _jsonField(Frame frame, String key) {
    try {
      return decodeJson(frame.payload)[key];
    } catch (_) {
      return null;
    }
  }

  Future<Frame> _waitFor(
    MsgType type,
    Duration timeout, {
    bool failOnError = true,
    bool ignoreAudioOverflow = false,
    bool Function(Frame frame)? matches,
    Future<void>? cancellation,
  }) {
    bool accepts(Frame frame) => frame.type == type && (matches?.call(frame) ?? true);
    final existing = _inbox.indexWhere(accepts);
    if (existing >= 0) {
      return Future<Frame>.value(_inbox.removeAt(existing));
    }
    bool isRelevantError(Frame frame) {
      if (!failOnError || (frame.type != MsgType.error && frame.type != MsgType.pairErr)) {
        return false;
      }
      return !(ignoreAudioOverflow && _jsonField(frame, 'code') == audioOverflowErrorCode);
    }

    if (failOnError) {
      final errorIndex = _inbox.indexWhere(isRelevantError);
      if (errorIndex >= 0) {
        return Future<Frame>.error(_errorFromFrame(_inbox.removeAt(errorIndex)));
      }
    }
    final completer = Completer<Frame>();
    late StreamSubscription<Frame> subscription;
    if (_socketClosed) {
      return Future<Frame>.error(RelayException('连接已断开'));
    }
    _waiters.add(completer);
    if (cancellation != null) {
      unawaited(cancellation.then((_) {
        if (!completer.isCompleted) {
          completer.completeError(const RecognitionCancelled());
        }
      }));
    }
    subscription = _frames.stream.listen((frame) {
      if (completer.isCompleted) return;
      final isError = isRelevantError(frame);
      // Broadcast delivery reaches every waiter synchronously. Only the first
      // waiter may claim a queued response; otherwise two legacy same-subtype
      // commands can both complete from one ack.
      if ((frame.type == type || isError) && !_inbox.contains(frame)) return;
      if (accepts(frame)) {
        final index = _inbox.indexOf(frame);
        if (index >= 0) _inbox.removeAt(index);
        completer.complete(frame);
        subscription.cancel();
      } else if (isError) {
        final index = _inbox.indexOf(frame);
        if (index >= 0) _inbox.removeAt(index);
        completer.completeError(_errorFromFrame(frame));
        subscription.cancel();
      }
    });
    return completer.future.timeout(timeout, onTimeout: () {
      subscription.cancel();
      throw RelayException('等待 Mac 回应超时');
    }).whenComplete(() {
      // A dropped socket fails pending waits right away instead of leaving
      // stopStream stuck until its timeout.
      _waiters.remove(completer);
      subscription.cancel();
    });
  }

  void _sendAudio(List<int> samples) {
    final builder = BytesBuilder();
    builder.add(uint16le(_audioSeq & 0xFFFF));
    builder.add(uint32le(_audioMs));
    builder.add(samples);
    _send(Frame(
      type: MsgType.audio,
      payload: builder.toBytes(),
      seq: _audioSeq & 0x3F,
    ));
    _audioSeq++;
    _packets++;
    _audioMs += 40;
  }

  void _sendJson(MsgType type, Map<String, dynamic> value) {
    _send(Frame(type: type, payload: encodeJson(value)));
  }

  void _send(Frame frame) {
    final transport = _transport;
    if (transport == null) return;
    try {
      transport.send(frame.encode());
    } catch (error) {
      _fail('发送失败：$error');
    }
  }

  void _onData(List<int> data) {
    try {
      for (final frame in _decoder.add(data)) {
        switch (frame.type) {
          case MsgType.pong:
            _lastPongAt = _now();
            break;
          case MsgType.level:
            final json = decodeJson(frame.payload);
            onLevel?.call((json['level'] as num?)?.toInt() ?? 0);
            final partial = json['partial'] as String?;
            if (partial != null && partial.isNotEmpty) {
              onPartial?.call(partial);
            }
            break;
          case MsgType.state:
            final json = decodeJson(frame.payload);
            backend = json['backend'] as String? ?? backend;
            model = json['model'] as String? ?? model;
            onState?.call(backend, model);
            onFrontApp?.call(
              json['app'] as String? ?? '',
              json['bundleId'] as String? ?? '',
              json['focus'] as String? ?? '',
              json['editable'] as bool? ?? true,
              reason: json['focusReason'] as String?,
              fieldCount: (json['fieldCount'] as num?)?.toInt(),
              focusedIndex: (json['focusedIndex'] as num?)?.toInt(),
            );
            break;
          case MsgType.helloAck:
          case MsgType.authOk:
          case MsgType.commandAck:
          case MsgType.result:
          case MsgType.error:
          case MsgType.pairOK:
          case MsgType.pairErr:
            _inbox.add(frame);
            if (_inbox.length > maxBufferedFrames) {
              _inbox.removeRange(0, _inbox.length - maxBufferedFrames);
            }
            break;
          default:
            break;
        }
        _frames.add(frame);
      }
    } catch (error) {
      _fail('协议解析失败：$error');
    }
  }

  RelayException _errorFromFrame(Frame frame) {
    try {
      final json = decodeJson(frame.payload);
      final code = (json['code'] as num?)?.toInt() ?? 0;
      return RelayException('0x${code.toRadixString(16)} ${json['message'] ?? '错误'}');
    } catch (_) {
      return RelayException('Mac 返回错误');
    }
  }

  void _handleDisconnect() {
    final wasConnected = _connected;
    _connected = false;
    _socketClosed = true;
    _requestIdsSupported = false;
    pairedDeviceId = '';
    _lastPongAt = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _failPendingWaits();
    if (wasConnected) onDisconnected?.call();
  }

  void _failPendingWaits() {
    if (_waiters.isEmpty) return;
    final pending = List<Completer<Frame>>.of(_waiters);
    _waiters.clear();
    for (final waiter in pending) {
      if (!waiter.isCompleted) waiter.completeError(RelayException('连接已断开'));
    }
  }

  void _fail(String message) {
    _handleDisconnect();
    onError?.call(message);
    unawaited(close());
  }
}
