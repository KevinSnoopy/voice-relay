import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/protocol/wire.dart';

void main() {
  test('v2 extended types round-trip while v1 frame bytes stay identical', () {
    final pair = Frame(type: MsgType.pair, payload: encodeJson(<String, dynamic>{'device_pub': 'x'}));
    final encoded = pair.encode();
    expect(encoded[0] >> 4, protocolVersion);
    expect(encoded[0] & 0x0F, 0);
    expect(encoded[4], MsgType.pair.code);

    final ping = Frame(type: MsgType.ping, payload: <int>[1, 2, 3]);
    expect(ping.encode()[0] & 0x0F, MsgType.ping.code);

    final decoded = FrameDecoder().add(encoded);
    expect(decoded.single.type, MsgType.pair);
    expect(decodeJson(decoded.single.payload)['device_pub'], 'x');
  });
}
