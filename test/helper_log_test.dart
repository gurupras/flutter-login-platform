// The helper's log lines: each step of the desktop listener is reported,
// every line carries the helper's tag in its own text, and no line holds the
// one-time code, the state or anything else from a request's query.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:liblogin_native/helper_log.dart';
import 'package:liblogin_native/liblogin_native_platform_interface.dart';
import 'package:liblogin_native/local_auth_server.dart';
import 'package:logger/logger.dart';

Future<int> get(int port, String path, {String method = 'GET'}) async {
  final client = HttpClient();
  final request = await client.open(method, '127.0.0.1', port, path);
  final response = await request.close();
  await response.drain<void>();
  client.close();
  return response.statusCode;
}

void main() {
  const state = 'S3cret-state';
  const code = 'one-time-code';
  const path = '/oauth2/callback';
  final lines = <LogEvent>[];
  void listen(LogEvent event) => lines.add(event);
  late LocalAuthServer server;
  late int port;

  bool has(Level level, String part) => lines.any(
    (line) => line.level == level && '${line.message}'.contains(part),
  );

  setUp(() async {
    lines.clear();
    Logger.addLogListener(listen);
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = probe.port;
    await probe.close();
    server = LocalAuthServer(
      exchangeTimeout: const Duration(milliseconds: 300),
      attemptTimeout: const Duration(milliseconds: 600),
    );
  });

  tearDown(() async {
    await server.stop();
    Logger.removeLogListener(listen);
    for (final line in lines) {
      final text = '${line.message}';
      expect(text, startsWith('[liblogin:helper] '));
      expect(text, isNot(contains(state)));
      expect(text, isNot(contains(code)));
      expect(text, isNot(contains('?')));
    }
  });

  test('the helper sets no filter and no output of its own', () {
    // So the app's defaults decide what is kept.
    final before = Logger.defaultFilter;
    var asked = 0;
    Logger.defaultFilter = () {
      asked++;
      return ProductionFilter();
    };
    addTearDown(() => Logger.defaultFilter = before);
    // The helper's log is made once, perhaps before this test. A log made
    // the same way asks the default the first time it is used.
    helperLog.d('a step');
    expect(asked, lessThanOrEqualTo(1));
    expect(has(Level.debug, 'a step'), isTrue);
  });

  test('opening says which port and path, closing is reported', () async {
    await server.start((_) => true, port: port, path: path, state: state);
    expect(
      has(Level.debug, 'Listener opened on 127.0.0.1 port $port path $path'),
      isTrue,
    );
    await server.stop();
    expect(has(Level.debug, 'Listener closed'), isTrue);
  });

  test('each refused request says why, without its query', () async {
    await server.start((_) => true, port: port, path: path, state: state);

    await get(port, '/oauth-callback?code=$code&state=$state');
    expect(
      has(Level.debug, 'Request refused (GET /oauth-callback): wrong path'),
      isTrue,
    );

    await get(port, '$path?code=$code');
    expect(has(Level.debug, 'Request refused (GET $path): no state'), isTrue);

    await get(port, '$path?code=$code&state=someone-elses');
    expect(has(Level.debug, 'state is not this attempt'), isTrue);

    await get(port, '$path?code=$code&state=$state', method: 'POST');
    expect(has(Level.debug, 'Request refused (POST $path): not a GET'), isTrue);

    for (final line in lines) {
      expect('${line.message}', isNot(contains('someone-elses')));
    }
  });

  test('an accepted hand-back and what the browser was shown', () async {
    await server.start((_) => true, port: port, path: path, state: state);
    expect(await get(port, '$path?code=$code&state=$state'), 200);
    expect(has(Level.debug, 'Hand-back accepted on $path'), isTrue);
    expect(has(Level.debug, 'Browser shown signed in'), isTrue);

    // The listener is closed by now, so start again to see a late repeat.
    lines.clear();
    final gate = Completer<bool>();
    await server.start((_) => gate.future, port: port, path: path, state: state);
    final first = get(port, '$path?code=$code&state=$state');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await get(port, '$path?code=$code&state=$state');
    expect(has(Level.debug, 'a hand-back was already accepted'), isTrue);
    gate.complete(false);
    await first;
    expect(has(Level.debug, 'Browser shown sign-in failed'), isTrue);
  });

  test('an app that never finishes the sign-in is a warning', () async {
    await server.start(
      (_) => Completer<bool>().future,
      port: port,
      path: path,
      state: state,
    );
    await get(port, '$path?code=$code&state=$state');
    expect(has(Level.warning, 'did not finish the sign-in'), isTrue);
  });

  test('nobody coming back is reported as timed out', () async {
    final timedOut = Completer<void>();
    await server.start(
      (_) => true,
      port: port,
      path: path,
      state: state,
      onTimeout: timedOut.complete,
    );
    await timedOut.future.timeout(const Duration(seconds: 2));
    expect(has(Level.warning, 'Timed out'), isTrue);
  });

  test('a taken port is a warning naming the port', () async {
    final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(other.close);
    await expectLater(
      server.start((_) => true, port: port, path: path, state: state),
      throwsA(isA<PortInUse>()),
    );
    expect(has(Level.warning, 'port $port is in use'), isTrue);
  });
}
