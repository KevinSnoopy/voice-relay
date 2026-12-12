import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Ed25519, SimpleKeyPair, SimplePublicKey;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Long-lived Ed25519 identity of this phone.
/// The private seed lives in the platform keystore (Keychain / Keystore via
/// flutter_secure_storage) and never in SharedPreferences.
class DeviceIdentity {
  DeviceIdentity._(this._keyPair, this._publicKey);

  final SimpleKeyPair _keyPair;
  final SimplePublicKey _publicKey;

  static final Ed25519 _algorithm = Ed25519();
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _seedKey = 'device_ed25519_seed_v2';

  Uint8List get publicKeyBytes => Uint8List.fromList(_publicKey.bytes);

  String get publicKeyBase64 => base64Encode(_publicKey.bytes);

  /// hex(SHA-256(publicKey)[0..16]) — identical to the Mac's device id.
  String get deviceId => sha256.convert(_publicKey.bytes).toString().substring(0, 32);

  static Future<DeviceIdentity> loadOrCreate() async {
    final stored = await _storage.read(key: _seedKey);
    SimpleKeyPair keyPair;
    if (stored != null && stored.isNotEmpty) {
      keyPair = await _algorithm.newKeyPairFromSeed(base64Decode(stored));
    } else {
      keyPair = await _algorithm.newKeyPair();
      final seed = await keyPair.extractPrivateKeyBytes();
      await _storage.write(key: _seedKey, value: base64Encode(seed));
    }
    final publicKey = await keyPair.extractPublicKey();
    return DeviceIdentity._(keyPair, publicKey);
  }

  Future<Uint8List> signAuth({required String mid, required List<int> challenge}) async {
    final message = <int>[
      ...utf8.encode('VoiceRelay-Auth-v2|$mid|'),
      ...challenge,
    ];
    final signature = await _algorithm.sign(message, keyPair: _keyPair);
    return Uint8List.fromList(signature.bytes);
  }

  /// proof = HMAC-SHA256(SHA-256(secret), "VoiceRelay-Pair-v2|mid|device_pub|" + challenge)
  Uint8List pairProof({required List<int> secret, required String mid, required List<int> challenge}) {
    final key = sha256.convert(secret).bytes;
    final message = <int>[
      ...utf8.encode('VoiceRelay-Pair-v2|$mid|$publicKeyBase64|'),
      ...challenge,
    ];
    return Uint8List.fromList(Hmac(sha256, key).convert(message).bytes);
  }
}