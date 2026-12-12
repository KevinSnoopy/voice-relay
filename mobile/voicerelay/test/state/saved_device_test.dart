import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/state/saved_device.dart';

void main() {
  test('saved device list round-trips through JSON', () {
    final devices = <SavedDevice>[
      SavedDevice(host: '192.168.1.10', port: 8787, code: '123456', name: '工作 Mac'),
      SavedDevice(host: '192.168.1.11', port: 8788, code: '654321'),
    ];
    final encoded = SavedDevice.encodeList(devices);
    // v1 codes must never be serialized into SharedPreferences.
    expect(encoded, isNot(contains('"code"')));
    final decoded = SavedDevice.decodeList(encoded);
    expect(decoded.length, 2);
    expect(decoded.first.name, '工作 Mac');
    expect(decoded.first.id, '[192.168.1.10]:8787');
    expect(decoded.last.label, '192.168.1.11');
    expect(decoded.first.code, isEmpty);
  });

  test('legacy saved device JSON keeps code for one-time migration', () {
    final decoded = SavedDevice.decodeList(
      '[{"host":"10.0.0.2","port":8787,"code":"123456"}]',
    ).single;
    expect(decoded.code, '123456');
  });

  test('v2 device id survives address changes and keeps address order', () {
    final device = SavedDevice(
      host: '2408:8207::1',
      port: 8787,
      code: '',
      name: '家里的 Mac',
      deviceId: '00112233445566778899aabbccddeeff',
      fingerprint: 'ab' * 32,
      addresses: const <SavedAddress>[
        SavedAddress(host: '2408:8207::1', port: 8787, family: 'ipv6', scope: 'global'),
        SavedAddress(host: '192.168.2.18', port: 8787),
      ],
      lastGood: '192.168.2.18',
    );
    final decoded = SavedDevice.decodeList(SavedDevice.encodeList(<SavedDevice>[device])).single;
    expect(decoded.isV2, isTrue);
    expect(decoded.id, device.deviceId);
    expect(decoded.orderedAddresses.first.host, '192.168.2.18');
    expect(decoded.orderedAddresses.length, 2);
    expect(decoded.displayAddress, '[2408:8207::1]:8787');
  });

  test('saved devices skip entries without a host', () {
    final decoded = SavedDevice.decodeList(
      '[{"host":"","port":8787,"code":"1"},{"host":"10.0.0.2","port":8787,"code":"2"}]',
    );
    expect(decoded.length, 1);
    expect(decoded.single.host, '10.0.0.2');
  });

  test('legacy address JSON infers IPv6 from ip field', () {
    final address = SavedAddress.fromJson(<String, dynamic>{'ip': '2408:8207::1', 'port': 8787});
    expect(address.host, '2408:8207::1');
    expect(address.family, 'ipv6');
    expect(address.isIPv6, isTrue);
  });

  test('address probe groups keep IPv4 and link-local candidates', () {
    const addresses = <SavedAddress>[
      SavedAddress(host: '2408:8207::1', port: 8787, family: 'ipv6'),
      SavedAddress(host: 'fe80::1', port: 8787, family: 'ipv6', scope: 'linkLocal'),
      SavedAddress(host: '192.168.2.18', port: 8787),
    ];

    final groups = groupAddressProbes(addresses);

    expect(groups.ipv6.map((a) => a.host), ['2408:8207::1']);
    expect(groups.ipv4.map((a) => a.host), ['192.168.2.18']);
    expect(groups.linkLocal.map((a) => a.host), ['fe80::1']);
  });

  test('invalid payload yields an empty list', () {
    expect(SavedDevice.decodeList(null), isEmpty);
    expect(SavedDevice.decodeList('not json'), isEmpty);
    expect(SavedDevice.decodeList('{"host":"x"}'), isEmpty);
  });
}
