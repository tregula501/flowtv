import 'dart:async';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:fake_async/fake_async.dart';
import 'package:flowtv/core/errors/playlist_problem.dart';
import 'package:flowtv/core/utils/time_zones.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/presentation/providers/connectivity_provider.dart';
import 'package:flowtv/presentation/providers/event_list_updater.dart';
import 'package:flowtv/presentation/providers/playlist_problem_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

class _Connectivity extends ConnectivityNotifier {
  _Connectivity(this.isOnline);

  final bool? isOnline;

  @override
  Stream<bool> build() =>
      isOnline == null ? const Stream.empty() : Stream.value(isOnline!);
}

/// Stores what a real download would, but takes it from nowhere.
class _FakeManager extends PlaylistManager {
  _FakeManager(this.ref, this.db) : super(ref);

  final Ref ref;
  final AppDatabase db;

  final downloads = <int>[];
  var running = 0;
  var mostAtOnce = 0;
  Object? error;

  /// While set, downloads do not finish.
  Completer<void>? hold;

  @override
  Future<void> refreshPlaylist(int playlistId,
      {PlaylistProgressCallback? onProgress}) async {
    downloads.add(playlistId);
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    final progress = ref.read(playlistProgressProvider.notifier)
      ..startLoading('Downloading playlist...');
    try {
      await hold?.future;
      if (error case final error?) throw error;
      await (db.update(db.playlists)..where((t) => t.id.equals(playlistId)))
          .write(PlaylistsCompanion(lastRefresh: Value(clock.now())));
    } finally {
      running--;
      progress.stopLoading();
    }
  }
}

DateTime _eastern(int day, int hour, [int minute = 0]) =>
    EventZone.eastern.at(2026, 12, day, hour, minute).toLocal();

void main() {
  group('a list is out of date', () {
    bool isStale(DateTime refreshedAt, DateTime now) =>
        EventListUpdater.isStale(refreshedAt, now);

    test('after six hours', () {
      expect(isStale(_eastern(26, 12), _eastern(26, 17, 59)), isFalse);
      expect(isStale(_eastern(26, 12), _eastern(26, 18)), isTrue);
      expect(isStale(_eastern(20, 12), _eastern(26, 12)), isTrue);
      expect(EventListUpdater.isStale(null, _eastern(26, 12)), isTrue);
    });

    test('when the day changes in New York, wherever the device is', () {
      expect(isStale(_eastern(26, 22), _eastern(26, 23, 59)), isFalse);
      expect(isStale(_eastern(26, 23, 59), _eastern(27, 0)), isTrue);
      expect(isStale(_eastern(27, 0), _eastern(27, 1)), isFalse);
      // Midnight in London is nothing special.
      expect(isStale(_eastern(26, 18, 50), _eastern(26, 19, 10)), isFalse);
      expect(isStale(_eastern(31, 23, 50), _eastern(32, 0, 5)), isTrue);
    });

    test('and once more when the night is over', () {
      expect(isStale(_eastern(27, 0, 5), _eastern(27, 3, 59)), isFalse);
      expect(isStale(_eastern(27, 0, 5), _eastern(27, 4)), isTrue);
      expect(isStale(_eastern(27, 4), _eastern(27, 9, 59)), isFalse);
    });

    test('if the clock of the device was wrong', () {
      expect(isStale(_eastern(28, 12), _eastern(26, 12)), isTrue);
    });
  });

  group('updating', () {
    late AppDatabase db;
    late _FakeManager manager;
    late ProviderContainer container;
    late EventListUpdater updater;

    /// Half past seven in the evening. Lists are from noon unless they say
    /// something else.
    final evening = _eastern(26, 19, 30);

    Future<int> addPlaylist(
      String name, {
      bool isActive = true,
      DateTime? refreshedAt,
      List<String> channels = const ['NFL 71: No Event Scheduled'],
    }) async {
      final id = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
            name: name,
            url: 'http://example.com/$name',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026),
            isActive: Value(isActive),
            lastRefresh: Value(refreshedAt ?? _eastern(26, 12)),
          ));
      for (final channel in channels) {
        await db.into(db.channels).insert(ChannelsCompanion.insert(
            playlistId: id, name: channel, streamUrl: 'http://example.com/1.ts'));
      }
      return id;
    }

    void open({bool? isOnline = true}) {
      container = ProviderContainer(overrides: [
        connectivityProvider.overrideWith(() => _Connectivity(isOnline)),
        playlistManagerProvider.overrideWith((ref) => _FakeManager(ref, db)),
      ]);
      addTearDown(container.dispose);
      // As the app does.
      container.listen(connectivityProvider, (_, _) {});
      container.listen(activePlaylistProvider, (_, _) {});
      manager = container.read(playlistManagerProvider) as _FakeManager;
      updater = container.read(eventListUpdaterProvider);
    }

    Future<void> updateIfStaleAt(DateTime time) =>
        withClock(Clock.fixed(time), updater.updateIfStale);

    setUp(() async {
      db = useTestDatabase();
      open();
      await Future<void>.delayed(Duration.zero);
    });

    test('happens once, and then not for a while', () async {
      final id = await addPlaylist('A');
      for (var i = 0; i < 4; i++) {
        await updateIfStaleAt(evening.add(Duration(minutes: 15 * i)));
      }
      expect(manager.downloads, [id]);
      await updateIfStaleAt(_eastern(27, 0, 5));
      expect(manager.downloads, [id, id]);
    });

    test('is not needed for a new list', () async {
      await addPlaylist('A', refreshedAt: _eastern(26, 18));
      await updateIfStaleAt(evening);
      expect(manager.downloads, isEmpty);
    });

    test('is tried again an hour after a failure', () async {
      await addPlaylist('A');
      manager.error = Exception('no');
      for (var minutes = 0; minutes < 60; minutes += 15) {
        await updateIfStaleAt(evening.add(Duration(minutes: minutes)));
      }
      expect(manager.downloads, hasLength(1));
      await updateIfStaleAt(evening.add(const Duration(minutes: 60)));
      expect(manager.downloads, hasLength(2));
    });

    test('of another playlist does not wait for that', () async {
      final a = await addPlaylist('A');
      final b = await addPlaylist('B', isActive: false);
      manager.error = Exception('no');
      await updateIfStaleAt(evening);
      await manager.setActivePlaylist(b);
      await updateIfStaleAt(evening);
      expect(manager.downloads, [a, b]);
    });

    test('does not happen without a network', () async {
      await addPlaylist('A');
      for (final isOnline in [false, null]) {
        container.dispose();
        open(isOnline: isOnline);
        await Future<void>.delayed(Duration.zero);
        await updateIfStaleAt(evening);
        expect(manager.downloads, isEmpty, reason: '$isOnline');
      }
    });

    test('does not happen if the user has turned it off', () async {
      final id = await addPlaylist('A');
      await db.update(db.appSettingsTable).write(
          const AppSettingsTableCompanion(
              refreshPlaylistsOnLaunch: Value(false)));
      await updateIfStaleAt(evening);
      expect(manager.downloads, isEmpty);
      // Asking for it is something else.
      expect(await updater.updateNow(), isTrue);
      expect(manager.downloads, [id]);
    });

    test('does not happen for lists without event channels', () async {
      await addPlaylist('A', channels: ['BBC 1', 'ESPN 2', 'Seinfeld 24/7']);
      await updateIfStaleAt(evening);
      await updateIfStaleAt(evening);
      expect(manager.downloads, isEmpty);
    });

    test('nor for numbered channels that have a TV guide', () async {
      await addPlaylist('A', channels: ['Sky Sports 01', 'TSN 05']);
      await db.update(db.channels)
          .write(const ChannelsCompanion(epgId: Value('a.tv')));
      await updateIfStaleAt(evening);
      expect(manager.downloads, isEmpty);
    });

    test('happens for a list with nothing but old games', () async {
      await addPlaylist('A',
          channels: ['BBC 1', 'NFL 01: Colts vs Texans (12.20 8:15PM ET)']);
      await updateIfStaleAt(evening);
      expect(manager.downloads, hasLength(1));
    });

    test('says whether it worked', () async {
      expect(await updater.updateNow(), isFalse); // no playlist
      await addPlaylist('A');
      expect(await updater.updateNow(), isTrue);
      manager.error = Exception('no');
      expect(await updater.updateNow(), isFalse);
    });

    test('tells the user if it did not, even if they know', () async {
      final id = await addPlaylist('A');
      container
          .read(playlistProblemsProvider.notifier)
          .set(id, PlaylistProblem.noAnswer);
      final notices = <PlaylistNotice?>[];
      container.listen(
          playlistNoticeProvider, (_, notice) => notices.add(notice));

      manager.error = Exception('no');
      await updateIfStaleAt(evening);
      expect(notices, isEmpty);
      for (var i = 1; i <= 2; i++) {
        await updater.updateNow();
        expect(notices, hasLength(i));
        expect(notices.last!.playlistId, id);
      }
    });

    test('joins a download that is under way', () async {
      await addPlaylist('A');
      final hold = manager.hold = Completer<void>();
      final results = [
        updater.updateNow(),
        updater.updateNow(),
        updateIfStaleAt(evening).then((_) => true),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      expect(await Future.wait(results), [true, true, true]);
      expect(manager.downloads, hasLength(1));
      // And the next one is a new one.
      expect(await updater.updateNow(), isTrue);
      expect(manager.downloads, hasLength(2));
    });

    test('waits for the refresh at launch, and is done with it', () async {
      final id = await addPlaylist('A');
      final hold = manager.hold = Completer<void>();
      final launch = manager.refreshPlaylist(id);
      await updateIfStaleAt(evening);
      final update = updater.updateNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      await launch;
      expect(await update, isTrue);
      expect(manager.downloads, hasLength(1));
    });

    test('does its own part if that failed', () async {
      final id = await addPlaylist('A');
      final hold = manager.hold = Completer<void>();
      manager.error = Exception('no');
      final launch = manager.refreshPlaylist(id).catchError((_) {});
      final update = updater.updateNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      await launch;
      manager
        ..hold = null
        ..error = null;
      expect(await update, isTrue);
      expect(manager.downloads, hasLength(2));
      expect(manager.mostAtOnce, 1);
    });

    test('knows at once that the list was refreshed at launch', () async {
      final id = await addPlaylist('A');
      await withClock(Clock.fixed(evening), () async {
        // The provider with the playlist hears of it only later.
        await manager.refreshPlaylist(id);
        await updater.updateIfStale();
      });
      expect(manager.downloads, hasLength(1));
    });

    test('is never done for two playlists at once', () async {
      final a = await addPlaylist('A');
      final b = await addPlaylist('B', isActive: false);
      final hold = manager.hold = Completer<void>();
      final first = updater.updateNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await manager.setActivePlaylist(b);
      final second = updater.updateNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(manager.downloads, [a]);
      hold.complete();
      expect(await Future.wait([first, second]), [true, true]);
      expect(manager.downloads, [a, b]);
      expect(manager.mostAtOnce, 1);
    });

    test('ends quietly when the app is closed', () async {
      await addPlaylist('A');
      final update = updateIfStaleAt(evening);
      container.dispose();
      await update;
      expect(manager.downloads, isEmpty);
    });
  });

  test('looks every 15 minutes until it is stopped', () {
    fakeAsync((async) {
      final container = ProviderContainer();
      final updater = container.read(eventListUpdaterProvider)
        ..start()
        ..start();
      expect(async.periodicTimerCount, 1);
      updater.stop();
      expect(async.periodicTimerCount, 0);
      updater.start();
      container.dispose();
      expect(async.periodicTimerCount, 0);
    });
  });
}
