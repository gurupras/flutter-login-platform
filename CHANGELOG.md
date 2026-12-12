## 0.7.0

- Desktop sign-in listener answers on the path of the redirect address it is
  given, in place of a fixed `/oauth-callback`. 0.6.0 turned away every app
  whose redirect address had another path (for example `/oauth2/callback`)
  with a 404, so browser sign-in never finished. Every other check stays: one
  path, `GET` only, the attempt's `state`, one accepted callback, 127.0.0.1
  only. `LocalAuthServer.start` now takes `path` (`LocalAuthServer.pathOf`
  gives it from the redirect address), and `callbackPath` is gone.
- The redirect address is the listener's only setting: it answers exactly
  that port and path, so register that same address with your sign-in server.
  Both `http://127.0.0.1:43943/oauth2/callback` and
  `http://127.0.0.1:43951/oauth-callback` are covered by tests.
- Logging goes through the `logger` package in place of `debugPrint`, with no
  filter or output of its own, so the app chooses what is kept
  (`Logger.defaultFilter`, `Logger.defaultOutput`, `Logger.addLogListener`).
  Every message starts `[liblogin:helper]`. The desktop listener reports each
  step at debug level: opened on which port and path, each refused request
  with its method, path and reason, hand-back accepted, what the browser was
  shown, closed. Port in use, timed out and a sign-in the app did not finish
  are warnings. No line holds a code, a state value or an address query.
- Android no longer writes the redirect address, with its one-time code and
  state, to the system log.

## 0.6.0

- Desktop sign-in listener hardened: binds 127.0.0.1 only, answers only
  `GET /oauth-callback` carrying the attempt's `state` (anything else is a
  404), holds the browser response until the app finished the exchange so the
  success page shows only on real success, logs nothing from the request, and
  closes on success, failure, a new attempt, or 5 minutes without a valid
  callback.
- `PortInUse` is thrown when the callback port is taken.
- The redirect handler may return `Future<bool>` (false shows the failure
  page); `start` now takes the attempt's `state` and an `onTimeout` callback.
- Redirect URLs are no longer written to the debug log.

## 0.0.1

* TODO: Describe initial release.
