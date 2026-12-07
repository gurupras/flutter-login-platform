import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:liblogin_native/liblogin_native_platform_interface.dart';
import 'package:url_launcher/url_launcher.dart';
import 'local_auth_server.dart';

/// The desktop implementation of [LibloginNativePlatform] for Linux, Windows, and macOS.
class LibloginNativeDesktop extends LibloginNativePlatform {
  final LocalAuthServer _localAuthServer = LocalAuthServer();
  Function(String)? _authRedirectHandler;

  /// Registers this class as the default instance of [LibloginNativePlatform].
  static void registerWith() {
    LibloginNativePlatform.instance = LibloginNativeDesktop();
  }

  @override
  Future<void> setAuthRedirectHandler(Function(String) handler) async {
    _authRedirectHandler = handler;
  }

  @override
  Future<bool> login({
    required Uri authUri,
    required String redirectUri,
  }) async {
    try {
      if (_authRedirectHandler == null) {
        throw Exception(
          'Auth redirect handler not set. Call setAuthRedirectHandler first.',
        );
      }

      final Uri redirect = Uri.parse(redirectUri);
      int port = redirect.port;

      final state = authUri.queryParameters['state'];
      if (state == null || state.isEmpty) {
        throw ArgumentError('authUri has no state');
      }
      final handler = _authRedirectHandler!;
      // Start the local server, passing the handler that AuthService gave us.
      // A five-minute silence reaches the handler as error=timeout.
      await _localAuthServer.start(
        handler,
        port: port,
        state: state,
        onTimeout: () => handler(
          Uri(
            scheme: 'http',
            host: '127.0.0.1',
            port: port,
            path: LocalAuthServer.callbackPath,
            queryParameters: {'error': 'timeout', 'state': state},
          ).toString(),
        ),
      );

      if (await canLaunchUrl(authUri)) {
        await launchUrl(authUri, mode: LaunchMode.externalApplication);
        return true;
      } else {
        await _localAuthServer.stop();
        return false;
      }
    } catch (e) {
      await _localAuthServer.stop();
      debugPrint('Failed to initiate login: ${e.runtimeType}');
      // Re-throw the exception so the caller (AuthService) can handle it.
      rethrow;
    }
  }

  @override
  Future<String?> getPlatformVersion() async {
    // Return a string indicating the platform
    return Platform.operatingSystem;
  }
}
