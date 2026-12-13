import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/screen/screen_client.dart';

void main() {
  test('empty pairing code authenticates the screen channel with v2 signature', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final auths = <Map<String, dynamic>>[];
    final signedChallenges = <List<int>>[];
    final accepted = server.first.then((socket) {
      utf8.decoder.bind(socket).transform(const LineSplitter()).listen((line) {
        final message = jsonDecode(line) as Map<String, dynamic>;
        if (message['op'] == 'hello') {
          socket.writeln(jsonEncode(<String, dynamic>{
            'op': 'challenge',
            'mid': 'mac-mid',
            'challenge': base64Encode(List<int>.filled(32, 7)),
          }));
        } else if (message['op'] == 'auth') {
          auths.add(message);
          socket.writeln(jsonEncode(<String, dynamic>{'op': 'auth_ok'}));
        }
      });
    });

    final client = ScreenClient(
      host: '127.0.0.1',
      port: server.port,
      code: '',
      deviceId: 'device-1',
      identityLoader: () async => ScreenDeviceIdentity(
        deviceId: 'device-1',
        sign: (mid, challenge) async {
          expect(mid, 'mac-mid');
          signedChallenges.add(challenge);
          return Uint8List.fromList(<int>[1, 2, 3]);
        },
      ),
    );
    addTearDown(client.dispose);

    await client.connect();
    await accepted;

    expect(client.authenticated, isTrue);
    expect(auths.single['device_id'], 'device-1');
    expect(auths.single['sig'], base64Encode(<int>[1, 2, 3]));
    expect(auths.single.containsKey('mac'), isFalse);
    expect(signedChallenges.single, List<int>.filled(32, 7));
  });

  test('legacy pairing code still uses HMAC auth without loading device identity', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final auths = <Map<String, dynamic>>[];
    final accepted = server.first.then((socket) {
      utf8.decoder.bind(socket).transform(const LineSplitter()).listen((line) {
        final message = jsonDecode(line) as Map<String, dynamic>;
        if (message['op'] == 'hello') {
          socket.writeln(jsonEncode(<String, dynamic>{
            'op': 'challenge',
            'mid': 'mac-mid',
            'challenge': base64Encode(List<int>.filled(32, 9)),
          }));
        } else if (message['op'] == 'auth') {
          auths.add(message);
          socket.writeln(jsonEncode(<String, dynamic>{'op': 'auth_ok'}));
        }
      });
    });

    final client = ScreenClient(
      host: '127.0.0.1',
      port: server.port,
      code: '123456',
      identityLoader: () async => throw StateError('legacy auth must not load identity'),
    );
    addTearDown(client.dispose);

    await client.connect();
    await accepted;

    expect(client.authenticated, isTrue);
    expect(auths.single['mac'], isA<String>());
    expect(auths.single.containsKey('device_id'), isFalse);
  });
}
