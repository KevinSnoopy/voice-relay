import 'dart:io';

import 'package:crypto/crypto.dart';

/// Fingerprint normalization and matching shared by the real transport and the
/// pre-connect address probe. Pinning must be checked after the TLS handshake as
/// well: `SecureSocket.onBadCertificate` is only invoked when the platform
/// rejects a certificate, so a chain-trusted certificate would otherwise bypass
/// the pin entirely.
String normalizeCertificateFingerprint(String value) =>
    value.replaceAll(':', '').trim().toLowerCase();

String certificateFingerprint(X509Certificate certificate) =>
    sha256.convert(certificate.der).toString().toLowerCase();

bool certificateMatchesFingerprint(
  X509Certificate? certificate,
  String fingerprint,
) {
  final expected = normalizeCertificateFingerprint(fingerprint);
  if (certificate == null || expected.isEmpty) return false;
  return certificateFingerprint(certificate) == expected;
}
