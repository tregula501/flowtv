import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flowtv/core/errors/exceptions.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/datasources/remote/xtream_api_client.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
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
  late int requests;

  setUp(() async {
    db = useTestDatabase();
    pages = {};
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      requests++;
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

  test('the guide is fetched again when channels need more of it', () async {
    Future<DateTime?> guideTime() async =>
        (await db.select(db.playlists).getSingle()).epgUpdatedAt;

    pages['list'] = m3u(['ESPN']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list');
    await db.update(db.playlists)
        .write(PlaylistsCompanion(epgUpdatedAt: Value(DateTime(2026))));

    await manager.refreshPlaylist(playlist.id);
    expect(await guideTime(), DateTime(2026));

    pages['list'] = m3u(['ESPN', 'FS1']);
    await manager.refreshPlaylist(playlist.id);
    expect(await guideTime(), isNull);
  });

  test('a new guide address is fetched at once', () async {
    pages['list'] = m3u(['ESPN']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list', epgUrl: 'a');
    await db.update(db.playlists)
        .write(PlaylistsCompanion(epgUpdatedAt: Value(DateTime(2026))));

    await manager.updatePlaylist(playlistId: playlist.id, epgUrl: 'a');
    expect((await db.select(db.playlists).getSingle()).epgUpdatedAt, isNotNull);
    await manager.updatePlaylist(playlistId: playlist.id, epgUrl: 'b');
    expect((await db.select(db.playlists).getSingle()).epgUpdatedAt, isNull);
  });

  test('the selected channel follows a change of its address', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(currentChannelProvider, (_, _) {});
    pages['list'] = m3u(['ESPN', 'FS1']);
    final playlist =
        await manager.addM3uPlaylist(name: 'P', url: '$base/list');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    container.read(currentChannelProvider.notifier).select(
        (await channels()).first);

    pages['list'] = m3u(['ESPN', 'FS1']).replaceAll('/live/', '/new-token/');
    await manager.refreshPlaylist(playlist.id);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(container.read(currentChannelProvider)!.streamUrl,
        'http://h/new-token/ESPN.ts');
  });

  test('two refreshes of a playlist at once are one', () async {
    pages['a'] = m3u(['ESPN']);
    pages['b'] = m3u(['FS1']);
    final a = await manager.addM3uPlaylist(name: 'A', url: '$base/a');
    final b = await manager.addM3uPlaylist(name: 'B', url: '$base/b');

    requests = 0;
    await Future.wait([
      manager.refreshPlaylist(a.id),
      manager.refreshPlaylist(b.id),
      manager.refreshPlaylist(a.id),
    ]);
    expect(requests, 2);

    // Later it is a new one, also after a failure that both have heard of.
    pages.remove('a');
    final failed = [for (var i = 0; i < 2; i++) manager.refreshPlaylist(a.id)];
    for (final refresh in failed) {
      await expectLater(refresh, throwsException);
    }
    pages['a'] = m3u(['ESPN', 'ESPN 2']);
    await manager.refreshPlaylist(a.id);
    expect(await channels(), hasLength(3));
  });

  test('a refresh does not wait for the old address after it was changed',
      () async {
    pages['old'] = m3u(['Old']);
    final playlist = await manager.addM3uPlaylist(name: 'P', url: '$base/old');
    pages['new'] = m3u(['New']);

    final outdated = manager.refreshPlaylist(playlist.id);
    // Whichever is faster: the old list must not win.
    final failure = expectLater(outdated, throwsA(isA<PlaylistParseException>()));
    await manager.updatePlaylist(playlistId: playlist.id, url: '$base/new');
    await manager.refreshPlaylist(playlist.id);
    await failure;
    expect([for (final c in await channels()) c.name], ['New']);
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
      for (final status in ['Expired', 'Banned', 'Disabled']) {
        pages['get_user_info'] =
            '{"user_info":{"auth":1,"status":"$status","username":"u"}}';
        await expectLater(client().authenticate(), throwsA(isA<ApiException>()),
            reason: status);
      }
      for (final auth in ['"auth":1,', '"auth":"1",', '"auth":true,', '']) {
        pages['get_user_info'] =
            '{"user_info":{$auth"status":"Active","username":5,"exp_date":17}}';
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
