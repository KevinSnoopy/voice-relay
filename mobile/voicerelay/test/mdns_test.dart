import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/discovery/mdns.dart';
import 'package:voicerelay/state/saved_device.dart';

DiscoveredMac _mac({
  required String name,
  required String host,
  required int port,
  String? mid,
  String? fingerprint,
  int? legacyPort,
  required List<SavedAddress> addresses,
}) =>
    DiscoveredMac(
      name: name,
      host: host,
      port: port,
      mid: mid,
      fingerprint: fingerprint,
      legacyPort: legacyPort,
      addresses: addresses,
    );

void main() {
  test('merges TLS and legacy services into one Mac and picks LAN IPv4', () {
    final services = [
      _mac(
        name: 'VoiceRelay-Mac',
        host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
        port: 8787,
        mid: 'mac-1',
        fingerprint: 'abcdef',
        legacyPort: 8789,
        addresses: [
          const SavedAddress(
            host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
            port: 8787,
            family: 'ipv6',
            scope: 'global',
          ),
          const SavedAddress(host: '192.168.1.5', port: 8787),
        ],
      ),
      _mac(
        name: 'VoiceRelay-Mac (旧版)',
        host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
        port: 8789,
        mid: 'mac-1',
        fingerprint: '',
        legacyPort: 8789,
        addresses: [
          const SavedAddress(
            host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
            port: 8789,
            family: 'ipv6',
            scope: 'global',
          ),
          const SavedAddress(host: '192.168.1.5', port: 8789),
        ],
      ),
    ];

    final merged = mergeDiscoveredMacs(services);

    expect(merged, hasLength(1));
    expect(merged.single.name, 'VoiceRelay-Mac');
    expect(merged.single.host, '192.168.1.5');
    expect(merged.single.port, 8787);
    expect(merged.single.legacyPort, 8789);
    expect(merged.single.effectivePort, 8789);
    expect(merged.single.displayAddress, '192.168.1.5:8789');
    expect(merged.single.fingerprint, 'abcdef');
  });

  test('keeps different Macs separate', () {
    final merged = mergeDiscoveredMacs([
      _mac(
        name: 'VoiceRelay-A',
        host: '192.168.1.5',
        port: 8789,
        mid: 'mac-1',
        legacyPort: 8789,
        addresses: const [SavedAddress(host: '192.168.1.5', port: 8789)],
      ),
      _mac(
        name: 'VoiceRelay-B',
        host: '192.168.1.6',
        port: 8789,
        mid: 'mac-2',
        legacyPort: 8789,
        addresses: const [SavedAddress(host: '192.168.1.6', port: 8789)],
      ),
    ]);

    expect(merged, hasLength(2));
    expect(merged.map((mac) => mac.host),
        containsAll(['192.168.1.5', '192.168.1.6']));
  });

  test('falls back to a global IPv6 address when no IPv4 exists', () {
    final merged = mergeDiscoveredMacs([
      _mac(
        name: 'VoiceRelay-Mac (旧版)',
        host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
        port: 8789,
        mid: 'mac-1',
        legacyPort: 8789,
        addresses: const [
          SavedAddress(
            host: '2409:8a55:324f:4730:caf:4283:616:5dfc',
            port: 8789,
            family: 'ipv6',
            scope: 'global',
          ),
        ],
      ),
    ]);

    expect(merged, hasLength(1));
    expect(merged.single.displayAddress,
        '[2409:8a55:324f:4730:caf:4283:616:5dfc]:8789');
  });
}
