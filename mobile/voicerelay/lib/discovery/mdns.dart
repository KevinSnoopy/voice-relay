import 'dart:async';

import 'package:multicast_dns/multicast_dns.dart';

import '../state/saved_device.dart';

class DiscoveredMac {
  const DiscoveredMac({
    required this.name,
    required this.host,
    required this.port,
    this.mid,
    this.fingerprint,
    this.legacyPort,
    this.addresses = const <SavedAddress>[],
  });

  final String name;
  final String host;
  final int port;
  final String? mid;
  final String? fingerprint;
  final int? legacyPort;
  final List<SavedAddress> addresses;

  String get displayAddress => host.contains(':') ? '[$host]:$port' : '$host:$port';
}

/// Best-effort Bonjour discovery for `_voicerelay._tcp`.
/// Queries AAAA and A, prefers GUA/ULA over IPv4 and skips link-local IPv6
/// (scope ids are unusable in this API). Corporate Wi-Fi may block multicast.
class MdnsDiscovery {
  Future<List<DiscoveredMac>> discover({Duration timeout = const Duration(seconds: 3)}) async {
    final client = MDnsClient();
    await client.start();
    final found = <String, DiscoveredMac>{};
    try {
      final pointers = client.lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer('_voicerelay._tcp.local'));
      await for (final pointer in pointers.timeout(timeout, onTimeout: (sink) => sink.close())) {
        final name = pointer.domainName.split('.').first;
        await for (final service in client.lookup<SrvResourceRecord>(ResourceRecordQuery.service(pointer.domainName)).timeout(
          const Duration(seconds: 2),
          onTimeout: (sink) => sink.close(),
        )) {
          final fingerprint = await _txtValue(client, pointer.domainName, 'fp');
          final legacyPort = int.tryParse(await _txtValue(client, pointer.domainName, 'lp') ?? '');
          final v6 = <String>[];
          final v4 = <String>[];
          await for (final address in client.lookup<IPAddressResourceRecord>(
            ResourceRecordQuery.addressIPv6(service.target),
          ).timeout(const Duration(seconds: 1), onTimeout: (sink) => sink.close())) {
            final value = address.address.address;
            if (value.startsWith('fe80') || value == '::1') continue;
            v6.add(value);
          }
          await for (final address in client.lookup<IPAddressResourceRecord>(
            ResourceRecordQuery.addressIPv4(service.target),
          ).timeout(const Duration(seconds: 1), onTimeout: (sink) => sink.close())) {
            v4.add(address.address.address);
          }
          final addresses = <SavedAddress>[
            for (final value in v6)
              SavedAddress(
                host: value,
                port: service.port,
                family: 'ipv6',
                scope: value.startsWith('fc') || value.startsWith('fd') ? 'uniqueLocal' : 'global',
              ),
            for (final value in v4) SavedAddress(host: value, port: service.port),
          ];
          final host = addresses.isNotEmpty ? addresses.first.host : service.target;
          found['${fingerprint ?? ''}|$host:${service.port}'] = DiscoveredMac(
            name: name,
            host: host,
            port: service.port,
            fingerprint: fingerprint,
            legacyPort: legacyPort,
            addresses: addresses,
          );
        }
      }
    } on TimeoutException {
      // Normal: mDNS keeps the PTR stream open.
    } catch (_) {
      // Multicast can be blocked; manual connection remains available.
    } finally {
      client.stop();
    }
    return found.values.toList();
  }

  Future<String?> _txtValue(MDnsClient client, String serviceName, String key) async {
    try {
      await for (final record in client.lookup<TxtResourceRecord>(ResourceRecordQuery.text(serviceName)).timeout(
        const Duration(seconds: 1),
        onTimeout: (sink) => sink.close(),
      )) {
        for (final line in record.text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.startsWith('$key=')) {
            return trimmed.substring(key.length + 1);
          }
        }
      }
    } catch (_) {}
    return null;
  }
}