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

  /// The port used by the manual pairing-code form. The secure listener and
  /// the legacy listener belong to the same Mac, so the form targets the
  /// legacy port when it exists.
  int get effectivePort => legacyPort ?? port;

  String get displayAddress =>
      host.contains(':') ? '[$host]:$effectivePort' : '$host:$effectivePort';
}

/// Best-effort Bonjour discovery for `_voicerelay._tcp`.
///
/// A Mac advertises two services for the same machine: the TLS listener and
/// the legacy plaintext listener. They are merged by the machine id so the
/// connect screen shows one row instead of two. Addresses are chosen for the
/// manual pairing-code flow: private IPv4 first, then ULA, then GUA, because
/// the legacy listener rejects public sources. Corporate Wi-Fi may block
/// multicast; manual connection remains available.
class MdnsDiscovery {
  Future<List<DiscoveredMac>> discover(
      {Duration timeout = const Duration(seconds: 3)}) async {
    final client = MDnsClient();
    await client.start();
    final found = <DiscoveredMac>[];
    try {
      final pointers = client.lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer('_voicerelay._tcp.local'));
      await for (final pointer
          in pointers.timeout(timeout, onTimeout: (sink) => sink.close())) {
        final name = pointer.domainName.split('.').first;
        await for (final service in client
            .lookup<SrvResourceRecord>(
                ResourceRecordQuery.service(pointer.domainName))
            .timeout(
              const Duration(seconds: 2),
              onTimeout: (sink) => sink.close(),
            )) {
          final fingerprint = await _txtValue(client, pointer.domainName, 'fp');
          final legacyPort = int.tryParse(
              await _txtValue(client, pointer.domainName, 'lp') ?? '');
          final addresses = <SavedAddress>[];
          await for (final address in client
              .lookup<IPAddressResourceRecord>(
                ResourceRecordQuery.addressIPv6(service.target),
              )
              .timeout(const Duration(seconds: 1),
                  onTimeout: (sink) => sink.close())) {
            final value = address.address.address;
            if (value.startsWith('fe80') || value == '::1') continue;
            addresses.add(SavedAddress(
              host: value,
              port: service.port,
              family: 'ipv6',
              scope: value.startsWith('fc') || value.startsWith('fd')
                  ? 'uniqueLocal'
                  : 'global',
            ));
          }
          await for (final address in client
              .lookup<IPAddressResourceRecord>(
                ResourceRecordQuery.addressIPv4(service.target),
              )
              .timeout(const Duration(seconds: 1),
                  onTimeout: (sink) => sink.close())) {
            addresses.add(SavedAddress(
                host: address.address.address, port: service.port));
          }
          found.add(DiscoveredMac(
            name: name,
            host: addresses.isNotEmpty ? addresses.first.host : service.target,
            port: service.port,
            mid: await _txtValue(client, pointer.domainName, 'mid'),
            fingerprint: fingerprint,
            legacyPort: legacyPort,
            addresses: addresses,
          ));
        }
      }
    } on TimeoutException {
      // Normal: mDNS keeps the PTR stream open.
    } catch (_) {
      // Multicast can be blocked; manual connection remains available.
    } finally {
      client.stop();
    }
    return mergeDiscoveredMacs(found);
  }

  Future<String?> _txtValue(
      MDnsClient client, String serviceName, String key) async {
    try {
      await for (final record in client
          .lookup<TxtResourceRecord>(ResourceRecordQuery.text(serviceName))
          .timeout(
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

class _MacGroup {
  _MacGroup({required this.mid, required this.name});

  final String? mid;
  String name;
  int? port;
  int? legacyPort;
  String? fingerprint;
  String? fallbackHost;
  final List<SavedAddress> addresses = <SavedAddress>[];
}

/// Merges the TLS and legacy Bonjour services for one Mac into a single row.
/// Exposed for unit tests; the discovery itself is network-bound.
List<DiscoveredMac> mergeDiscoveredMacs(List<DiscoveredMac> services) {
  final groups = <String, _MacGroup>{};
  for (final service in services) {
    final isLegacy = service.name.endsWith('(旧版)');
    final baseName = isLegacy
        ? service.name.replaceFirst(RegExp(r'\s*\(旧版\)$'), '').trim()
        : service.name;
    final mid = service.mid;
    final key = (mid != null && mid.isNotEmpty) ? mid : baseName;
    final group =
        groups.putIfAbsent(key, () => _MacGroup(mid: mid, name: baseName));
    if (!isLegacy || group.name.isEmpty) {
      group.name = baseName;
    }
    if ((service.fingerprint ?? '').isNotEmpty) {
      group.fingerprint = service.fingerprint;
      group.port = service.port;
    } else {
      group.port ??= service.port;
    }
    group.legacyPort ??= service.legacyPort;
    group.fallbackHost ??= service.host;
    for (final address in service.addresses) {
      if (!group.addresses.any(
          (item) => item.host == address.host && item.port == address.port)) {
        group.addresses.add(address);
      }
    }
  }

  final result = <DiscoveredMac>[];
  for (final group in groups.values) {
    final port = group.port ?? group.legacyPort;
    if (port == null) continue;
    final host = _preferredHost(group.addresses, group.legacyPort ?? port) ??
        _preferredHost(group.addresses, port) ??
        group.fallbackHost;
    if (host == null) continue;
    result.add(DiscoveredMac(
      name: group.name,
      host: host,
      port: port,
      mid: group.mid,
      fingerprint: group.fingerprint,
      legacyPort: group.legacyPort,
      addresses: group.addresses,
    ));
  }
  return result;
}

String? _preferredHost(List<SavedAddress> addresses, int port) {
  final matching = addresses.where((address) => address.port == port).toList();
  if (matching.isEmpty) return null;
  for (final address in matching) {
    if (!address.isIPv6 && _isPrivateIPv4(address.host)) return address.host;
  }
  for (final address in matching) {
    if (!address.isIPv6) return address.host;
  }
  for (final address in matching) {
    if (address.isIPv6 &&
        (address.host.startsWith('fc') || address.host.startsWith('fd'))) {
      return address.host;
    }
  }
  return matching.first.host;
}

bool _isPrivateIPv4(String host) {
  final parts = host.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((part) => part == null)) return false;
  final a = parts[0]!;
  final b = parts[1]!;
  return a == 10 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254);
}
