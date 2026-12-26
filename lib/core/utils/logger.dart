import 'package:flutter/foundation.dart';

/// Log severity levels, ordered from most to least verbose.
enum LogLevel { debug, info, warning, error }

/// Simple logger utility for FlowTV
class AppLogger {
  static bool _initialized = false;
  static LogLevel _minLevel = LogLevel.debug;

  static final _urlPattern = RegExp(
    r'''(https?://)([^/\s?#"']+)([^\s?#"']*)(\?[^\s#"']*)?''',
    caseSensitive: false,
  );
  static final _queryValuePattern = RegExp(r'([^?&=]+)=([^&]*)');
  static final _credentialPattern = RegExp(
    r'((?:username|password|token|api_key)=)[^&\s]+',
    caseSensitive: false,
  );

  static void init() {
    _initialized = true;
  }

  /// Set the minimum log level. Messages below this level are suppressed.
  static void setLevel(LogLevel level) {
    _minLevel = level;
  }

  /// Strip credentials from URLs and common secret patterns before logging.
  ///
  /// Providers put logins and tokens anywhere in an address, in ever new
  /// arrangements: `/user/password/123.ts`, `/iptv/account/token/list`,
  /// `?username=…`. So nothing is recognized as a secret here. Instead only the
  /// parts that are needed to follow a log are kept: the host, the end of the
  /// path, and which action was asked for.
  static String redactUrl(String message) {
    return message.replaceAllMapped(_urlPattern, (match) {
      final host = match[2]!.split('@').last;
      final path = match[3]!.split('/').where((s) => s.isNotEmpty).toList();
      final query = match[4] ?? '';

      final shownPath = [
        if (path.length > 1) '***',
        if (path.isNotEmpty) _isNameLike(path.last) ? path.last : '***',
      ].map((segment) => '/$segment').join();
      final shownQuery = query.replaceAllMapped(
        _queryValuePattern,
        (q) => q[1] == 'action' ? q[0]! : '${q[1]}=***',
      );
      return '${match[1]}$host$shownPath$shownQuery';
    }).replaceAllMapped(_credentialPattern, (match) => '${match[1]}***');
  }

  /// Whether the last part of a path says what was requested, like `123.ts` or
  /// `player_api.php`, and is not itself a long random token.
  static bool _isNameLike(String segment) =>
      segment.length <= 24 || segment.contains('.');

  static void _log(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!_initialized) return;
    if (level.index < _minLevel.index) return;

    final timestamp = DateTime.now().toIso8601String();
    final redacted = redactUrl(message);
    final logMessage = '[$timestamp] [${level.name.toUpperCase()}] $redacted';

    if (kDebugMode) {
      // ignore: avoid_print
      print(logMessage);
      if (error != null) {
        // ignore: avoid_print
        print('Error: ${redactUrl(error.toString())}');
      }
      if (stackTrace != null) {
        // ignore: avoid_print
        print('StackTrace: ${redactUrl(stackTrace.toString())}');
      }
    }
  }

  static void debug(String message) => _log(LogLevel.debug, message);
  static void info(String message) => _log(LogLevel.info, message);
  static void warning(String message) => _log(LogLevel.warning, message);
  static void error(String message, [Object? error, StackTrace? stackTrace]) {
    _log(LogLevel.error, message, error, stackTrace);
  }
}
