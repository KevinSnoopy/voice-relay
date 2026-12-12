import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/address.dart';

void main() {
  test('bracketed IPv6 carries an explicit port', () {
    final parsed = parseHostPort('[::1]:8787')!;
    expect(parsed.host, '::1');
    expect(parsed.port, 8787);
  });

  test('bare IPv6 is never split into host and port', () {
    final parsed = parseHostPort('::1:8787')!;
    expect(parsed.host, '::1:8787');
    expect(parsed.port, isNull);
    expect(parseHostPort('fe80::1%en0')!.host, 'fe80::1%en0');
  });

  test('IPv4 host:port and plain host', () {
    expect(parseHostPort('192.168.2.18:9000')!.port, 9000);
    expect(parseHostPort('192.168.2.18', defaultPort: 8789)!.port, 8789);
    expect(parseHostPort('[::1]8787'), isNull);
    expect(parseHostPort(''), isNull);
    expect(parseHostPort('192.168.2.18:99999'), isNull);
  });
}
