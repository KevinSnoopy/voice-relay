import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Legacy v1 pairing codes are bearer secrets: anyone who can read them may
/// impersonate this phone on the LAN. They are kept in the platform keystore
/// instead of SharedPreferences, which is included in device backups and plain
/// app-data dumps.
class LegacyCodeStore {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _activeKey = 'v1_pairing_code';
  static const String _deviceCodesKey = 'v1_device_codes';

  static Future<String?> loadActiveCode() async {
    try {
      final value = await _storage.read(key: _activeKey);
      return value == null || value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveActiveCode(String code) async {
    try {
      if (code.isEmpty) {
        await _storage.delete(key: _activeKey);
      } else {
        await _storage.write(key: _activeKey, value: code);
      }
    } catch (_) {
      // The 6-digit code can always be re-entered when secure storage is not
      // available (for example on an unsupported desktop test host).
    }
  }

  static Future<Map<String, String>> loadDeviceCodes() async {
    try {
      final raw = await _storage.read(key: _deviceCodesKey);
      if (raw == null || raw.isEmpty) return <String, String>{};
      final value = jsonDecode(raw);
      if (value is! Map) return <String, String>{};
      return value.map((key, value) => MapEntry('$key', '$value'));
    } catch (_) {
      return <String, String>{};
    }
  }

  static Future<void> saveDeviceCodes(Map<String, String> codes) async {
    try {
      final filtered = <String, String>{
        for (final entry in codes.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      };
      if (filtered.isEmpty) {
        await _storage.delete(key: _deviceCodesKey);
      } else {
        await _storage.write(key: _deviceCodesKey, value: jsonEncode(filtered));
      }
    } catch (_) {}
  }
}
