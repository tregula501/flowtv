import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flowtv/core/errors/exceptions.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/datasources/remote/xtream_api_client.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

/// Runs the real download, parse and store code against a local server.
void main() {
  late AppDatabase db;
  late HttpServer server;
  late PlaylistManager manager;
  late String base;
  late Map<String, String> pages;

  setUp(() async {
    db = useTestDatabase();
    pages = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final body = pages[request.uri.queryParameters['action'] ??
          request.uri.path.substring(1)];
      request.response
        ..statusCode = body == null ? 404 : 200
        ..headers.contentType =
            ContentType(body?.startsWith('#') ?? false ? 'text' : 'application',
                body?.startsWith('#') ?? false ? 'plain' : 'json')
        ..add(utf8.encode(body ?? ''))
        ..close();
    });
    addTearDown(() => server.close(force: true));
    base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    manager = container.read(playlistManagerProvider);
  });

  String m3u(List<String> names) => [
        '#EXTM3U',
        for (final n in names) ...[
          '#EXTINF:-1 tvg-id="$n.us" group-title="G",$n',
          'http://h/live/$n.ts',
        ],
      ].join('\n');

  Future<List<Channel>> channels() => db.select(db.channels).get();

  test('refreshing a playlist keeps favorites and history', () async {
    pages['list'] = m3u(['ESPN', 'FS1']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list');
    await db.update(db.channels).write(ChannelsCompanion(
        isFavorite: const Value(true), lastWatched: Value(DateTime(2026))));
    final before = await channels();

    pages['list'] = m3u(['New', 'ESPN', 'FS1']);
    await manager.refreshPlaylist(playlist.id);

    final after = await channels();
    expect(after, hasLength(3));
    for (final old in before) {
      final now = after.singleWhere((c) => c.id == old.id);
      expect(now.name, old.name);
      expect(now.isFavorite, isTrue);
      expect(now.lastWatched, DateTime(2026));
    }
  });

  test('an empty answer keeps the stored channels', () async {
    pages['list'] = m3u(['ESPN', 'FS1']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list');

    pages['list'] = '#EXTM3U\n';
    await expectLater(manager.refreshPlaylist(playlist.id),
        throwsA(isA<PlaylistParseException>()));
    expect(await channels(), hasLength(2));
  });

  test('a playlist without channels cannot be added', () async {
    pages['list'] = '#EXTM3U\n';
    await expectLater(manager.addM3uPlaylist(name: 'P', url: '$base/list'),
        throwsA(isA<PlaylistParseException>()));
    expect(await db.select(db.playlists).get(), isEmpty);
  });

  test('deleting a playlist removes its channels', () async {
    pages['list'] = m3u(['ESPN']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list');
    try {
      await manager.deletePlaylist(playlist.id);
    } catch (_) {
      // Stored logins cannot be reached in tests. The rows go first.
    }
    expect(await channels(), isEmpty);
    expect(await db.select(db.playlists).get(), isEmpty);
  });

  group('Xtream', () {
    XtreamApiClient client() =>
        XtreamApiClient(serverUrl: base, username: 'u', password: 'p');

    test('a rejected login is an error', () async {
      pages['get_user_info'] = '{"user_info":{"auth":0,"status":"Expired"}}';
      await expectLater(
        client().authenticate(),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', contains('Expired'))),
      );
    });

    test('an accepted login is not', () async {
      for (final auth in ['"auth":1,', '"auth":"1",', '']) {
        pages['get_user_info'] =
            '{"user_info":{$auth"status":"Active","username":"u"}}';
        expect((await client().authenticate()).status, 'Active');
      }
    });

    test('an error report is not taken for an empty channel list', () async {
      pages['get_live_streams'] = '{"user_info":{"auth":0}}';
      await expectLater(
          client().getLiveStreams(), throwsA(isA<ApiException>()));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('a list sent as a map is read', () async {
      pages['get_live_streams'] =
          '{"0":{"stream_id":1,"name":"A"},"2":{"stream_id":2,"name":"B"}}';
      expect((await client().getLiveStreams()).map((c) => c.name), ['A', 'B']);
      pages['get_live_streams'] = '{}';
      expect(await client().getLiveStreams(), isEmpty);
    });
  });
}
