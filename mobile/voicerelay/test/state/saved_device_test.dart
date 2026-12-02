import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/state/saved_device.dart';

void main() {
  test('saved device list round-trips through JSON', () {
    final devices = <SavedDevice>[
      SavedDevice(host: '192.168.1.10', port: 8787, code: '123456', name: '工作 Mac'),
      SavedDevice(host: '192.168.1.11', port: 8788, code: '654321'),
    ];
    final decoded = SavedDevice.decodeList(SavedDevice.encodeList(devices));
    expect(decoded.length, 2);
    expect(decoded.first.name, '工作 Mac');
    expect(decoded.first.id, '192.168.1.10:8787');
    expect(decoded.last.label, '192.168.1.11');
  });

  test('saved devices skip entries without a host', () {
    final decoded = SavedDevice.decodeList(
      '[{"host":"","port":8787,"code":"1"},{"host":"10.0.0.2","port":8787,"code":"2"}]',
    );
    expect(decoded.length, 1);
    expect(decoded.single.host, '10.0.0.2');
  });

  test('invalid payload yields an empty list', () {
    expect(SavedDevice.decodeList(null), isEmpty);
    expect(SavedDevice.decodeList('not json'), isEmpty);
    expect(SavedDevice.decodeList('{"host":"x"}'), isEmpty);
  });
}