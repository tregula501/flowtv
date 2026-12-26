import 'package:flutter/foundation.dart';

/// Log severity levels, ordered from most to least verbose.
enum LogLevel { debug, info, warning, error }

/// Simple logger utility for FlowTV
class AppLogger {
  static bool _initialized = false;
  static LogLevel _minLevel = LogLevel.debug;

  static final _urlPattern =
      RegExp(r'([a-z][a-z0-9+.-]{0,20}://)(\S+)', caseSensitive: false);
  static final _hostPattern =
      RegExp(r'^([a-z0-9.-]+|\[[0-9a-f:.]+\])(:\d{1,5})?$', caseSensitive: false);

  /// `123.ts` or `player_api.php`. Without an extension it may be a password.
  static final _harmlessName = RegExp(
    r'^(\d{1,12}|[a-z][a-z_-]{0,19})'
    r'\.(php|m3u8?|ts|mp4|mkv|avi|mpd|xml|gz|xml\.gz)$',
    caseSensitive: false,
  );
  static final _harmlessValue = RegExp(r'^\w{1,24}$');
  static const _harmlessParameters = {
    'action',
    'type',
    'output',
    'stream_id',
    'category_id',
    'vod_id',
    'series_id',
  };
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
  /// path if it looks harmless, and which action was asked for.
  static String redactUrl(String message) =>
      message.replaceAllMapped(_urlPattern, (match) {
        // Whatever the sentence around the address has put behind it.
        const punctuation = '"\'<>)]},;:.!';
        final rest = match[2]!;
        var end = rest.length;
        while (end > 0 && punctuation.contains(rest[end - 1])) {
          end--;
        }
        return '${match[1]}${_redactAddress(rest.substring(0, end))}'
            '${rest.substring(end)}';
      }).replaceAllMapped(_credentialPattern, (match) => '${match[1]}***');

  /// [address] is everything after the `://`.
  ///
  /// A password may contain any of the characters that divide an address. So
  /// each part is shown only if it looks right by itself.
  static String _redactAddress(String address) {
    final parts = RegExp(r'^([^/?]*)(/[^?]*)?(\?.*)?$').firstMatch(address);
    if (parts == null) return '***';
    final path = parts[2] ?? '';
    final query = parts[3] ?? '';

    // There may be a login in front of the host.
    final host = parts[1]!.split('@').last;
    final isHost = _hostPattern.hasMatch(host) &&
        !path.contains('@') &&
        !query.contains('@');

    final buffer = StringBuffer(isHost ? host : '***');
    if (path.length > 1) {
      final name = path.substring(path.lastIndexOf('/') + 1);
      if (path.lastIndexOf('/') > 0) buffer.write('/***');
      buffer.write(_harmlessName.hasMatch(name) ? '/$name' : '/***');
    } else {
      buffer.write(path);
    }
    if (query.isNotEmpty) {
      buffer.write('?');
      buffer.writeAll(query.substring(1).split('&').map(_redactParameter), '&');
    }
    return buffer.toString();
  }

  static String _redactParameter(String parameter) {
    final equals = parameter.indexOf('=');
    if (equals < 0) return '***';
    final name = parameter.substring(0, equals);
    final isHarmless = _harmlessParameters.contains(name) &&
        _harmlessValue.hasMatch(parameter.substring(equals + 1));
    if (isHarmless) return parameter;
    return _harmlessValue.hasMatch(name) ? '$name=***' : '***';
  }

  static void _log(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!_initialized) return;
    if (level.index < _minLevel.index) return;

    if (kDebugMode) {
      final timestamp = DateTime.now().toIso8601String();
      final redacted = redactUrl(message);
      final logMessage = '[$timestamp] [${level.name.toUpperCase()}] $redacted';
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
