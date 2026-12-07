import 'dart:async';
import 'dart:io';

import 'liblogin_native_platform_interface.dart' show PortInUse;

/// Receives the browser's redirect on `http://127.0.0.1:<port>/oauth-callback`.
///
/// Only a request with the `state` of the current attempt counts; anything
/// else is answered 404 and ignored, so a web page cannot end or spoil the
/// attempt. The response to the valid request is held until [onRedirect]
/// finishes, so the success page appears only when sign-in really succeeded.
/// Nothing from the request (URL, code, state) is logged.
class LocalAuthServer {
  static const callbackPath = '/oauth-callback';

  /// How long the held response waits for the app to finish the exchange.
  final Duration exchangeTimeout;

  /// How long the listener waits for a valid callback before giving up.
  final Duration attemptTimeout;

  LocalAuthServer({
    this.exchangeTimeout = const Duration(seconds: 30),
    this.attemptTimeout = const Duration(minutes: 5),
  });

  HttpServer? _server;
  Timer? _attemptTimer;
  bool _handled = false;

  bool get isRunning => _server != null;

  /// Starts listening for one attempt. [onRedirect] gets the callback URL and
  /// returns whether sign-in succeeded (`false` shows the error page). A
  /// running listener from an earlier attempt is closed first. [onTimeout]
  /// runs if no valid callback arrives within [attemptTimeout].
  /// Throws [PortInUse] when the port is taken.
  Future<void> start(
    FutureOr<Object?> Function(String url) onRedirect, {
    required int port,
    required String state,
    void Function()? onTimeout,
  }) async {
    await stop();
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      // On a fixed unprivileged loopback port the only realistic cause is
      // another program holding it (the OS code differs per platform, and
      // Dart words a same-process clash without one).
      _server = null;
      throw PortInUse(port);
    }
    _handled = false;
    final server = _server!;
    _attemptTimer = Timer(attemptTimeout, () {
      if (_handled || _server != server) return;
      stop();
      onTimeout?.call();
    });
    server.listen((request) => _serve(request, port, state, onRedirect));
  }

  Future<void> _serve(
    HttpRequest request,
    int port,
    String state,
    FutureOr<Object?> Function(String url) onRedirect,
  ) async {
    final uri = request.uri;
    final given = uri.queryParameters['state'];
    if (request.method != 'GET' ||
        uri.path != callbackPath ||
        given == null ||
        !_sameText(given, state) ||
        _handled) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    _handled = true;
    _attemptTimer?.cancel();

    var ok = false;
    try {
      final result = await Future.sync(
        () => onRedirect('http://127.0.0.1:$port${uri.toString()}'),
      ).timeout(exchangeTimeout);
      ok = result != false;
    } catch (_) {
      ok = false;
    }
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..headers.set('Referrer-Policy', 'no-referrer')
      ..write(ok ? _successPage : _failurePage);
    await request.response.close();
    await stop();
  }

  /// Equal-length comparison without an early exit.
  static bool _sameText(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> stop() async {
    _attemptTimer?.cancel();
    _attemptTimer = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  static const _successPage = '''<!doctype html>
<html><head><meta charset="utf-8"><title>Signed in</title></head>
<body><h1>You're signed in</h1><p>You can close this tab and return to the app.</p></body></html>''';

  static const _failurePage = '''<!doctype html>
<html><head><meta charset="utf-8"><title>Sign-in failed</title></head>
<body><h1>Sign-in didn't finish</h1><p>Return to the app and try again.</p></body></html>''';
}
