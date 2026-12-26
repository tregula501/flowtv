import 'package:flowtv/core/utils/logger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('redactUrl', () {
    const cases = {
      // Xtream
      'http://host:8080/user/secret/123.ts': 'http://host:8080/***/123.ts',
      'http://host/movie/user/secret/9.mkv': 'http://host/***/9.mkv',
      'http://host/player_api.php?username=user&password=secret&action=get_live_streams':
          'http://host/player_api.php?username=***&password=***&action=get_live_streams',
      // Logins and tokens in other places
      'https://host/iptv/user/secret/sports': 'https://host/***/sports',
      'https://host/a/b/user/secret/c/index.m3u8':
          'https://host/***/index.m3u8',
      'https://user:secret@host/list.m3u': 'https://host/list.m3u',
      'https://host/list.m3u?t=secret&e=user': 'https://host/list.m3u?t=***&e=***',
      'https://host/play/secret7f9a8b7c6d5e4f3a2b1c0d9e8f':
          'https://host/***/***',
      // Nothing to hide
      'http://192.168.1.20:4711/live.m3u8': 'http://192.168.1.20:4711/live.m3u8',
      'https://host': 'https://host',
      'ESPN: started in 3s': 'ESPN: started in 3s',
    };

    for (final MapEntry(key: input, value: expected) in cases.entries) {
      test(input, () => expect(AppLogger.redactUrl(input), expected));
    }

    test('handles several addresses in one message', () {
      final redacted = AppLogger.redactUrl(
          'Redirect "http://a/user/secret/1.ts" to http://b/user/secret/2.ts, ok');
      expect(redacted, 'Redirect "http://a/***/1.ts" to http://b/***/2.ts, ok');
    });

    test('hides credentials outside of addresses', () {
      expect(AppLogger.redactUrl('sent password=secret&x=1'),
          'sent password=***&x=1');
    });

    test('no case leaks a secret', () {
      for (final input in cases.keys) {
        expect(AppLogger.redactUrl(input), isNot(contains('secret')));
      }
    });
  });
}
