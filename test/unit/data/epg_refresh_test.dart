import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/repositories/epg_repository.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

class _FakeRepository extends EpgRepository {
  final fetched = <String>[];
  Object? error;

  /// While set, downloads do not finish.
  Completer<void>? hold;

  @override
  Future<EpgImport> fetchAndStoreEpg(String url,
      {ProgressCallback? onProgress}) async {
    fetched.add(url);
    await hold?.future;
    if (error case final error?) throw error;
    return (programs: 1, epgIds: await getListedEpgIds());
  }
}

void main() {
  late AppDatabase db;

  Future<int> addPlaylist(
    String name, {
    bool active = true,
    DateTime? epgUpdatedAt,
    int channelCount = 1,
  }) =>
      db.into(db.playlists).insert(PlaylistsCompanion.insert(
            name: name,
            url: 'http://example.test/$name',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026),
            isActive: Value(active),
            epgUrl: Value('http://example.test/$name.xml'),
            epgUpdatedAt: Value(epgUpdatedAt),
            channelCount: Value(channelCount),
          ));

  Future<void> saveInterval(int hours) => db
      .update(db.appSettingsTable)
      .write(AppSettingsTableCompanion(epgRefreshHours: Value(hours)));

  setUp(() => db = useTestDatabase());

  group('auto refresh', () {
    late _FakeRepository repository;
    late ProviderContainer container;

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    /// What happens at app start.
    Future<void> launch() async {
      repository = _FakeRepository();
      container = ProviderContainer(
        overrides: [epgRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      container.listen(activePlaylistProvider, (_, _) {});
      await container.read(epgManagerProvider).startAutoRefresh();
      await settle();
    }

    DateTime ago(Duration d) => DateTime.now().subtract(d);

    test('fetches a guide that was never fetched, once', () async {
      await addPlaylist('a');
      await launch();
      expect(repository.fetched, ['http://example.test/a.xml']);
      expect(container.read(epgLastUpdateProvider), isNotNull);
    });

    test('does nothing when switched off', () async {
      await saveInterval(0);
      await addPlaylist('a');
      await launch();
      expect(repository.fetched, isEmpty);
    });

    test('honors the saved interval at launch', () async {
      await addPlaylist('a', epgUpdatedAt: ago(const Duration(hours: 4)));
      await launch();
      expect(repository.fetched, isEmpty, reason: 'the default is 6 hours');

      await saveInterval(3);
      await launch();
      expect(repository.fetched, hasLength(1));

      await db.update(db.playlists).write(PlaylistsCompanion(
          epgUpdatedAt: Value(ago(const Duration(hours: 20)))));
      await saveInterval(24);
      await launch();
      expect(repository.fetched, isEmpty);
    });

    test('fetches when another playlist becomes active', () async {
      await addPlaylist('a', epgUpdatedAt: DateTime.now());
      final b = await addPlaylist('b', active: false);
      await launch();
      expect(repository.fetched, isEmpty);

      await container.read(playlistManagerProvider).setActivePlaylist(b);
      await settle();
      expect(repository.fetched, ['http://example.test/b.xml']);
    });

    test('a failed download is not recorded as an update', () async {
      await addPlaylist('a');
      await launch();
      repository.error = const SocketException('down');
      await db.update(db.playlists)
          .write(const PlaylistsCompanion(epgUpdatedAt: Value(null)));
      await expectLater(container.read(epgManagerProvider).fetchEpg(),
          throwsA(isA<SocketException>()));
      await settle();
      expect(container.read(epgLastUpdateProvider), isNull);
    });

    test('waits until the playlist has channels', () async {
      await addPlaylist('a', channelCount: 0);
      await launch();
      expect(repository.fetched, isEmpty);

      await db.update(db.playlists)
          .write(const PlaylistsCompanion(channelCount: Value(5)));
      await settle();
      expect(repository.fetched, hasLength(1));
    });

    test('fetches from a changed address at once, also during a download',
        () async {
      final id = await addPlaylist('a');
      repository = _FakeRepository();
      await launch();
      expect(repository.fetched, ['http://example.test/a.xml']);

      final manager = container.read(playlistManagerProvider);
      await manager.updatePlaylist(playlistId: id, epgUrl: 'http://new/1.xml');
      await settle();
      expect(repository.fetched.last, 'http://new/1.xml');

      final hold = repository.hold = Completer<void>();
      await manager.updatePlaylist(playlistId: id, epgUrl: 'http://new/2.xml');
      await settle();
      await manager.updatePlaylist(playlistId: id, epgUrl: 'http://new/3.xml');
      await settle();
      repository.hold = null;
      hold.complete();
      await settle();
      expect(repository.fetched.last, 'http://new/3.xml');
      expect(container.read(epgLastUpdateProvider), isNotNull);
    });

    test('switching playlist during a download fetches the other one too',
        () async {
      for (final failing in [false, true]) {
        await db.delete(db.playlists).go();
        await addPlaylist('a', epgUpdatedAt: DateTime.now());
        final b = await addPlaylist('b', active: false);
        await launch();
        final hold = repository.hold = Completer<void>();
        if (failing) repository.error = const SocketException('down');
        unawaited(container
            .read(epgManagerProvider)
            .fetchEpg()
            .catchError((Object _) {}));
        await settle();

        await container.read(playlistManagerProvider).setActivePlaylist(b);
        await settle();
        repository.hold = null;
        hold.complete();
        await Future<void>.delayed(Duration.zero);
        repository.error = null;
        await settle();
        expect(repository.fetched,
            ['http://example.test/a.xml', 'http://example.test/b.xml'],
            reason: 'failing: $failing');
        container.dispose();
      }
    });

    test('a manual refresh of another playlist does not join the wrong one',
        () async {
      await addPlaylist('a', epgUpdatedAt: DateTime.now());
      final b =
          await addPlaylist('b', active: false, epgUpdatedAt: DateTime.now());
      await launch();
      final hold = repository.hold = Completer<void>();
      final manager = container.read(epgManagerProvider);
      unawaited(manager.fetchEpg());
      await container.read(playlistManagerProvider).setActivePlaylist(b);
      await settle();
      final second = manager.fetchEpg();
      repository.hold = null;
      hold.complete();
      await second;
      expect(repository.fetched.last, 'http://example.test/b.xml');
    });

    test('the guide on the screen is read again at once', () async {
      await addPlaylist('a', epgUpdatedAt: DateTime.now());
      await launch();
      final before = container.read(guideChangesProvider);
      // Not after the time that has to pass when it changes by itself.
      await container.read(epgManagerProvider).fetchEpg();
      expect(container.read(guideChangesProvider), before + 1);

      repository.error = const SocketException('down');
      await expectLater(container.read(epgManagerProvider).fetchEpg(),
          throwsA(isA<SocketException>()));
      expect(container.read(guideChangesProvider), before + 1);
    });

    test('two requests share one download', () async {
      await addPlaylist('a', epgUpdatedAt: DateTime.now());
      await launch();
      final manager = container.read(epgManagerProvider);
      await Future.wait([manager.fetchEpg(), manager.fetchEpg()]);
      expect(repository.fetched, hasLength(1));
    });
  });

  /// Download a guide with these [programmes] and store it.
  Future<EpgImport> import(List<String> programmes) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    final temp = await Directory.systemTemp.createTemp('epg_store_test');
    addTearDown(() => temp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response
      ..add(utf8.encode('<tv>${programmes.join()}</tv>'))
      ..close());
    final result = await EpgRepository()
        .fetchAndStoreEpg('http://127.0.0.1:${server.port}/guide');
    expect(temp.listSync(), isEmpty, reason: 'the download must be deleted');
    return result;
  }

  /// On the first of January 2030, from and to an hour and a minute: "1030".
  String programme(String channel, String title, String from, String to) =>
      '<programme channel="$channel" start="20300101${from}00 +0000" '
      'stop="20300101${to}00 +0000"><title>$title</title></programme>';

  DateTime at(int hour, [int minute = 0]) =>
      DateTime.utc(2030, 1, 1, hour, minute).toLocal();

  test('stores only the guide of listed channels and drops the rest', () async {
    final playlistId = await addPlaylist('a');
    await db.into(db.channels).insert(ChannelsCompanion.insert(
        playlistId: playlistId,
        name: 'ESPN',
        streamUrl: 'http://h/1',
        epgId: const Value('espn')));
    // Left over from before the guide was filtered.
    await db.into(db.epgPrograms).insert(EpgProgramsCompanion.insert(
        channelId: 'old',
        title: 'Old',
        startTime: DateTime(2030),
        endTime: DateTime(2030, 1, 2)));

    final result = await import([
      programme('espn', 'Football', '1000', '1100'),
      programme('unknown', 'Nobody has this', '1000', '1100'),
    ]);

    expect(result.programs, 1);
    expect(result.epgIds, {'espn'});
    expect((await db.select(db.epgPrograms).get()).map((p) => p.title),
        ['Football']);
  });

  test('a program that has moved is not on twice', () async {
    final playlistId = await addPlaylist('a');
    for (final station in ['one', 'two']) {
      await db.into(db.channels).insert(ChannelsCompanion.insert(
          playlistId: playlistId,
          name: station,
          streamUrl: 'http://h/$station',
          epgId: Value(station)));
    }
    Future<List<String>> stored(String station) async => [
          for (final program in await (db.select(db.epgPrograms)
                ..where((t) => t.channelId.equals(station))
                ..orderBy([(t) => OrderingTerm.asc(t.startTime)]))
              .get())
            program.title,
        ];

    await import([
      programme('one', 'Earlier', '0800', '0900'),
      programme('one', 'Long show', '0900', '1100'),
      programme('one', 'Game', '1100', '1400'),
      programme('one', 'News', '1400', '1500'),
      programme('one', 'Late show', '1500', '1600'),
      programme('two', 'Game', '1100', '1400'),
    ]);
    final kept = await (db.select(db.epgPrograms)
          ..where((t) => t.title.equals('News')))
        .getSingle();

    // The game begins later, and the guide is shorter than the last one.
    await import([
      programme('one', 'Other show', '1000', '1110'),
      programme('one', 'Game', '1110', '1400'),
      programme('one', 'News at 2', '1400', '1500'),
      programme('one', 'Backwards', '1450', '1430'),
    ]);
    expect(await stored('one'),
        ['Earlier', 'Other show', 'Game', 'News at 2', 'Late show']);
    // It says nothing about this station.
    expect(await stored('two'), ['Game']);
    // The same row, or everything on the screen would be another program.
    final news = await (db.select(db.epgPrograms)
          ..where((t) => t.id.equals(kept.id)))
        .getSingle();
    expect(news.title, 'News at 2');
  });

  test('reads the programs between two times', () async {
    Future<void> add(String station, String title, DateTime from, DateTime to) =>
        db.into(db.epgPrograms).insert(EpgProgramsCompanion.insert(
            channelId: station, title: title, startTime: from, endTime: to));
    await add('two', 'Later', at(12), at(13));
    await add('two', 'First', at(11), at(12));
    await add('one', 'Until the start', at(9), at(10));
    await add('one', 'Before and after', at(9, 30), at(15));
    await add('one', 'From the end', at(13), at(14));
    await add('one', 'Backwards', at(12), at(11));
    await add('one', 'Nothing', at(12, 30), at(12, 30));

    final repository = EpgRepository();
    Map<String, List<String>> titles(Map<String, List<EpgProgram>> programs) =>
        programs.map((station, listed) =>
            MapEntry(station, [for (final program in listed) program.title]));
    expect(titles(await repository.getProgramsForTimeRange(at(10), at(13))), {
      'one': ['Before and after'],
      'two': ['First', 'Later'],
    });
    expect(
        titles(await repository.getProgramsForTimeRange(at(10), at(13),
            atLeast: const Duration(minutes: 61))),
        {
          'one': ['Before and after'],
        });

    final coverage = await repository.getCoverage(at(13));
    expect(coverage.keys, ['one']);
    expect(coverage['one']!.until, at(15));
    expect(
        (await repository.getCoverage(at(11, 30)))
            .map((station, guide) => MapEntry(station, guide.until)),
        {'one': at(15), 'two': at(13)});
    expect(await repository.getCoverage(at(20)), isEmpty);
  });
}
