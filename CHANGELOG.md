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
