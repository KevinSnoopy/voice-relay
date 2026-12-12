import 'dart:convert';

/// One reachable address from the Mac QR. `host` is always bare IPv6 (no
/// brackets); link-local hosts keep their `%en0` zone.
class SavedAddress {
  const SavedAddress({
    required this.host,
    required this.port,
    this.family = 'ipv4',
    this.scope,
  });

  final String host;
  final int port;
  final String family;
  final String? scope;

  bool get isIPv6 => family == 'ipv6';
  bool get isLinkLocal => scope == 'linkLocal';

  String get display => isIPv6 ? '[$host]:$port' : '$host:$port';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'host': host,
        'port': port,
        'family': family,
        if (scope != null) 'scope': scope,
      };

  factory SavedAddress.fromJson(Map<String, dynamic> json) {
    final host = json['host'] as String? ?? json['ip'] as String? ?? '';
    return SavedAddress(
      host: host,
      port: (json['port'] as num?)?.toInt() ?? 8787,
      family: json['family'] as String? ?? (host.contains(':') ? 'ipv6' : 'ipv4'),
      scope: json['scope'] as String?,
    );
  }
}

/// Partitions candidates without marking them as probed. Probe deduplication
/// must happen when a group actually runs; filtering with a stateful predicate
/// here would consume every IPv4/link-local candidate while building the IPv6
/// group.
({List<SavedAddress> ipv6, List<SavedAddress> ipv4, List<SavedAddress> linkLocal}) groupAddressProbes(
  List<SavedAddress> addresses,
) {
  return (
    ipv6: addresses.where((a) => a.isIPv6 && !a.isLinkLocal).toList(),
    ipv4: addresses.where((a) => !a.isIPv6 && !a.isLinkLocal).toList(),
    linkLocal: addresses.where((a) => a.isLinkLocal).toList(),
  );
}

class SavedDevice {
  SavedDevice({
    required this.host,
    required this.port,
    required this.code,
    this.name = '',
    this.deviceId,
    this.fingerprint,
    this.addresses = const <SavedAddress>[],
    this.lastGood,
  });

  final String host;
  final int port;

  /// Legacy 6-digit code. v2 devices leave it empty and never persist it.
  final String code;
  final String name;
  final String? deviceId;
  final String? fingerprint;
  final List<SavedAddress> addresses;

  /// Last address that completed a connection, reused first.
  final String? lastGood;

  bool get isV2 => (deviceId?.isNotEmpty ?? false) && (fingerprint?.isNotEmpty ?? false);

  /// v2 uses the Mac-issued device id so reconnects survive address changes;
  /// v1 keeps `[addr]:port`, which is unambiguous for IPv6.
  String get id => isV2 ? deviceId! : '[$host]:$port';

  String get label => name.isNotEmpty ? name : host;

  String get displayAddress => host.contains(':') ? '[$host]:$port' : '$host:$port';

  /// Connection order: last good address, then the QR order (GUA → ULA →
  /// IPv4 → link-local), then the legacy host/port fallback.
  List<SavedAddress> get orderedAddresses {
    final result = <SavedAddress>[];
    bool contains(SavedAddress address) => result.any((item) => item.host == address.host && item.port == address.port);
    final last = lastGood;
    if (last != null) {
      for (final address in addresses) {
        if (address.host == last && !contains(address)) result.add(address);
      }
    }
    for (final address in addresses) {
      if (!contains(address)) result.add(address);
    }
    if (result.isEmpty && host.isNotEmpty) {
      result.add(SavedAddress(host: host, port: port, family: host.contains(':') ? 'ipv6' : 'ipv4'));
    }
    return result;
  }

  SavedDevice copyWith({
    String? host,
    int? port,
    String? code,
    String? name,
    String? deviceId,
    String? fingerprint,
    List<SavedAddress>? addresses,
    String? lastGood,
  }) =>
      SavedDevice(
        host: host ?? this.host,
        port: port ?? this.port,
        code: code ?? this.code,
        name: name ?? this.name,
        deviceId: deviceId ?? this.deviceId,
        fingerprint: fingerprint ?? this.fingerprint,
        addresses: addresses ?? this.addresses,
        lastGood: lastGood ?? this.lastGood,
      );

  /// The v1 code is intentionally omitted: it lives in the platform keystore
  /// (see LegacyCodeStore), never in a JSON blob inside SharedPreferences.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'host': host,
        'port': port,
        'name': name,
        if (deviceId != null) 'deviceId': deviceId,
        if (fingerprint != null) 'fingerprint': fingerprint,
        if (addresses.isNotEmpty) 'addresses': addresses.map((item) => item.toJson()).toList(),
        if (lastGood != null) 'lastGood': lastGood,
      };

  factory SavedDevice.fromJson(Map<String, dynamic> json) => SavedDevice(
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 8787,
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
        deviceId: json['deviceId'] as String?,
        fingerprint: json['fingerprint'] as String?,
        addresses: (json['addresses'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(SavedAddress.fromJson)
            .where((address) => address.host.isNotEmpty)
            .toList(),
        lastGood: json['lastGood'] as String?,
      );

  static String encodeList(List<SavedDevice> items) => jsonEncode(items.map((item) => item.toJson()).toList());

  static List<SavedDevice> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return <SavedDevice>[];
    try {
      final value = jsonDecode(raw);
      if (value is! List) return <SavedDevice>[];
      return value
          .whereType<Map<String, dynamic>>()
          .map(SavedDevice.fromJson)
          .where((device) => device.host.isNotEmpty || (device.deviceId?.isNotEmpty ?? false))
          .toList();
    } catch (_) {
      return <SavedDevice>[];
    }
  }
}
