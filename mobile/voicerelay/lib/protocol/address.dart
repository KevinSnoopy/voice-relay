/// Manual address input normalization. Bare IPv6 is accepted; a port may only
/// be attached with brackets (`[fe80::1%en0]:8787`), so `::1:8787` is never
/// silently split into host `::1` + port `8787`.
class ParsedAddress {
  const ParsedAddress(this.host, this.port);

  final String host;
  final int? port;

  String get display => port == null ? host : (host.contains(':') ? '[$host]:$port' : '$host:$port');
}

ParsedAddress? parseHostPort(String raw, {int? defaultPort}) {
  var value = raw.trim();
  if (value.isEmpty) return null;

  if (value.startsWith('[')) {
    final close = value.indexOf(']');
    if (close < 0) return null;
    final host = value.substring(1, close).trim();
    if (host.isEmpty || !host.contains(':')) return null;
    final rest = value.substring(close + 1);
    if (rest.isEmpty) return ParsedAddress(host, defaultPort);
    if (!rest.startsWith(':')) return null;
    final port = int.tryParse(rest.substring(1));
    if (port == null || port < 1 || port > 65535) return null;
    return ParsedAddress(host, port);
  }

  final colonCount = ':'.allMatches(value).length;
  if (colonCount > 1) {
    // Bare IPv6 address: no unambiguous port suffix.
    if (value.contains('::') || RegExp(r'^[0-9a-fA-F:.%]+$').hasMatch(value)) {
      return ParsedAddress(value, defaultPort);
    }
    return null;
  }
  if (colonCount == 1) {
    final parts = value.split(':');
    final host = parts[0].trim();
    final port = int.tryParse(parts[1]);
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return ParsedAddress(host, port);
  }
  return ParsedAddress(value, defaultPort);
}