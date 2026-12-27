import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:fake_async/fake_async.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/repositories/epg_repository.dart';
import 'package:flowtv/domain/entities/guide.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/guide_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';
import '../../helpers/today_fixtures.dart';

/// Moves on only when told to.
class _TestNow extends NowNotifier {
  _TestNow(this.now);

  DateTime now;

  @override
  DateTime build() => now;

  @override
  void update() => state = now;

  void moveTo(DateTime time) {
    now = time;
    update();
  }
}

/// Without a database to listen to.
class _Changes extends GuideChangesNotifier {
  @override
  int build() => 0;
}

/// Gives what the test puts in, when the test wants it.
class _FakeRepository extends EpgRepository {
  EpgCoverage coverage = const {};

  /// By the start of the piece. One that is missing never arrives.
  final pieces = <DateTime, FutureOr<List<EpgProgram>> Function()>{};
  final asked = <DateTime>[];

  @override
  Future<EpgCoverage> getCoverage(DateTime time) async => coverage;

  @override
  Future<Map<String, List<EpgProgram>>> getProgramsForTimeRange(
    DateTime from,
    DateTime to, {
    Duration atLeast = Duration.zero,
  }) async {
    asked.add(from);
    final piece = pieces[from];
    if (piece == null) return Completer<Map<String, List<EpgProgram>>>().future;
    final programs = <String, List<EpgProgram>>{};
    for (final program in await piece()) {
      programs.putIfAbsent(program.channelId, () => []).add(program);
    }
    return programs;
  }
}

typedef _Programs = AsyncValue<Map<String, List<GuideEntry>>>;

const _hour = Duration(hours: 1);
const _piece = Duration(hours: 6);

void main() {
  late _TestNow now;

  Future<void> waitUntil(bool Function() isDone) async {
    final watch = Stopwatch()..start();
    while (!isDone()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('nothing happened');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  setUp(() => now = _TestNow(testNow));

  EpgProgram program(
    String title,
    DateTime start,
    Duration length, {
    String station = 'arena',
    String? description,
    int? id,
  }) {
    final program = testProgram(station, title,
        start: start, end: start.add(length), description: description);
    return id == null ? program : program.copyWith(id: id);
  }

  List<String> titles(Iterable<GuideEntry>? entries) =>
      [for (final entry in entries ?? const <GuideEntry>[]) entry.title];

  group('with a database', () {
    late AppDatabase db;

    Future<int> addPlaylist(
      String name, {
      bool isActive = true,
      List<({String name, String? epgId, String? group})> channels = const [],
    }) async {
      final id = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
            name: name,
            url: 'http://example.com/$name',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026),
            isActive: Value(isActive),
          ));
      for (final (i, channel) in channels.indexed) {
        await db.into(db.channels).insert(ChannelsCompanion.insert(
              playlistId: id,
              name: channel.name,
              streamUrl: 'http://example.com/$name/$i.ts',
              epgId: Value(channel.epgId),
              group: Value(channel.group),
              sortOrder: Value(i),
            ));
      }
      return id;
    }

    ({String name, String? epgId, String? group}) channel(
      String name,
      String? epgId, [
      String? group,
    ]) =>
        (name: name, epgId: epgId, group: group);

    Future<void> addProgram(
      String station,
      String title,
      DateTime start, [
      Duration length = _hour,
    ]) =>
        db.into(db.epgPrograms).insert(EpgProgramsCompanion.insert(
              channelId: station,
              title: title,
              startTime: start,
              endTime: start.add(length),
            ));

    Future<Channel> channelCalled(String name) =>
        (db.select(db.channels)..where((t) => t.name.equals(name))).getSingle();

    ProviderContainer open() {
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith(() => now),
        sportEventsProvider.overrideWithValue(const AsyncData([])),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    List<AsyncValue<List<GuideStation>>> watchStations(
        ProviderContainer container) {
      final states = <AsyncValue<List<GuideStation>>>[];
      container.listen(guideStationsProvider, (_, state) => states.add(state),
          fireImmediately: true);
      return states;
    }

    List<_Programs> watchPrograms(
        ProviderContainer container, GuideWindow window) {
      final states = <_Programs>[];
      container.listen(guideProgramsProvider(window),
          (_, state) => states.add(state),
          fireImmediately: true);
      return states;
    }

    List<String> names(Iterable<GuideStation>? stations) =>
        [for (final station in stations ?? const <GuideStation>[]) station.name];

    setUp(() => db = useTestDatabase());

    test('has the stations with a program, in the order of the playlist',
        () async {
      await addPlaylist('A', channels: [
        channel('US: Arena 2', 'arena2', 'Sport'),
        channel('Without a guide', null),
        channel('Not in the guide', 'nothing'),
        channel('US: Arena 1', 'arena1', 'Sport'),
        channel('US Arena 2 (S)', 'arena2', 'More sport'),
        channel('Over', 'over'),
        channel('Nameless', 'nameless'),
        channel('Backwards', 'backwards'),
      ]);
      await db.into(db.channels).insert(ChannelsCompanion.insert(
          playlistId: 1,
          name: 'A film',
          streamUrl: 'http://example.com/film.mp4',
          epgId: const Value('arena1'),
          sortOrder: const Value(-1),
          isVod: const Value(true)));
      for (final station in ['arena1', 'arena2', 'nobody']) {
        await addProgram(station, 'News', testNow);
      }
      await addProgram('arena1', 'More', testNow.add(_hour * 30));
      await addProgram('over', 'News', testNow.subtract(_hour * 20));
      await addProgram('nameless', '  ', testNow);
      await addProgram('backwards', 'News', testNow.add(_hour), -_hour * 0.5);

      final container = open();
      final states = watchStations(container);
      await waitUntil(() => states.last.hasValue);
      // Straight from loading to the stations.
      expect(states, hasLength(2));
      expect(states.first.isLoading, isTrue);
      expect(names(states.last.value), ['Arena 2', 'Arena 1']);
      expect([for (final c in states.last.value!.first.channels) c.name],
          ['US: Arena 2', 'US Arena 2 (S)']);
      expect(states.last.value!.last.channels, hasLength(1));

      expect(container.read(guideFiltersProvider), [
        (key: null, count: 2),
        (key: 'Sport', count: 2),
        (key: 'More sport', count: 1),
      ]);
      expect(container.read(guideSpanProvider), (
        from: testNow.subtract(const Duration(minutes: 30)),
        to: testNow.add(_hour * 31),
      ));
    });

    test('shows a station once that has two ids', () async {
      await addPlaylist('A', channels: [
        channel('UK: ARENA RACING UHD', 'racing@one', 'UK'),
        channel('UK FHD  Arena Racing FHD', 'racing.uk', 'Racing'),
        // The same times, but another name, and the other way round.
        channel('Arena Golf', 'golf'),
        channel('Arena Racing HD', 'racing.nz'),
      ]);
      for (final station in ['racing@one', 'racing.uk', 'golf']) {
        await addProgram(station, 'A race', testNow);
        await addProgram(station, 'Another race', testNow.add(_hour));
      }
      await addProgram('racing.nz', 'A race', testNow, _hour * 2);

      final container = open();
      final states = watchStations(container);
      await waitUntil(() => states.last.hasValue);
      final stations = states.last.value!;
      expect(names(stations), ['ARENA RACING', 'Arena Golf', 'Arena Racing']);
      expect(stations.first.guideId, 'racing@one');
      expect(stations.first.channels, hasLength(2));
      container.read(guideFilterProvider.notifier).select('Racing');
      expect(container.read(visibleStationsProvider), [stations.first]);
    });

    test('a guide that ended yesterday is none', () async {
      await addPlaylist('A', channels: [channel('Arena', 'arena')]);
      await addProgram('arena', 'News', testNow.subtract(_hour * 20));
      final container = open();
      final states = watchStations(container);
      await waitUntil(() => states.last.hasValue);
      expect(states.last.value, isEmpty);
      expect(container.read(guideFiltersProvider), isEmpty);
      expect(container.read(visibleStationsProvider), isEmpty);
      expect(container.read(guideEndProvider), isNull);
      final span = container.read(guideSpanProvider);
      expect(span.to.difference(span.from), _hour * 6);
    });

    test('a star on any channel of a station counts', () async {
      await addPlaylist('A', channels: [
        channel('Arena 1', 'arena1', 'One'),
        channel('Arena 2', 'arena2', 'Two'),
        channel('Arena 2 HD', 'arena2', 'Two'),
        channel('Arena 2 4K', 'arena2', 'Two'),
        channel('Not in the guide', null),
      ]);
      await addProgram('arena1', 'News', testNow);
      await addProgram('arena2', 'News', testNow);
      final container = open();
      final states = watchStations(container);
      final visible = <List<GuideStation>>[];
      container.listen(
          visibleStationsProvider, (_, stations) => visible.add(stations));
      final manager = container.read(channelManagerProvider);
      await waitUntil(() => states.last.hasValue);
      String best() => states.last.value!
          .firstWhere((station) => station.guideId == 'arena2')
          .channel
          .name;
      expect(best(), 'Arena 2');

      // The one that was watched last works.
      Future<void> watch(String name, int hour) async =>
          (db.update(db.channels)..where((t) => t.name.equals(name))).write(
              ChannelsCompanion(lastWatched: Value(DateTime(2026, 12, 25, hour))));
      await watch('Arena 2 HD', 18);
      await watch('Arena 2 4K', 20);
      await waitUntil(() => best() == 'Arena 2 4K');
      await watch('Arena 2', 19);
      await settle();
      expect(best(), 'Arena 2 4K');
      expect(names(states.last.value), ['Arena 1', 'Arena 2']);

      // But the user has chosen this one.
      final starred = await channelCalled('Arena 2 HD');
      await manager.toggleFavorite(starred.id);
      await waitUntil(() => best() == 'Arena 2 HD');
      expect(names(states.last.value), ['Arena 2', 'Arena 1']);
      expect(container.read(guideFiltersProvider).take(2),
          [(key: null, count: 2), (key: favoritesFilterKey, count: 1)]);
      container.read(guideFilterProvider.notifier).select(favoritesFilterKey);
      expect(names(container.read(visibleStationsProvider)), ['Arena 2']);

      // Nobody has to draw the guide again for this one.
      states.clear();
      final other = await channelCalled('Not in the guide');
      await manager.toggleFavorite(other.id);
      await waitUntil(
          () => container.read(favoriteChannelsProvider).length == 2);
      await settle();
      expect(states, isEmpty);

      // Without a favorite in the guide there would be nothing left.
      visible.clear();
      await manager.toggleFavorite(starred.id);
      await waitUntil(() => container.read(guideFilterProvider) == null);
      await settle();
      expect(visible.map(names), [
        ['Arena 1', 'Arena 2'],
      ]);
      expect(names(container.read(visibleStationsProvider)),
          ['Arena 1', 'Arena 2']);
    });

    test('another playlist has other stations', () async {
      await addPlaylist('A', channels: [
        channel('Arena 1', 'arena1', 'Sport'),
        channel('Arena 2', 'arena2', 'News'),
      ]);
      final b = await addPlaylist('B', isActive: false, channels: [
        channel('Arena 3', 'arena3', 'Sport'),
        channel('Arena 1', 'arena1', 'Other'),
      ]);
      for (final station in ['arena1', 'arena2', 'arena3']) {
        await addProgram(station, 'News', testNow);
      }
      final container = open();
      final states = watchStations(container);
      container.listen(guideFilterProvider, (_, _) {});
      await waitUntil(() => states.last.hasValue);

      Future<void> switchTo(int playlist) async {
        states.clear();
        await container
            .read(playlistManagerProvider)
            .setActivePlaylist(playlist);
        await waitUntil(() => states.isNotEmpty && states.last.hasValue);
      }

      container.read(guideFilterProvider.notifier).select('Sport');
      await switchTo(b);
      // Pressing a station of the old playlist would start the wrong channel.
      expect(states.first.isLoading, isTrue);
      expect(states.first.hasValue, isFalse);
      expect(states, hasLength(2));
      expect(names(states.last.value), ['Arena 3', 'Arena 1']);
      expect(container.read(guideFilterProvider), 'Sport');

      container.read(guideFilterProvider.notifier).select('Other');
      await switchTo(1);
      expect(names(container.read(visibleStationsProvider)),
          ['Arena 1', 'Arena 2']);
      expect(container.read(guideFilterProvider), isNull);
    });

    test('goes as far as the guide of the active playlist', () async {
      await addPlaylist('A', channels: [
        channel('Arena 1', 'arena1'),
        channel('Arena 2', 'arena2'),
      ]);
      final b = await addPlaylist('B', isActive: false, channels: [
        channel('Arena 3', 'arena3'),
      ]);
      await addProgram('arena1', 'News', testNow.add(_hour * 24));
      await addProgram('arena2', 'News', testNow);
      await addProgram('arena3', 'News', testNow.add(_hour * 24 * 6));
      final container = open();
      final states = watchStations(container);
      container.listen(guideSpanProvider, (_, _) {});
      await waitUntil(() => states.last.hasValue);
      expect(container.read(guideSpanProvider).to, testNow.add(_hour * 25));

      await container.read(playlistManagerProvider).setActivePlaylist(b);
      await waitUntil(() => names(states.last.value).contains('Arena 3'));
      expect(container.read(guideSpanProvider).to,
          testNow.add(_hour * (24 * 6 + 1)));
    });

    test('a download does not empty the guide', () async {
      await addPlaylist('A', channels: [
        channel('Arena 1', 'arena1'),
        channel('Arena 2', 'arena2'),
      ]);
      await addProgram('arena1', 'News', testNow);
      final container = open();
      final stations = watchStations(container);
      final programs = watchPrograms(container, guideWindow(testNow, testNow));
      await waitUntil(() => stations.last.hasValue && programs.last.hasValue);
      expect(titles(programs.last.value!['arena1']), ['News']);
      expect(programs.last.value!['arena2'], isNull);

      stations.clear();
      programs.clear();
      // In several portions, the first one with nothing new.
      await db
          .update(db.epgPrograms)
          .write(const EpgProgramsCompanion(title: Value('News at 8')));
      await addProgram('arena2', 'A game', testNow);
      container.read(guideChangesProvider.notifier).reload();
      await waitUntil(() => stations.isNotEmpty && programs.isNotEmpty);
      await settle();
      expect(names(stations.single.value), ['Arena 1', 'Arena 2']);
      expect(stations.single.isLoading, isFalse);
      expect(programs.single.hasValue, isTrue);
      expect(titles(programs.last.value!['arena1']), ['News at 8']);
      expect(titles(programs.last.value!['arena2']), ['A game']);

      // The same guide once more.
      stations.clear();
      container.read(guideChangesProvider.notifier).reload();
      await settle();
      expect(stations, isEmpty);
    });

    test('is loading, not empty, when the first download is read', () async {
      await addPlaylist('A', channels: [channel('Arena', 'arena')]);
      final container = open();
      final states = watchStations(container);
      await waitUntil(() => states.last.hasValue);
      expect(states.last.value, isEmpty);
      states.clear();
      await addProgram('arena', 'News', testNow);
      container.read(guideChangesProvider.notifier).reload();
      await waitUntil(() => states.isNotEmpty && states.last.hasValue);
      expect(states.first.isLoading, isTrue);
      expect(names(states.last.value), ['Arena']);
      expect(states, hasLength(2));
    });

    test('notices a change of the guide by itself', () async {
      await addPlaylist('A', channels: [channel('Arena', 'arena')]);
      final container = open();
      final states = watchStations(container);
      await waitUntil(() => states.last.hasValue);
      await addProgram('arena', 'News', testNow);
      await waitUntil(() => names(states.last.value).isNotEmpty);
    });

    test('follows the clock', () async {
      await addPlaylist('A', channels: [channel('Arena', 'arena')]);
      await addProgram('arena', 'News', testNow, _hour * 4);
      final container = open();
      final states = watchStations(container);
      var changes = 0;
      container
        ..listen(guideSpanProvider, (_, _) => changes++)
        ..listen(visibleStationsProvider, (_, _) => changes++);
      await waitUntil(() => states.last.hasValue);
      final programs = watchPrograms(container, guideWindow(testNow, testNow));
      await waitUntil(() => programs.last.hasValue);
      changes = 0;
      programs.clear();
      states.clear();
      for (var minute = 1; minute < 30; minute++) {
        now.moveTo(testNow.add(Duration(minutes: minute)));
        await container.pump();
      }
      expect(changes, 0);
      now.moveTo(testNow.add(const Duration(minutes: 30)));
      expect(container.read(guideSpanProvider).from, testNow);
      now.moveTo(testNow.add(_hour));
      await container.pump();
      await settle();
      expect(changes, 2);
      expect(states, isEmpty);
      expect(programs, isEmpty);

      now.moveTo(testNow.add(_hour * 4));
      await waitUntil(() => states.isNotEmpty);
      expect(states.last.value, isEmpty);
    });

    test('says so when it cannot be read, and can try again', () async {
      await addPlaylist('A', channels: [channel('Arena', 'arena')]);
      await db.customStatement('ALTER TABLE epg_programs RENAME TO away');
      final container = open();
      final states = watchStations(container);
      final programs = watchPrograms(container, guideWindow(testNow, testNow));
      await waitUntil(() => states.last.hasError && programs.last.hasError);
      expect(states.last.hasValue, isFalse);
      // It keeps trying, and that must not look like loading.
      final seen = states.length;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(states.skip(seen - 1).every((state) => state is AsyncError), isTrue);

      await db.customStatement('ALTER TABLE away RENAME TO epg_programs');
      await addProgram('arena', 'News', testNow);
      container.read(guideChangesProvider.notifier).reload();
      await waitUntil(() => states.last.hasValue && programs.last.hasValue);
      expect(names(states.last.value), ['Arena']);
      expect(titles(programs.last.value!['arena']), ['News']);
    });

    test('programs at the edge of a piece, and longer than one', () async {
      final window = guideWindow(testNow, testNow);
      final (:from, :to) = window;
      expect(to.difference(from), _piece);
      await addProgram('arena', 'Before', from.subtract(_hour));
      await addProgram('arena', 'Night', from, _piece * 2 + _hour);
      await addProgram('arena', 'Morning', from.add(_piece * 2 + _hour),
          _piece - _hour);
      await addProgram('arena', 'After', from.add(_piece * 3));
      final container = open();

      Future<List<String>> shown(DateTime from, DateTime to) async {
        final states = watchPrograms(container, (from: from, to: to));
        await waitUntil(() => states.last.hasValue);
        await settle();
        return titles(states.last.value!['arena']);
      }

      expect(await shown(from, to), ['Night']);
      expect(await shown(from.subtract(_piece), from), ['Before']);
      expect(await shown(to, to.add(_piece)), ['Night']);
      expect(await shown(from.add(_piece * 2), from.add(_piece * 3)),
          ['Night', 'Morning']);
      expect(await shown(from.subtract(_piece), from.add(_piece * 4)),
          ['Before', 'Night', 'Morning', 'After']);
    });
  });

  group('with pieces that arrive when they want', () {
    late _FakeRepository repository;
    final first = guideWindow(testNow, testNow).from;
    final window = (from: first, to: first.add(_piece * 3));

    ProviderContainer open({List<SportEvent> events = const []}) {
      final container = ProviderContainer(
        // So that a failure stays one.
        retry: (_, _) => null,
        overrides: [
          nowProvider.overrideWith(() => now),
          guideChangesProvider.overrideWith(_Changes.new),
          epgRepositoryProvider.overrideWithValue(repository),
          sportEventsProvider.overrideWithValue(AsyncData(events)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    setUp(() => repository = _FakeRepository());

    test('they are in the right order, and nothing is in there twice', () async {
      final arrivals = [
        for (var i = 0; i < 3; i++) Completer<List<EpgProgram>>(),
      ];
      for (final (i, arrival) in arrivals.indexed) {
        repository.pieces[first.add(_piece * i)] = () => arrival.future;
      }
      final container = open();
      _Programs state() => container.read(guideProgramsProvider(window));
      container.listen(guideProgramsProvider(window), (_, _) {});
      expect(state().isLoading, isTrue);

      final allDay = program('All day', first, _piece * 3, id: 1);
      final short = program('Short', first.add(_hour * 4), _hour, id: 2);
      final last = program('Last', first.add(_hour * 14), _hour, id: 3);
      arrivals[2].complete([allDay, last]);
      await waitUntil(() => state().hasValue);
      expect(titles(state().value!['arena']), ['All day', 'Last']);

      // The last one before the edge is not the one that goes on beyond it.
      arrivals[0].complete([allDay, short]);
      await waitUntil(() => state().value!['arena']!.length > 2);
      expect(titles(state().value!['arena']), ['All day', 'Short', 'Last']);

      // Stored anew in between, so it has another id.
      arrivals[1].complete([allDay.copyWith(id: 99)]);
      await settle();
      expect(titles(state().value!['arena']), ['All day', 'Short', 'Last']);
    });

    test('one that fails does not take the others with it', () async {
      repository.pieces[first] = () => throw Exception('no');
      final container = open();
      final states = <_Programs>[];
      container.listen(guideProgramsProvider(window),
          (_, state) => states.add(state),
          fireImmediately: true);
      await settle();
      // The others are still on their way.
      expect(states.every((state) => state.isLoading && !state.hasError), isTrue);

      repository.pieces[first.add(_piece)] =
          () => [program('News', first.add(_piece), _hour)];
      container.read(guideChangesProvider.notifier).reload();
      await waitUntil(() => states.last.hasValue);
      expect(states.last.hasError, isFalse);
      expect(titles(states.last.value!['arena']), ['News']);

      for (var i = 0; i < 3; i++) {
        repository.pieces[first.add(_piece * i)] = () => throw Exception('no');
      }
      container.read(guideChangesProvider.notifier).reload();
      await settle();
      // What was there is better than nothing.
      expect(titles(states.last.value!['arena']), ['News']);
    });

    test('it is an error if all of them fail', () async {
      for (var i = 0; i < 3; i++) {
        repository.pieces[first.add(_piece * i)] = () => throw Exception('no');
      }
      final container = open();
      container.listen(guideProgramsProvider(window), (_, _) {});
      await waitUntil(
          () => container.read(guideProgramsProvider(window)).hasError);
    });

    test('a week does not stay in memory, but the last pieces do', () {
      fakeAsync((async) {
        for (var i = 0; i < 28; i++) {
          final start = first.add(_piece * i);
          repository.pieces[start] = () => [program('$i', start, _hour)];
        }
        final container = open();
        ProviderSubscription<_Programs>? shown;
        void show(int piece) {
          final start = first.add(_piece * piece);
          final next = container.listen(
              guideProgramsProvider((from: start, to: start.add(_piece * 2))),
              (_, _) {});
          shown?.close();
          shown = next;
          async.elapse(const Duration(seconds: 2));
          expect(next.read().value!['arena'], hasLength(2));
        }

        for (var i = 0; i < 20; i++) {
          show(i);
        }
        expect(repository.asked, hasLength(21), reason: 'each piece once');
        // Back to what was just there: at once, and without reading it again.
        repository.asked.clear();
        for (var i = 18; i > 14; i--) {
          show(i);
        }
        expect(repository.asked, isEmpty);
        // Far back, but not where the current time is.
        show(2);
        expect(repository.asked, hasLength(2));

        async.elapse(const Duration(minutes: 5));
        expect(repository.asked, hasLength(2), reason: 'still on the screen');
        expect(async.nonPeriodicTimerCount, 0);
        show(10);
        shown!.close();
        async.flushMicrotasks();
        expect(async.nonPeriodicTimerCount, greaterThan(0));
        container.dispose();
        expect(async.nonPeriodicTimerCount, 0);
        expect(async.periodicTimerCount, 0);
      });
    });

    test('what is on now and next stays, until it is over', () {
      fakeAsync((async) {
        for (var i = 0; i < 12; i++) {
          final start = first.add(_piece * i);
          repository.pieces[start] = () => [program('$i', start, _hour)];
        }
        final container = open();
        _Programs look(int from, int pieces) {
          final start = first.add(_piece * from);
          final shown = container.listen(
              guideProgramsProvider(
                  (from: start, to: start.add(_piece * pieces))),
              (_, _) {});
          final atOnce = shown.read();
          async.elapse(const Duration(seconds: 1));
          expect(shown.read().value!['arena'], hasLength(pieces));
          shown.close();
          return atOnce;
        }

        look(0, 3);
        async.elapse(const Duration(minutes: 5));
        expect(async.nonPeriodicTimerCount, 0);
        repository.asked.clear();
        // Shortly before the end of a piece, most of what can be seen is in the
        // next one.
        now.moveTo(first.add(_piece - const Duration(minutes: 5)));
        expect(titles(look(0, 2).value!['arena']), ['0', '1']);
        expect(repository.asked, isEmpty);
        look(0, 3);
        expect(repository.asked, [first.add(_piece * 2)]);

        // Two days later.
        now.moveTo(first.add(_piece * 8));
        look(8, 2);
        repository.asked.clear();
        look(8, 2);
        expect(repository.asked, isEmpty);
        look(0, 2);
        expect(repository.asked, [first, first.add(_piece)]);
        container.dispose();
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    for (final (guide, seconds) in [('open', 1), ('closed', 3)]) {
      test('one that failed while the guide was $guide does not stay', () {
        fakeAsync((async) {
          final container = open();
          _Programs look() {
            final shown = container.listen(
                guideProgramsProvider((from: first, to: first.add(_piece))),
                (_, _) {});
            async.elapse(const Duration(seconds: 2));
            final programs = shown.read();
            shown.close();
            async.elapse(const Duration(seconds: 2));
            return programs;
          }

          repository.pieces[first] = () => Future.delayed(
              Duration(seconds: seconds), () => throw Exception('no'));
          expect(look().hasError, guide == 'open');
          repository.pieces[first] = () => [program('News', first, _hour)];
          expect(titles(look().value?['arena']), ['News']);
          container.dispose();
          expect(async.nonPeriodicTimerCount, 0);
        });
      });
    }

    test('one that is out of sight is not read again after a download', () {
      fakeAsync((async) {
        repository.pieces[first] = () => [program('Old', first, _hour)];
        final container = open();
        final part = (from: first, to: first.add(_piece));
        container.listen(guideProgramsProvider(part), (_, _) {}).close();
        async.elapse(const Duration(seconds: 1));
        repository.asked.clear();
        repository.pieces[first] = () => [program('New', first, _hour)];
        container.read(guideChangesProvider.notifier).reload();
        async.elapse(const Duration(seconds: 1));
        expect(repository.asked, isEmpty);

        final shown = container.listen(guideProgramsProvider(part), (_, _) {});
        async.elapse(const Duration(seconds: 1));
        expect(titles(shown.read().value!['arena']), ['New']);
        container.dispose();
      });
    });

    test('knows which stations it has, and which it does not', () async {
      repository.pieces[first] = () => [
            program('News', first, _hour, station: 'a'),
            program('News', first, _hour, station: 'b'),
          ];
      final container = open();
      final part = (from: first, to: first.add(_piece));
      container.listen(guideProgramsProvider(part), (_, _) {});
      await waitUntil(
          () => container.read(guideProgramsProvider(part)).hasValue);
      final programs = container.read(guideProgramsProvider(part)).value!;
      expect(programs.keys, ['a', 'b']);
      expect(programs, hasLength(2));
      expect(programs['c'], isNull);
      // A row that is built again must not get another list.
      expect(programs['a'], same(programs['a']));
    });

    test('a game is on the program of the station that has it', () async {
      final game = testEvent('Chicago Bears', 'Green Bay Packers',
          start: first, firstChannel: 1);
      final event = SportEvent(
        id: game.id,
        league: game.league,
        teams: game.teams,
        title: game.title,
        start: game.start,
        end: game.end,
        feeds: [
          EventFeed(
              channel: listedChannel(20, 'Arena', epgId: 'arena'),
              label: 'Arena',
              isNetwork: true),
          EventFeed(
              channel: listedChannel(21, 'Arena HD', epgId: 'arena'),
              label: 'Arena HD',
              isNetwork: true),
          EventFeed(
              channel: listedChannel(22, 'NFL 01', epgId: 'slot'),
              label: 'NFL 01'),
        ],
      );
      const text = 'The Packers host the Bears.';
      repository.pieces[first] = () => [
            for (final station in ['arena', 'slot', 'other'])
              program('NFL Football', first, _hour * 3,
                  station: station, description: text),
          ];
      final container = open(events: [event]);
      final part = (from: first, to: first.add(_piece));
      container.listen(guideProgramsProvider(part), (_, _) {});
      await waitUntil(
          () => container.read(guideProgramsProvider(part)).hasValue);
      final programs = container.read(guideProgramsProvider(part)).value!;
      expect(programs['arena']!.single.event, event);
      expect(programs['slot']!.single.event, isNull);
      expect(programs['other']!.single.event, isNull);
    });
  });

  group('the programs of a station', () {
    DateTime at(int hour, [int minute = 0]) =>
        DateTime(2026, 12, 26, hour, minute);
    Duration minutes(int count) => Duration(minutes: count);

    SportEvent game(
      String away,
      String home,
      DateTime start, {
      League league = League.nfl,
    }) =>
        testEvent(away, home, league: league, start: start, firstChannel: 1);

    /// "20:00 Title" for each, with the game in brackets.
    List<String> shown(
      List<EpgProgram> programs, [
      List<SportEvent> events = const [],
    ]) =>
        [
          for (final entry in guideEntries(programs, events))
            [
              '${entry.start.hour}:${entry.start.minute.toString().padLeft(2, '0')}',
              '-${entry.end.hour}:${entry.end.minute.toString().padLeft(2, '0')}',
              ' ${entry.program.title}',
              if (entry.event case final event?) ' [${event.title}]',
            ].join(),
        ];

    test('do not overlap', () {
      expect(
          shown([
            program('Movie', at(21), _hour * 2),
            program('News', at(19), _hour * 2),
            program('Special', at(20, 10), minutes(20)),
            program('Late', at(22, 59), _hour),
          ]),
          [
            '19:00-20:10 News',
            '20:10-20:30 Special',
            '21:00-22:59 Movie',
            '22:59-23:59 Late',
          ]);
      // A gap stays a gap, and what fits exactly is left alone.
      final news = program('News', at(19), _hour);
      final more = program('More', at(20), _hour);
      final late = program('Late', at(22), _hour);
      final entries = guideEntries([news, more, late], const []);
      expect([for (final entry in entries) entry.program], [news, more, late]);
    });

    test('are left out if they say nothing', () {
      expect(
          shown([
            program('News', at(19), _hour * 2),
            program(' ', at(20), _hour),
            program('Backwards', at(20, 30), -_hour),
            program('Nothing', at(20, 40), Duration.zero),
          ]),
          ['19:00-21:00 News']);
      expect(guideEntries(const [], const []), isEmpty);
    });

    test('a game is not on the show before it', () {
      const teams = 'Bears and Packers';
      final bears = game('Chicago Bears', 'Green Bay Packers', at(20));
      expect(
          shown([
            program('NFL Countdown', at(18), minutes(165), description: teams),
            program('NFL Football', at(20, 45), _hour * 3, description: teams),
          ], [bears]),
          [
            '18:00-20:45 NFL Countdown',
            '20:45-23:45 NFL Football [Bears at Packers]',
          ]);
      // Closer, and long enough, but about something else.
      expect(
          shown([
            program('NFL Kickoff', at(19, 50), _hour),
            program('NFL Football', at(20, 20), _hour * 3, description: teams),
          ], [bears]),
          [
            '19:50-20:20 NFL Kickoff',
            '20:20-23:20 NFL Football [Bears at Packers]',
          ]);
      // About one of the teams.
      expect(
          shown([
            program('Bears Tonight', at(19, 55), minutes(55)),
            program('NFL Football', at(20, 50), _hour * 3, description: teams),
          ], [bears]),
          [
            '19:55-20:50 Bears Tonight',
            '20:50-23:50 NFL Football [Bears at Packers]',
          ]);
    });

    test('a game is on a program at its time', () {
      final bears = game('Chicago Bears', 'Green Bay Packers', at(20));
      for (final (start, length, isGame) in [
        (at(20), _hour * 3, true),
        (at(19), minutes(105), true),
        (at(19), minutes(104), false),
        (at(21), _hour * 2, true),
        (at(21, 1), _hour * 2, false),
        // The broadcast begins long before the game.
        (at(18), minutes(210), true),
        (at(18), minutes(209), false),
      ]) {
        final entries =
            guideEntries([program('Bears at Packers', start, length)], [bears]);
        expect(entries.single.event != null, isGame, reason: '$start $length');
      }
    });

    test('nor on one with only a part of it, or none', () {
      final bears = game('Chicago Bears', 'Green Bay Packers', at(20));
      for (final title in const [
        'Bears at Packers Highlights',
        'Bears at Packers Preview',
        'NFL Replay: Bears at Packers',
        'NFL Football',
        'Cowboys at Eagles',
      ]) {
        expect(guideEntries([program(title, at(20), _hour * 3)], [bears]).single
            .event, isNull, reason: title);
      }
      // Later, in the night.
      expect(
          shown([
            program('Bears at Packers', at(16), _hour * 3),
            program('Bears at Packers', at(20), _hour * 3),
            program('Bears at Packers', at(23), minutes(50)),
          ], [bears]),
          [
            '16:00-19:00 Bears at Packers',
            '20:00-23:00 Bears at Packers [Bears at Packers]',
            '23:00-23:50 Bears at Packers',
          ]);
    });

    test('two games in a row are each on their own', () {
      final programs = [
        program('NBA Basketball', at(17), minutes(150),
            description: 'The Suns host the Lakers.'),
        program('NBA Basketball', at(19, 30), minutes(150),
            description: 'The Jazz host the Kings.'),
      ];
      final events = [
        game('Los Angeles Lakers', 'Phoenix Suns', at(17), league: League.nba),
        // Half an hour before the program: that is when the show begins.
        game('Sacramento Kings', 'Utah Jazz', at(19), league: League.nba),
      ];
      const expected = [
        '17:00-19:30 NBA Basketball [Lakers at Suns]',
        '19:30-22:00 NBA Basketball [Kings at Jazz]',
      ];
      expect(shown(programs, events), expected);
      expect(shown(programs, events.reversed.toList()), expected);
    });

    test('the same teams twice on a day', () {
      final events = [
        for (final hour in [13, 19])
          game('Boston Red Sox', 'New York Yankees', at(hour),
              league: League.mlb),
      ];
      final entries = guideEntries([
        program('Red Sox at Yankees', at(13), _hour * 3),
        program('Red Sox at Yankees', at(16), _hour * 3),
        program('Red Sox at Yankees', at(19), _hour * 3),
      ], events);
      expect([for (final entry in entries) entry.event?.start],
          [at(13), null, at(19)]);

      // Both in one program.
      final both = guideEntries(
          [program('Red Sox at Yankees', at(12, 30), _hour * 10)], events);
      expect(both.single.event?.start, at(13));
    });

    test('one program with several games is not called by one of them', () {
      final early = game('Buffalo Bills', 'New York Jets', at(13));
      final other = game('Cleveland Browns', 'Baltimore Ravens', at(13));
      final regional = program('NFL Football', at(13), minutes(205),
          description: 'Bills at Jets or Browns at Ravens.');
      expect(shown([regional], [early, other]), ['13:00-16:25 NFL Football']);
      expect(shown([regional], [early]),
          ['13:00-16:25 NFL Football [Bills at Jets]']);
      // One of them is only mentioned.
      final cowboys = game('Dallas Cowboys', 'Buffalo Bills', at(13, 30));
      expect(
          shown([
            program('Browns at Ravens', at(13), minutes(205),
                description: 'After the Bills lost last week.'),
          ], [cowboys, other]),
          ['13:00-16:25 Browns at Ravens [Browns at Ravens]']);
    });

    test('teams that the guide calls something else', () {
      SportEvent college(String away, String home) =>
          game(away, home, at(20), league: League.ncaab);
      for (final (event, text) in [
        (college('UConn', 'Villanova Wildcats'), 'Villanova hosts Connecticut'),
        (college('Gardner-Webb Runnin Bulldogs', 'Kentucky Wildcats'),
            'Gardner Webb at Kentucky'),
        (
          game('Manchester United', 'Nottingham Forest', at(20),
              league: League.soccer),
          "Man Utd v Nott'm Forest"
        ),
      ]) {
        final entries = guideEntries([
          program('Tip-off', at(19, 30), minutes(80)),
          program('A game', at(20, 50), minutes(20), description: text),
          program(text, at(20, 15), _hour * 2),
        ], [event]);
        expect(titles(entries.where((entry) => entry.event != null)),
            [event.title]);
        expect(entries.firstWhere((entry) => entry.event != null).program.title,
            text);
      }
    });
  });

  group('a window', () {
    // Every hour of more than a year, which has both days on which the clocks
    // change, wherever this runs.
    final hours = [
      for (var i = 0; i < 24 * 370; i++) DateTime(2026).add(_hour * i),
    ];

    test('covers what it should, in whole pieces', () {
      for (final hour in hours) {
        final time = hour.add(const Duration(minutes: 17));
        for (final length in const [
          Duration.zero,
          _hour,
          _piece,
          Duration(hours: 26),
        ]) {
          final (:from, :to) = guideWindow(time, time.add(length));
          expect(from.isAfter(time), isFalse);
          expect(to.isBefore(time.add(length)), isFalse);
          expect(from.isBefore(to), isTrue);
          final span = to.difference(from);
          expect(span.inMinutes % _piece.inMinutes, 0);
          expect(span, lessThanOrEqualTo(length + _piece * 2));
          // No gap and no overlap to the next one.
          expect(guideWindow(to, to).from, to);
        }
      }
    });

    test('stays the same while the user scrolls a little', () {
      final (:from, :to) = guideWindow(testNow, testNow);
      final end = to.subtract(const Duration(milliseconds: 1));
      expect(guideWindow(from, end), (from: from, to: to));
      expect(guideWindow(from.add(_hour), to), (from: from, to: to));
      expect(guideWindow(from, to.add(const Duration(seconds: 1))).to,
          to.add(_piece));
    });

    test('has at least one piece, also exactly at the edge of one', () {
      final (:from, :to) = guideWindow(testNow, testNow);
      expect(guideWindow(from, from), (from: from, to: to));
      expect(guideWindow(to, from), (from: to, to: to.add(_piece)));
    });
  });

  group('the time', () {
    ProviderContainer open() {
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith(() => now),
        guideChangesProvider.overrideWith(_Changes.new),
        epgRepositoryProvider.overrideWithValue(_FakeRepository()),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('the guide starts at the half hour before now', () {
      final container = open();
      container.listen(guideSpanProvider, (_, _) {});
      DateTime from(DateTime time) {
        now.moveTo(time);
        return container.read(guideSpanProvider).from;
      }

      container.read(nowProvider);
      expect(from(DateTime(2026, 12, 26, 20, 0)), DateTime(2026, 12, 26, 19, 30));
      expect(from(DateTime(2026, 12, 26, 20, 29, 59)),
          DateTime(2026, 12, 26, 19, 30));
      expect(from(DateTime(2026, 12, 26, 20, 30)), DateTime(2026, 12, 26, 20));
      expect(from(DateTime(2026, 12, 27, 0, 10)), DateTime(2026, 12, 26, 23, 30));

      // Also in the hour that comes twice when the clocks are set back. Nowhere
      // if they are not changed where this runs.
      for (var i = 0; i < 24 * 370 * 4; i++) {
        final time = DateTime(2026).add(const Duration(minutes: 15) * i);
        final isNearChange = time.subtract(_hour * 3).timeZoneOffset !=
            time.add(_hour * 3).timeZoneOffset;
        if (!isNearChange) continue;
        final ahead = time.difference(from(time));
        expect(ahead, greaterThanOrEqualTo(const Duration(minutes: 30)));
        expect(ahead, lessThan(_hour), reason: '$time');
      }
    });

    test('the guide goes until the last program, within reason', () async {
      final arena = GuideStation(
          guideId: 'arena',
          channels: [listedChannel(1, 'Arena', epgId: 'arena')]);
      Future<Duration> length(DateTime? until) async {
        final repository = _FakeRepository()
          ..coverage = {
            if (until != null) 'arena': (times: 1, until: until),
          };
        final container = ProviderContainer(overrides: [
          nowProvider.overrideWith(() => _TestNow(testNow)),
          guideChangesProvider.overrideWith(_Changes.new),
          epgRepositoryProvider.overrideWithValue(repository),
          guideStationsProvider.overrideWithValue(AsyncData([arena])),
        ]);
        addTearDown(container.dispose);
        container.listen(guideSpanProvider, (_, _) {});
        await settle();
        // Unlike the table, it is as short as it is.
        expect(container.read(guideEndProvider), until);
        final span = container.read(guideSpanProvider);
        return span.to.difference(span.from);
      }

      expect(await length(null), _hour * 6);
      expect(await length(testNow.add(_hour)), _hour * 6);
      expect(await length(testNow.add(_hour * 50)), _hour * 50.5);
      expect(await length(DateTime(2099)), const Duration(days: 7));
    });

    test('one can go to each evening that is not now', () {
      final week = testNow.add(const Duration(days: 9));
      List<DateTime> jumps(int day, int hour, int minute, [DateTime? until]) =>
          guideJumps(DateTime(2026, 12, day, hour, minute), until ?? week);
      DateTime evening(int day) => DateTime(2026, 12, day, 20);

      expect(jumps(26, 12, 0), [for (var i = 26; i < 33; i++) evening(i)]);
      expect(jumps(26, 19, 29).first, evening(26));
      // It is on the screen already.
      expect(jumps(26, 19, 30).first, evening(27));
      expect(jumps(26, 19, 31).first, evening(27));
      expect(jumps(26, 20, 0).first, evening(27));
      expect(jumps(26, 23, 59).first, evening(27));
      // At night, the evening that comes.
      expect(jumps(27, 0, 0).first, evening(27));
      expect(jumps(27, 3, 59).first, evening(27));
      expect(jumps(27, 4, 0).first, evening(27));

      expect(jumps(26, 12, 0, evening(28)), [evening(26), evening(27)]);
      expect(jumps(26, 12, 0, DateTime(2026, 12, 26, 18)), isEmpty);
    });

    test('at the same hour, also when the clocks change', () {
      for (var day = 0; day < 370; day++) {
        final noon = DateTime(2026, 1, 1 + day, 12);
        final jumps = guideJumps(noon, noon.add(const Duration(days: 9)));
        expect(jumps, hasLength(7));
        expect(jumps.every((time) => time.hour == 20 && time.minute == 0),
            isTrue);
        expect({for (final time in jumps) time.day}, hasLength(7));
      }
    });

    test('a chosen time gives way to the clock when it has come', () async {
      final container = open();
      final times = <DateTime?>[];
      final shown =
          container.listen(guideTimeProvider, (_, time) => times.add(time));
      final notifier = container.read(guideTimeProvider.notifier);
      final evening = testNow.add(_hour);
      notifier.goTo(evening);
      now.moveTo(evening.subtract(const Duration(seconds: 1)));
      await container.pump();
      expect(times, [evening]);
      now.moveTo(evening);
      await container.pump();
      expect(times, [evening, null]);
      now.moveTo(evening.add(_hour));
      await container.pump();
      expect(times, hasLength(2));

      // Also if the guide was closed at that time.
      notifier.goTo(evening.add(_hour * 3));
      await container.pump();
      shown.close();
      await container.pump();
      now.moveTo(evening.add(_hour * 5));
      await container.pump();
      container.listen(guideTimeProvider, (_, _) {});
      await container.pump();
      expect(container.read(guideTimeProvider), isNull);
    });
  });

  test('nothing goes on after the app is closed', () {
    final db = useTestDatabase();
    fakeAsync((async) {
      final container = ProviderContainer();
      container
        ..listen(guideStationsProvider, (_, _) {})
        ..listen(guideFilterProvider, (_, _) {})
        ..listen(guideTimeProvider, (_, _) {})
        ..listen(guideChangesProvider, (_, _) {});
      async.flushMicrotasks();
      // As a download does while it stores the guide.
      db.notifyUpdates({TableUpdate.onTable(db.epgPrograms)});
      async.elapse(const Duration(seconds: 1));
      container.dispose();
      expect(async.periodicTimerCount, 0);
      expect(async.nonPeriodicTimerCount, 0);
    });
  });
}
