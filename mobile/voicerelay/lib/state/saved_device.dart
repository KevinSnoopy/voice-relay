import 'dart:convert';

class SavedDevice {
  SavedDevice({
    required this.host,
    required this.port,
    required this.code,
    this.name = '',
  });

  final String host;
  final int port;
  final String code;
  final String name;

  String get id => '$host:$port';

  String get label => name.isNotEmpty ? name : host;

  SavedDevice copyWith({String? name, String? code}) => SavedDevice(
        host: host,
        port: port,
        code: code ?? this.code,
        name: name ?? this.name,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'host': host,
        'port': port,
        'code': code,
        'name': name,
      };

  factory SavedDevice.fromJson(Map<String, dynamic> json) => SavedDevice(
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 8787,
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
      );

  static String encodeList(List<SavedDevice> items) =>
      jsonEncode(items.map((item) => item.toJson()).toList());

  static List<SavedDevice> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return <SavedDevice>[];
    try {
      final value = jsonDecode(raw);
      if (value is! List) return <SavedDevice>[];
      return value
          .whereType<Map<String, dynamic>>()
          .map(SavedDevice.fromJson)
          .where((device) => device.host.isNotEmpty)
          .toList();
    } catch (_) {
      return <SavedDevice>[];
    }
  }
}