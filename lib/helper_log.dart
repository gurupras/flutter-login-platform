import 'package:logger/logger.dart';

/// The helper's one log. It passes no filter and no output of its own, so the
/// app decides what is kept by setting the logger package's defaults
/// (`Logger.defaultFilter`, `Logger.defaultOutput`) and can hear every line
/// with `Logger.addLogListener`. Every message starts `[liblogin:helper]`, in
/// the message text itself, because a listener is handed the text and not
/// what a printer adds.
///
/// Steps are debug lines, problems are warnings. Never put a token, one-time
/// code, state value or the query of an address in a line.
final Logger helperLog = _HelperLog();

class _HelperLog extends Logger {
  _HelperLog() : super(printer: SimplePrinter(printTime: false, colors: false));

  @override
  void log(
    Level level,
    dynamic message, {
    DateTime? time,
    Object? error,
    StackTrace? stackTrace,
  }) => super.log(
    level,
    '[liblogin:helper] $message',
    time: time,
    error: error,
    stackTrace: stackTrace,
  );
}
