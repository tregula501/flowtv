import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flowtv/core/errors/exceptions.dart';
import 'package:flowtv/core/errors/playlist_problem.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/datasources/remote/xtream_api_client.dart';
import 'package:flowtv/presentation/providers/event_list_updater.dart';
import 'package:flowtv/presentation/providers/playlist_problem_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

const _list = '#EXTM3U\n#EXTINF:-1,ESPN\nhttp://h/live/1.ts\n';
const _loginPage = '<!DOCTYPE html><html><body>Log in</body></html>';

/// Runs the real download against a local server.
void main() {
  late AppDatabase db;
  late HttpServer server;
  late ProviderContainer container;
  late PlaylistManager manager;
  late String base;
  late List<PlaylistNotice> notices;

  /// What the server says, by the first part of the path.
  late Map<String, (int status, String body)> answers;

  /// How often each of them was asked for.
  late Map<String, int> requests;

  /// The address that does not answer while this is not completed.
  late Completer<void> hanging;

  setUp(() async {
    db = useTestDatabase();
    answers = {};
    requests = {};
    hanging = Completer();
    addTearDown(() => hanging.isCompleted ? null : hanging.complete());
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.pathSegments.first;
      requests[path] = (requests[path] ?? 0) + 1;
      if (path == 'hangs') await hanging.future;
      final (status, body) = answers[path] ?? (404, 'Not found');
      request.response
        ..statusCode = status
        ..headers.contentType =
            body.startsWith('<') ? ContentType.html : ContentType.json
        ..add(utf8.encode(body))
        ..close();
    });
    addTearDown(() => server.close(force: true));
    base = 'http://127.0.0.1:${server.port}';

    container = ProviderContainer();
    addTearDown(container.dispose);
    manager = container.read(playlistManagerProvider);
    notices = [];
    container.listen(playlistNoticeProvider, (_, notice) {
      notices.add(notice!);
    });
  });

  /// With an address on the server, or one of its own.
  Future<int> addPlaylist(String address, {bool isActive = true}) =>
      db.into(db.playlists).insert(PlaylistsCompanion.insert(
            name: address,
            url: address.contains('://') ? address : '$base/$address',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026),
            isActive: Value(isActive),
          ));

  Map<int, PlaylistProblem> problems() =>
      container.read(playlistProblemsProvider);

  test('says why a playlist cannot be loaded', () async {
    // Nobody is there any more.
    final gone = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final goneBase = 'http://127.0.0.1:${gone.port}';
    await gone.close(force: true);

    answers.addAll({
      'expired': (200, _loginPage),
      'forbidden': (403, 'No'),
      'own-number': (884, 'No'),
      'broken': (503, _loginPage),
      'busy': (429, 'No'),
      'empty': (200, '#EXTM3U\n'),
      'works': (200, _list),
    });
    final expected = {
      'expired': PlaylistProblem.noList,
      'forbidden': PlaylistProblem.noList,
      'own-number': PlaylistProblem.noList,
      'missing': PlaylistProblem.noList,
      'broken': PlaylistProblem.server,
      'busy': PlaylistProblem.server,
      'empty': PlaylistProblem.empty,
      '$goneBase/list': PlaylistProblem.noAnswer,
    };
    final ids = {
      for (final address in [...expected.keys, 'works'])
        await addPlaylist(address, isActive: false): address,
    };
    final works = await Future.wait(ids.keys.map(manager.refreshPlaylistNow));

    expect(
      {for (final (i, address) in ids.values.indexed) address: works[i]},
      {for (final address in expected.keys) address: false, 'works': true},
    );
    expect({for (final e in problems().entries) ids[e.key]: e.value}, expected);
    // The user has asked for each of them.
    expect(notices, hasLength(expected.length));
    expect(notices.every((notice) => notice.isAsked), isTrue);
  });

  test('the user hears of it once, or whenever they ask', () async {
    answers['list'] = (200, _loginPage);
    final id = await addPlaylist('list');

    await manager.refreshAllPlaylistsIfStale(24);
    expect(notices.single.playlistId, id);
    expect(notices.single.problem, PlaylistProblem.noList);
    expect(notices.single.isAsked, isFalse);

    await manager.refreshAllPlaylistsIfStale(24);
    expect(notices, hasLength(1));

    expect(await manager.refreshPlaylistNow(id), isFalse);
    expect(notices, hasLength(2));
    expect(notices.last.isAsked, isTrue);

    answers['list'] = (200, _list);
    expect(await manager.refreshPlaylistNow(id), isTrue);
    expect(problems(), isEmpty);
    expect(notices, hasLength(2));

    // It worked in between, so this is news again.
    answers['list'] = (200, '#EXTM3U\n');
    await expectLater(manager.refreshPlaylist(id), throwsException);
    expect(notices, hasLength(3));
    expect(notices.last.problem, PlaylistProblem.empty);
  });

  test('of another playlist they hear when they change to it', () async {
    answers['old'] = (200, _loginPage);
    answers['new'] = (200, _list);
    final old = await addPlaylist('old', isActive: false);
    final current = await addPlaylist('new');

    await manager.refreshAllPlaylistsIfStale(24);
    expect(problems().keys, [old]);
    expect(notices, isEmpty);

    await manager.setActivePlaylist(old);
    expect(notices.single.playlistId, old);
    await manager.setActivePlaylist(current);
    expect(notices, hasLength(1));
  });

  test('a new address starts afresh', () async {
    answers['old'] = (200, _loginPage);
    answers['new'] = (200, _list);
    final id = await addPlaylist('old');
    await manager.refreshPlaylistNow(id);
    expect(problems(), isNotEmpty);

    await manager.updatePlaylist(playlistId: id, name: 'Name');
    expect(problems(), isNotEmpty);
    await manager.updatePlaylist(playlistId: id, url: '$base/new');
    expect(problems(), isEmpty);
    expect(await manager.refreshPlaylistNow(id), isTrue);
    expect(await db.select(db.channels).get(), hasLength(1));
  });

  test('what the old address said does not count after a change', () async {
    answers['old'] = (200, _loginPage);
    answers['new'] = (200, _list);
    final id = await addPlaylist('old');
    final outdated = manager.refreshPlaylist(id);
    final failure = expectLater(outdated, throwsException);
    await manager.updatePlaylist(playlistId: id, url: '$base/new');
    expect(await manager.refreshPlaylistNow(id), isTrue);
    await failure;
    expect(problems(), isEmpty);
    expect(notices, isEmpty);
  });

  test('nobody waits for an address that was changed', () async {
    answers['new'] = (200, _list);
    final id = await addPlaylist('hangs');
    final waiting = manager.refreshPlaylistNow(id);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(requests, {'hangs': 1});

    await manager.updatePlaylist(playlistId: id, url: '$base/typo');
    expect(await waiting, isFalse);
    expect(notices, isEmpty);
    expect(await manager.refreshPlaylistNow(id), isFalse);
    final count = notices.length;
    expect(count, isNot(0));

    // Now the old one fails as well, and that is no news.
    hanging.complete();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(notices, hasLength(count));

    await manager.updatePlaylist(playlistId: id, url: '$base/new');
    expect(await manager.refreshPlaylistNow(id), isTrue);
    expect(problems(), isEmpty);
  });

  test('the button of Today asks the new address as well', () async {
    answers['new'] = (200, _list);
    final id = await addPlaylist('hangs');
    final updater = container.read(eventListUpdaterProvider);
    for (final start in [manager.refreshPlaylistNow, (_) => updater.updateNow()]) {
      await manager.updatePlaylist(playlistId: id, url: '$base/hangs');
      requests.clear();
      final first = start(id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final second = updater.updateNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(requests, {'hangs': 1});

      await manager.updatePlaylist(playlistId: id, url: '$base/new');
      await Future.wait([first, second]);
      expect(await updater.updateNow(), isTrue);
      expect(requests['new'], isNotNull);
      expect(problems(), isEmpty);
      expect(notices, isEmpty);
    }
  });

  test('another playlist takes the place of the active one', () async {
    Future<List<int>> active() async => [
          for (final playlist in await db.select(db.playlists).get())
            if (playlist.isActive) playlist.id,
        ];
    Future<void> delete(int id) async {
      try {
        await manager.deletePlaylist(id);
      } catch (_) {
        // Stored logins cannot be reached in tests. The rows go first.
      }
    }

    final first = await addPlaylist('first', isActive: false);
    final expired = await addPlaylist('expired');
    final second = await addPlaylist('second', isActive: false);
    final newest = await addPlaylist('newest', isActive: false);

    await delete(second);
    expect(await active(), [expired]);
    await delete(expired);
    expect(await active(), [newest]);
    await delete(newest);
    expect(await active(), [first]);
    await delete(first);
    expect(await active(), isEmpty);
  });

  test('nothing is said about a playlist that was deleted', () async {
    answers['list'] = (200, _loginPage);
    final id = await addPlaylist('list');
    await manager.refreshPlaylistNow(id);
    notices.clear();
    try {
      await manager.deletePlaylist(id);
    } catch (_) {
      // Stored logins cannot be reached in tests. The rows go first.
    }
    expect(problems(), isEmpty);

    final other = await addPlaylist('list');
    final refresh = manager.refreshPlaylist(other);
    final failure = expectLater(refresh, throwsException);
    await (db.delete(db.playlists)..where((t) => t.id.equals(other))).go();
    await failure;
    expect(problems(), isEmpty);
    expect(notices, isEmpty);
  });

  test('tells a wrong login of an Xtream account from a wrong address',
      () async {
    Future<PlaylistProblem> ask() async {
      final client =
          XtreamApiClient(serverUrl: base, username: 'u', password: 'p');
      try {
        await client.authenticate();
        fail('That should not have worked');
      } on Exception catch (e) {
        return PlaylistProblem.of(e);
      } finally {
        client.close();
      }
    }

    // The path of the API.
    void answer(int status, String body) =>
        answers['player_api.php'] = (status, body);

    answer(200, '{"user_info":{"auth":0}}');
    expect(await ask(), PlaylistProblem.login);
    answer(403, '{}');
    expect(await ask(), PlaylistProblem.login);
    answer(200, '{"something":"else"}');
    expect(await ask(), PlaylistProblem.noList);
    answer(200, _loginPage);
    expect(await ask(), PlaylistProblem.noList);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('knows nothing about other errors', () {
    expect(PlaylistProblem.of(StateError('no')), PlaylistProblem.other);
    expect(PlaylistProblem.of(Exception('no')), PlaylistProblem.other);
  });

  test('tells problems of the app from those of the provider', () {
    expect(PlaylistProblem.of(const PlaylistTooLargeException('')),
        PlaylistProblem.tooLarge);
    expect(PlaylistProblem.of(const MissingLoginException('')),
        PlaylistProblem.noLogin);
  });
}
