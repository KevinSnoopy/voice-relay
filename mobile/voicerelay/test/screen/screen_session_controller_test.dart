import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:voicerelay/screen/screen_client.dart';
import 'package:voicerelay/screen/screen_session_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stop during connect disposes the registered client and renderer only once', () async {
    final connection = Completer<void>();
    final client = _FakeScreenClient(connection);
    final renderer = _FakeRenderer();
    final session = _controller(client, renderer);

    final starting = session.start();
    await Future<void>.delayed(Duration.zero);
    expect(session.client, same(client));

    final stopping = session.stop();
    connection.complete();
    await starting;
    await stopping;

    expect(client.disposeCalls, 1);
    expect(client.stopCalls, 1);
    expect(renderer.disposeCalls, 1);
    expect(session.client, isNull);
    expect(session.renderer, isNull);
  });

  test('failed connect after stop does not dispose the old objects again or leak', () async {
    final connection = Completer<void>();
    final client = _FakeScreenClient(connection, fail: true);
    final renderer = _FakeRenderer();
    final session = _controller(client, renderer);

    final starting = session.start();
    await Future<void>.delayed(Duration.zero);
    final stopping = session.stop();
    connection.completeError(StateError('late failure'));
    await starting;
    await stopping;

    expect(client.disposeCalls, 1);
    expect(renderer.disposeCalls, 1);
    expect(session.error, isNull);
    expect(session.active, isFalse);
  });

  test('connect failure disposes the registered client and renderer', () async {
    final connection = Completer<void>();
    final client = _FakeScreenClient(connection, connectError: StateError('connect failed'));
    final renderer = _FakeRenderer();
    final session = _controller(client, renderer);

    connection.complete();
    await session.start();

    expect(client.disposeCalls, 1);
    expect(renderer.disposeCalls, 1);
    expect(session.client, isNull);
    expect(session.renderer, isNull);
    expect(session.error, contains('connect failed'));
  });

  test('a stale start cannot clear a newer registered session', () async {
    final firstConnection = Completer<void>();
    final first = _FakeScreenClient(firstConnection);
    final firstRenderer = _FakeRenderer();
    final second = _FakeScreenClient(Completer<void>()..complete());
    final secondRenderer = _FakeRenderer();
    var clientCount = 0;
    var rendererCount = 0;
    final session = ScreenSessionController(
      host: '127.0.0.1',
      port: 8788,
      code: '123456',
      clientFactory: () => clientCount++ == 0 ? first : second,
      rendererFactory: () => rendererCount++ == 0 ? firstRenderer : secondRenderer,
    );

    final firstStart = session.start();
    await Future<void>.delayed(Duration.zero);
    await session.stop();
    firstConnection.complete();
    await firstStart;

    // The first start was invalidated, so a new explicit start owns the new
    // objects. It must be possible to establish a fresh session afterwards.
    await session.start();
    expect(session.client, same(second));
    expect(session.renderer, same(secondRenderer));
    expect(first.disposeCalls, 1);
    expect(firstRenderer.disposeCalls, 1);
    await session.stop();
    expect(second.disposeCalls, 1);
    expect(secondRenderer.disposeCalls, 1);
  });
}

ScreenSessionController _controller(_FakeScreenClient client, _FakeRenderer renderer) {
  return ScreenSessionController(
    host: '127.0.0.1',
    port: 8788,
    code: '123456',
    clientFactory: () => client,
    rendererFactory: () => renderer,
  );
}

class _FakeScreenClient extends ScreenClient {
  _FakeScreenClient(this.connection, {this.fail = false, this.connectError})
      : super(host: '127.0.0.1', port: 8788, code: '123456');

  final Completer<void> connection;
  final bool fail;
  final Object? connectError;
  int disposeCalls = 0;
  int stopCalls = 0;

  @override
  Future<void> connect() async {
    await connection.future;
    if (connectError != null) throw connectError!;
  }

  @override
  Future<void> start({int width = 1600, int height = 1000, int fps = 30}) async {}

  @override
  void requestWindows() {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  void dispose() {
    disposeCalls++;
    super.dispose();
  }
}

class _FakeRenderer extends RTCVideoRenderer {
  int disposeCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await super.dispose();
  }
}
