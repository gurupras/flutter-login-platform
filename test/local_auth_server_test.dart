import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:liblogin_native/liblogin_native_platform_interface.dart';
import 'package:liblogin_native/local_auth_server.dart';

Future<HttpClientResponse> get(int port, String path) async {
  final c = HttpClient();
  final r = await (await c.get('127.0.0.1', port, path)).close();
  return r;
}

Future<String> body(HttpClientResponse r) =>
    r.transform(const SystemEncoding().decoder).join();

void main() {
  const state = 'S3cret-state';
  const path = '/oauth-callback';
  late LocalAuthServer server;
  late int port;

  setUp(() async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = probe.port;
    await probe.close();
    server = LocalAuthServer(
      exchangeTimeout: const Duration(milliseconds: 300),
      attemptTimeout: const Duration(milliseconds: 600),
    );
  });
  tearDown(() => server.stop());

  test('missing or wrong state is 404 and the attempt keeps waiting', () async {
    var calls = 0;
    await server.start(
      (_) {
        calls++;
        return true;
      },
      port: port,
      path: path,
      state: state,
    );
    expect((await get(port, '/oauth-callback?code=x')).statusCode, 404);
    expect(
      (await get(port, '/oauth-callback?code=x&state=nope')).statusCode,
      404,
    );
    expect((await get(port, '/other?state=$state')).statusCode, 404);
    expect(calls, 0);
    expect(server.isRunning, isTrue);
  });

  test(
    'valid callback holds the response until the exchange is done',
    () async {
      final gate = Completer<bool>();
      await server.start((_) => gate.future, port: port, path: path, state: state);
      final pending = get(port, '/oauth-callback?code=x&state=$state');
      var done = false;
      unawaited(pending.then((_) => done = true));
      await Future.delayed(const Duration(milliseconds: 100));
      expect(done, isFalse);
      gate.complete(true);
      final r = await pending;
      expect(r.statusCode, 200);
      expect(await body(r), contains("You're signed in"));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(server.isRunning, isFalse);
    },
  );

  test('a failed exchange shows the error page, not success', () async {
    await server.start((_) => false, port: port, path: path, state: state);
    final r = await get(port, '/oauth-callback?code=x&state=$state');
    final text = await body(r);
    expect(text, contains("didn't finish"));
    expect(text, isNot(contains("You're signed in")));
  });

  test('an exchange that never finishes ends in the error page', () async {
    await server.start(
      (_) => Completer<bool>().future,
      port: port,
      path: path,
      state: state,
    );
    final r = await get(port, '/oauth-callback?code=x&state=$state');
    expect(await body(r), contains("didn't finish"));
  });

  test('closes and reports after the attempt timeout', () async {
    final timedOut = Completer<void>();
    await server.start(
      (_) => true,
      port: port,
      path: path,
      state: state,
      onTimeout: timedOut.complete,
    );
    await timedOut.future.timeout(const Duration(seconds: 2));
    expect(server.isRunning, isFalse);
  });

  test('port taken throws PortInUse', () async {
    final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(other.close);
    expect(
      server.start((_) => true, port: port, path: path, state: state),
      throwsA(isA<PortInUse>()),
    );
  });

  group('the listener answers on the path it is given', () {
    const given = '/oauth2/callback';

    test('a hand-back on that path is accepted, extra values and all', () async {
      String? seen;
      await server.start(
        (url) {
          seen = url;
          return true;
        },
        port: port,
        path: given,
        state: state,
      );
      final r = await get(
        port,
        '$given?code=x&locale=en&userState=Authenticated&state=$state',
      );
      expect(r.statusCode, 200);
      expect(await body(r), contains("You're signed in"));
      expect(Uri.parse(seen!).path, given);
      expect(Uri.parse(seen!).queryParameters['code'], 'x');
    });

    test('another path is still a 404, with the right state too', () async {
      var calls = 0;
      await server.start(
        (_) {
          calls++;
          return true;
        },
        port: port,
        path: given,
        state: state,
      );
      for (final other in [
        '/oauth-callback',
        '/',
        '/favicon.ico',
        '/oauth2/callback/',
        '/oauth2',
      ]) {
        expect(
          (await get(port, '$other?code=x&state=$state')).statusCode,
          404,
          reason: other,
        );
      }
      expect(calls, 0);
      expect(server.isRunning, isTrue);
    });

    test('a wrong or missing state on that path is still refused', () async {
      var calls = 0;
      await server.start(
        (_) {
          calls++;
          return true;
        },
        port: port,
        path: given,
        state: state,
      );
      expect((await get(port, '$given?code=x')).statusCode, 404);
      expect((await get(port, '$given?code=x&state=nope')).statusCode, 404);
      expect(calls, 0);
      expect(server.isRunning, isTrue);
    });

    test('a second hand-back after the accepted one is not taken', () async {
      final gate = Completer<bool>();
      var calls = 0;
      await server.start(
        (_) {
          calls++;
          return gate.future;
        },
        port: port,
        path: given,
        state: state,
      );
      final first = get(port, '$given?code=x&state=$state');
      await Future.delayed(const Duration(milliseconds: 50));
      expect((await get(port, '$given?code=y&state=$state')).statusCode, 404);
      gate.complete(true);
      expect((await first).statusCode, 200);
      expect(calls, 1);
    });

    // Two apps share this helper, each with its own return address.
    for (final address in [
      'http://127.0.0.1:43943/oauth2/callback',
      'http://127.0.0.1:43951/oauth-callback',
    ]) {
      test('the hand-back to $address is accepted', () async {
        final redirect = Uri.parse(address);
        var calls = 0;
        await server.start(
          (_) {
            calls++;
            return true;
          },
          port: port,
          path: LocalAuthServer.pathOf(redirect),
          state: state,
        );
        final r = await get(port, '${redirect.path}?code=x&state=$state');
        expect(r.statusCode, 200);
        expect(calls, 1);
      });
    }

    test('an address with no path is asked for as /', () {
      expect(LocalAuthServer.pathOf(Uri.parse('http://127.0.0.1:1234')), '/');
      expect(
        LocalAuthServer.pathOf(Uri.parse('http://127.0.0.1:1234$given')),
        given,
      );
    });
  });

  test('a new attempt replaces the old listener', () async {
    await server.start((_) => true, port: port, path: path, state: state);
    await server.start((_) => true, port: port, path: path, state: 'other');
    expect((await get(port, '/oauth-callback?state=$state')).statusCode, 404);
  });
}
