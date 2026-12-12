import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Ed25519, Signature, SimplePublicKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/client.dart';
import 'package:voicerelay/protocol/wire.dart';
import 'package:voicerelay/transport/transport.dart';

void main() {
  test('v2 pairing sends a valid proof, then a device signature', () async {
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final publicBytes = publicKey.bytes;
    final deviceId = sha256.convert(publicBytes).toString().substring(0, 32);
    final secret = List<int>.generate(32, (index) => index);
    final secretBase64Url = base64Url.encode(secret).replaceAll('=', '');
    final challenge = List<int>.filled(32, 9);
    const macMid = 'mac-mid-1';

    final transport = _FakeMacV2(
      challenge: challenge,
      deviceId: deviceId,
      macMid: macMid,
      secret: secret,
      publicKey: publicKey,
    );
    final client = VoiceRelayClient();
    final credentials = V2Credentials(
      fingerprint: 'ab' * 32,
      publicKeyBase64: base64Encode(publicBytes),
      name: '测试手机',
      pairSecretBase64Url: secretBase64Url,
      signAuth: (mid, value) async => (await algorithm.sign(
        <int>[...utf8.encode('VoiceRelay-Auth-v2|$mid|'), ...value],
        keyPair: keyPair,
      )).bytes,
      pairProof: (value, mid, valueChallenge) => Hmac(sha256, sha256.convert(value).bytes).convert(
        <int>[...utf8.encode('VoiceRelay-Pair-v2|$mid|${base64Encode(publicBytes)}|'), ...valueChallenge],
      ).bytes,
    );

    await client.connectWith(
      transport,
      code: '',
      name: '测试手机',
      mid: 'flutter-v2-test',
      v2: credentials,
    );

    expect(client.isConnected, isTrue);
    expect(client.pairedDeviceId, deviceId);
    expect(transport.helloVersion, 2);
    expect(transport.pairProofValid, isTrue);
    expect(transport.authVerified, isTrue);
    await client.close();
  });

  test('v2 auth failure does not fall back to the 6-digit code', () async {
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final transport = _FakeMacV2(
      challenge: List<int>.filled(32, 3),
      deviceId: 'deadbeef',
      macMid: 'mac-mid-2',
      secret: List<int>.filled(32, 1),
      publicKey: publicKey,
      rejectAuth: true,
    );
    final client = VoiceRelayClient();
    final credentials = V2Credentials(
      fingerprint: 'cd' * 32,
      publicKeyBase64: base64Encode(publicKey.bytes),
      name: '测试手机',
      deviceId: 'deadbeef',
      signAuth: (mid, value) async => (await algorithm.sign(
        <int>[...utf8.encode('VoiceRelay-Auth-v2|$mid|'), ...value],
        keyPair: keyPair,
      )).bytes,
      pairProof: (value, mid, valueChallenge) => <int>[],
    );

    await expectLater(
      client.connectWith(transport, code: '123456', name: '测试手机', mid: 'flutter-v2-test', v2: credentials),
      throwsA(isA<RelayException>()),
    );
    expect(client.isConnected, isFalse);
  });
}

class _FakeMacV2 implements RelayTransport {
  _FakeMacV2({
    required this.challenge,
    required this.deviceId,
    required this.macMid,
    required this.secret,
    required this.publicKey,
    this.rejectAuth = false,
  });

  final List<int> challenge;
  final String deviceId;
  final String macMid;
  final List<int> secret;
  final SimplePublicKey publicKey;
  final bool rejectAuth;

  final _incoming = StreamController<List<int>>.broadcast(sync: true);
  final _decoder = FrameDecoder();
  int? helloVersion;
  bool pairProofValid = false;
  bool authVerified = false;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {}

  @override
  void send(List<int> bytes) {
    for (final frame in _decoder.add(bytes)) {
      switch (frame.type) {
        case MsgType.hello:
          final hello = decodeJson(frame.payload);
          helloVersion = (hello['v'] as num?)?.toInt();
          _emit(MsgType.helloAck, <String, dynamic>{
            'v': 2,
            'name': '测试 Mac',
            'mid': macMid,
            'backend': 'A',
            'perms': <String, bool>{'accessibility': true},
            'challenge': base64Encode(challenge),
            'model': '已加载',
            'auth': 'sig',
          });
          break;
        case MsgType.pair:
          final pair = decodeJson(frame.payload);
          final proof = base64Decode(pair['proof'] as String);
          final expected = Hmac(sha256, sha256.convert(secret).bytes).convert(
            <int>[
              ...utf8.encode('VoiceRelay-Pair-v2|$macMid|${pair['device_pub']}|'),
              ...challenge,
            ],
          ).bytes;
          pairProofValid = _constantTimeEquals(proof, expected);
          _emit(MsgType.pairOK, <String, dynamic>{'device_id': deviceId});
          break;
        case MsgType.auth:
          final auth = decodeJson(frame.payload);
          final signature = base64Decode(auth['sig'] as String);
          final message = <int>[...utf8.encode('VoiceRelay-Auth-v2|$macMid|'), ...challenge];
          Ed25519().verify(
            message,
            signature: Signature(signature, publicKey: publicKey),
          ).then((valid) {
            authVerified = valid;
            if (rejectAuth) {
              _emit(MsgType.error, <String, dynamic>{'code': 0x10, 'message': '设备未登记或签名无效'});
            } else {
              _emit(MsgType.authOk, <String, dynamic>{'session': 'test-session'});
            }
          });
          break;
        default:
          break;
      }
    }
  }

  void _emit(MsgType type, Map<String, dynamic> payload) {
    _incoming.add(Frame(type: type, payload: encodeJson(payload)).encode());
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) await _incoming.close();
  }
}
