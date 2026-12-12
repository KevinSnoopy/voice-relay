import 'dart:async';
import 'dart:io';

import 'tls_pinning.dart';
import 'transport.dart';

class TcpTransport implements RelayTransport {
  TcpTransport({required this.host, required this.port, this.fingerprint});

  final String host;
  final int port;

  /// Lowercase hex SHA-256 of the Mac certificate. When set the transport uses
  /// TLS and refuses any other certificate; when null it is the legacy
  /// plaintext LAN path.
  final String? fingerprint;

  Socket? _socket;
  StreamSubscription<List<int>>? _subscription;
  final StreamController<List<int>> _incoming = StreamController<List<int>>.broadcast();

  @override
  Future<void> connect() async {
    final pinned = normalizeCertificateFingerprint(fingerprint ?? '');
    final Socket socket;
    if (pinned.isEmpty) {
      // A non-null but empty fingerprint means the caller expected TLS. Never
      // silently downgrade it to plaintext.
      if (fingerprint != null) {
        throw const HandshakeException('缺少证书指纹，拒绝建立未认证连接');
      }
      socket = await Socket.connect(host, port, timeout: const Duration(seconds: 6));
    } else {
      final secure = await SecureSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 6),
        // Self-signed certificates fail platform chain validation, so this
        // callback is the only place the pin can approve them.
        onBadCertificate: (certificate) => certificateMatchesFingerprint(certificate, pinned),
      );
      // Platform-trusted certificates never reach onBadCertificate. The pin
      // must therefore be checked unconditionally after the handshake.
      if (!certificateMatchesFingerprint(secure.peerCertificate, pinned)) {
        secure.destroy();
        throw const HandshakeException('证书指纹与二维码不一致，已拒绝连接');
      }
      socket = secure;
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;
    _subscription = socket.listen(
      _incoming.add,
      onError: (Object error) => _incoming.addError(error),
      onDone: () {
        if (!_incoming.isClosed) _incoming.close();
      },
      cancelOnError: true,
    );
  }

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  void send(List<int> bytes) {
    _socket?.add(bytes);
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    _subscription = null;
    _socket?.destroy();
    _socket = null;
    if (!_incoming.isClosed) await _incoming.close();
  }
}