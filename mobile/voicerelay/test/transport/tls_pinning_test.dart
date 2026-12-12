import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/transport/tls_pinning.dart';

class _FakeCertificate implements X509Certificate {
  _FakeCertificate(this.der);

  @override
  final Uint8List der;

  @override
  String get pem => '';

  @override
  Uint8List get sha1 => Uint8List(0);

  @override
  String get subject => '';

  @override
  String get issuer => '';

  @override
  DateTime get startValidity => DateTime(2020);

  @override
  DateTime get endValidity => DateTime(2030);
}

void main() {
  test('fingerprints ignore separators and case', () {
    final certificate = _FakeCertificate(Uint8List.fromList(<int>[1, 2, 3]));
    final digest = sha256.convert(certificate.der).toString();
    expect(certificateFingerprint(certificate), digest);
    expect(normalizeCertificateFingerprint('AB:CD:EF'), 'abcdef');
    expect(
      certificateMatchesFingerprint(certificate, '${digest.substring(0, 8)}:${digest.substring(8)}'.toUpperCase()),
      isTrue,
    );
  });

  test('missing or empty pins never match', () {
    final certificate = _FakeCertificate(Uint8List.fromList(<int>[9]));
    expect(certificateMatchesFingerprint(null, 'ab'), isFalse);
    expect(certificateMatchesFingerprint(certificate, ''), isFalse);
    expect(certificateMatchesFingerprint(certificate, '  '), isFalse);
  });

  test('a different certificate never matches', () {
    final certificate = _FakeCertificate(Uint8List.fromList(<int>[4, 5]));
    expect(certificateMatchesFingerprint(certificate, 'ab' * 32), isFalse);
  });
}
