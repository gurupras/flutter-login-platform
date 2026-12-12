import 'dart:async';
import 'dart:io';

import 'helper_log.dart';
import 'liblogin_native_platform_interface.dart' show PortInUse;

/// Receives the browser's redirect on `http://127.0.0.1:<port><path>`, the
/// port and path of the app's own redirect address.
///
/// Only a request for that path with the `state` of the current attempt counts; anything
/// else is answered 404 and ignored, so a web page cannot end or spoil the
/// attempt. The response to the valid request is held until [onRedirect]
/// finishes, so the success page appears only when sign-in really succeeded.
/// Each step is a debug line on [helperLog]. Of a request only its method,
/// its path and which check refused it are logged, never its query (the code
/// and state).
class LocalAuthServer {
  /// The path a browser asks for when sent to [redirect]. An address with no
  /// path is asked for as `/`.
  static String pathOf(Uri redirect) =>
      redirect.path.isEmpty ? '/' : redirect.path;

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
  /// running listener from an earlier attempt is closed first. [path] is the
  /// path of the redirect address the sign-in server was given ([pathOf]); no
  /// other path is answered. [onTimeout] runs if no valid callback arrives
  /// within [attemptTimeout].
  /// Throws [PortInUse] when the port is taken.
  Future<void> start(
    FutureOr<Object?> Function(String url) onRedirect, {
    required int port,
    required String path,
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
      helperLog.w('Listener not opened: port $port is in use');
      throw PortInUse(port);
    }
    _handled = false;
    final server = _server!;
    helperLog.d('Listener opened on 127.0.0.1 port $port path $path');
    _attemptTimer = Timer(attemptTimeout, () {
      if (_handled || _server != server) return;
      helperLog.w(
        'Timed out: no hand-back in ${attemptTimeout.inSeconds}s, '
        'listener closed',
      );
      stop();
      onTimeout?.call();
    });
    server.listen((request) => _serve(request, port, path, state, onRedirect));
  }

  Future<void> _serve(
    HttpRequest request,
    int port,
    String path,
    String state,
    FutureOr<Object?> Function(String url) onRedirect,
  ) async {
    final uri = request.uri;
    final given = uri.queryParameters['state'];
    final String? refusal;
    if (request.method != 'GET') {
      refusal = 'not a GET';
    } else if (uri.path != path) {
      refusal = 'wrong path, listening on $path';
    } else if (given == null) {
      refusal = 'no state';
    } else if (!_sameText(given, state)) {
      refusal = 'state is not this attempt';
    } else if (_handled) {
      refusal = 'a hand-back was already accepted';
    } else {
      refusal = null;
    }
    if (refusal != null) {
      // The path is the asker's own text: cut it so a line stays a line.
      final asked = uri.path.length > 60
          ? '${uri.path.substring(0, 60)}...'
          : uri.path;
      helperLog.d('Request refused (${request.method} $asked): $refusal');
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    _handled = true;
    _attemptTimer?.cancel();
    helperLog.d('Hand-back accepted on $path');

    var ok = false;
    try {
      final result = await Future.sync(
        () => onRedirect('http://127.0.0.1:$port${uri.toString()}'),
      ).timeout(exchangeTimeout);
      ok = result != false;
    } on TimeoutException {
      helperLog.w(
        'The app did not finish the sign-in in ${exchangeTimeout.inSeconds}s',
      );
      ok = false;
    } catch (e) {
      helperLog.w('Finishing the sign-in failed: ${e.runtimeType}');
      ok = false;
    }
    helperLog.d('Browser shown ${ok ? 'signed in' : 'sign-in failed'}');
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
    if (server != null) helperLog.d('Listener closed');
    await server?.close(force: true);
  }

  static const _successPage = '''<!doctype html>
<html><head><meta charset="utf-8"><title>Signed in</title></head>
<body><h1>You're signed in</h1><p>You can close this tab and return to the app.</p></body></html>''';

  static const _failurePage = '''<!doctype html>
<html><head><meta charset="utf-8"><title>Sign-in failed</title></head>
<body><h1>Sign-in didn't finish</h1><p>Return to the app and try again.</p></body></html>''';
}
