import 'dart:async';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:fake_async/fake_async.dart';
import 'package:flowtv/core/utils/time_zones.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/presentation/providers/channel_panel_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flowtv/presentation/widgets/category_sidebar.dart'
    show channelCategoriesProvider;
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
}

/// Counts how often the channels are searched for events.
final class _Searches extends ProviderObserver {
  int count = 0;

  @override
  void didUpdateProvider(
      ProviderObserverContext context, Object? previous, Object? next) {
    if (context.provider.name == 'builtEvents' && next is AsyncLoading) count++;
  }
}

DateTime _eastern(int day, int hour, [int minute = 0]) =>
    EventZone.eastern.at(2026, 12, day, hour, minute).toLocal();

void main() {
  late _TestNow now;
  late _Searches searches;

  Future<void> waitUntil(bool Function() isDone) async {
    final watch = Stopwatch()..start();
    while (!isDone()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('nothing happened');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  group('with a database', () {
    late AppDatabase db;

    Future<int> addPlaylist(
      String name, {
      bool isActive = true,
      List<String> channels = const [],
      String? category,
    }) async {
      final id = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
            name: name,
            url: 'http://example.com/$name',
            type: PlaylistType.m3u,
            createdAt: DateTime(2026),
            isActive: Value(isActive),
            lastRefresh: Value(_eastern(26, 19)),
          ));
      for (final (i, channel) in channels.indexed) {
        await db.into(db.channels).insert(ChannelsCompanion.insert(
              playlistId: id,
              name: channel,
              streamUrl: 'http://example.com/$name/$i.ts',
              epgId: Value('$channel.tv'),
              group: Value(category),
              sortOrder: Value(i),
            ));
      }
      return id;
    }

    Future<void> addProgram(
      String channel,
      String title,
      DateTime start, {
      Duration length = const Duration(hours: 3),
      String description = '',
    }) =>
        db.into(db.epgPrograms).insert(EpgProgramsCompanion.insert(
              channelId: '$channel.tv',
              title: title,
              description: Value(description),
              startTime: start,
              endTime: start.add(length),
            ));

    Future<Channel> channelCalled(String name) =>
        (db.select(db.channels)..where((t) => t.name.equals(name))).getSingle();

    ProviderContainer open() {
      final container = ProviderContainer(
          observers: [searches = _Searches()],
          overrides: [nowProvider.overrideWith(() => now)]);
      addTearDown(container.dispose);
      return container;
    }

    /// Every state the list of events goes through.
    List<AsyncValue<List<SportEvent>>> watchEvents(ProviderContainer container) {
      final states = <AsyncValue<List<SportEvent>>>[];
      container.listen(sportEventsProvider, (_, state) => states.add(state),
          fireImmediately: true);
      return states;
    }

    List<String> titles(AsyncValue<List<SportEvent>> state) =>
        [for (final event in state.value ?? const []) event.title];

    setUp(() {
      db = useTestDatabase();
      now = _TestNow(_eastern(26, 20));
    });

    const lakers = 'NBA 05: Lakers @ Suns (12.26 8:00PM ET)';
    const bruins = 'NHL 01: Bruins @ Panthers (12.26 9:00PM ET)';

    test('finds the games, and the channels that show them', () async {
      await addPlaylist('A', channels: [lakers, 'Channel 20', 'NBA 06:']);
      await addProgram('Channel 20', 'NBA Basketball', _eastern(26, 20),
          description: 'The Suns host the Lakers.');
      final states = watchEvents(open());

      await waitUntil(() => states.last.hasValue);
      expect([for (final feed in states.last.value!.single.feeds) feed.label],
          ['Channel 20', 'NBA 05']);
      // Straight from loading to the games: no moment without any.
      expect(states, hasLength(2));
      expect(states.first.isLoading, isTrue);
    });

    test('a playlist without games is not loading forever', () async {
      await addPlaylist('A', channels: ['Channel 20']);
      final states = watchEvents(open());
      await waitUntil(() => states.last.hasValue);
      expect(states.last.value, isEmpty);
    });

    test('neither is an app without a playlist', () async {
      final states = watchEvents(open());
      await waitUntil(() => states.last.hasValue);
      expect(states.last.value, isEmpty);
    });

    test('the last list stays while a new one is made', () async {
      await addPlaylist('A', channels: [lakers, bruins]);
      final container = open();
      final states = watchEvents(container);
      await waitUntil(() => states.last.hasValue);

      now
        ..now = _eastern(26, 21)
        ..update();
      await db.into(db.channels).insert(ChannelsCompanion.insert(
          playlistId: 1,
          name: 'NBA 07: Bulls @ Nets (12.26 9:30PM ET)',
          streamUrl: 'http://example.com/7.ts',
          sortOrder: const Value(9)));
      await waitUntil(() => titles(states.last).length == 3);
      expect(states.skip(1).every((state) => state.hasValue), isTrue);
      expect(states.where((state) => state.isLoading), hasLength(1));
    });

    test('a switch of the playlist does not show the old games', () async {
      final a = await addPlaylist('A', channels: [lakers]);
      final b = await addPlaylist('B', isActive: false, channels: [bruins]);
      final container = open();
      final states = watchEvents(container);
      await waitUntil(() => states.last.hasValue);
      expect(titles(states.last), ['Lakers at Suns']);

      states.clear();
      await container.read(playlistManagerProvider).setActivePlaylist(b);
      await waitUntil(() => states.isNotEmpty && states.last.hasValue);
      // Loading in between, not "no games".
      expect(states.first.isLoading, isTrue);
      expect(states.map(titles), [isEmpty, ['Bruins at Panthers']]);

      states.clear();
      await container.read(playlistManagerProvider).setActivePlaylist(a);
      await waitUntil(() => states.isNotEmpty && states.last.hasValue);
      expect(titles(states.last), ['Lakers at Suns']);
    });

    test('a star changes the order of the feeds, and nothing else', () async {
      await addPlaylist('A', channels: [
        'NBA 05: Lakers @ Suns [Suns Feed] (12.26 8:00PM ET)',
        'NBA 06: Lakers @ Suns [Lakers Feed] (12.26 8:00PM ET)',
        'Channel 20',
      ]);
      final container = open();
      final states = watchEvents(container);
      await waitUntil(() => states.last.hasValue);
      final manager = container.read(channelManagerProvider);
      List<String> labels() =>
          [for (final feed in states.last.value!.single.feeds) feed.label];
      expect(labels(), ['Suns', 'Lakers']);

      // Of a channel without a game, and a visit to it.
      states.clear();
      searches.count = 0;
      final other = await channelCalled('Channel 20');
      await manager.toggleFavorite(other.id);
      await manager.markAsWatched(other.id);
      await waitUntil(() =>
          container.read(recentlyWatchedChannelsProvider).isNotEmpty &&
          container.read(favoriteChannelsProvider).isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(states, isEmpty);

      final away = await channelCalled(
          'NBA 06: Lakers @ Suns [Lakers Feed] (12.26 8:00PM ET)');
      await manager.toggleFavorite(away.id);
      await waitUntil(() => states.isNotEmpty);
      expect(labels(), ['Lakers', 'Suns']);
      expect(states.single.value!.single.feeds.first.channel.isFavorite, isTrue);
      // It takes long, and nothing in the names has changed.
      expect(searches.count, 0);
    });

    test('a channel that is removed leaves its event', () async {
      await addPlaylist('A', channels: [
        lakers,
        'NBA 06: Lakers @ Suns [Lakers Feed] (12.26 8:00PM ET)',
      ]);
      final container = open();
      final states = watchEvents(container);
      await waitUntil(() => states.last.hasValue);
      final channel = await channelCalled(lakers);
      container.listen(currentEventProvider, (_, _) {});
      container.read(currentChannelProvider.notifier).select(channel);
      expect(container.read(currentEventProvider)?.title, 'Lakers at Suns');

      await (db.delete(db.channels)..where((t) => t.id.equals(channel.id))).go();
      await waitUntil(() => states.last.value!.single.feeds.length == 1);
      expect(container.read(currentEventProvider), isNull);
      await db.delete(db.channels).go();
      await waitUntil(() => states.last.value!.isEmpty);
    });

    test('without a guide there are still the names', () async {
      await addPlaylist('A', channels: [lakers]);
      await db.customStatement('DROP TABLE epg_programs');
      final container = open();
      final states = watchEvents(container);
      container.listen(programsOnNowProvider, (_, _) {});
      // At once, and not when Riverpod has given up trying again.
      final watch = Stopwatch()..start();
      await waitUntil(() => states.last.hasValue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(titles(states.last), ['Lakers at Suns']);
      expect(container.read(programsOnNowProvider), isEmpty);
    });

    test('a guide that is downloaded later counts, once', () async {
      await addPlaylist('A', channels: [lakers, 'Channel 20']);
      final container = open();
      final states = watchEvents(container);
      container.listen(programsOnNowProvider, (_, _) {});
      await waitUntil(() => states.last.hasValue);
      states.clear();
      searches.count = 0;

      await addProgram('Channel 20', 'NBA: Lakers @ Suns', _eastern(26, 20));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await addProgram('Other $i', 'NBA', _eastern(26, 20));
      }
      await waitUntil(() => states.isNotEmpty);
      expect(states.single.value!.single.feeds, hasLength(2));
      expect(searches.count, 1);
      await waitUntil(() => container.read(programsOnNowProvider).length == 6);
    });

    test('categories keep their places until there is another list or day',
        () async {
      await addPlaylist('A', channels: ['TV 1', lakers, bruins]);
      await db.customStatement(
          'UPDATE channels SET "group" = substr(name, 1, instr(name, \' \') - 1)');

      final container = open();
      final orders = <String>[];
      var last = '';
      Map<String, int> counts() => {
            for (final category in container.read(channelCategoriesProvider))
              category.name: category.eventsToday,
          };
      container.listen(channelCategoriesProvider, fireImmediately: true,
          (_, categories) {
        final order = [for (final category in categories) category.name].join(' ');
        if (order != last) orders.add(last = order);
      });
      await waitUntil(() => counts()['NBA'] == 1);
      expect(last, 'NBA NHL TV');

      // The game in the NBA is over.
      orders.clear();
      now
        ..now = _eastern(26, 23, 45)
        ..update();
      await waitUntil(() => counts()['NBA'] == 0);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // A download: the channels can take longer to read than its time.
      searches.count = 0;
      await db.update(db.playlists).write(
          PlaylistsCompanion(lastRefresh: Value(_eastern(26, 23, 40))));
      await waitUntil(() => searches.count > 0);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(orders, isEmpty);

      await db.into(db.channels).insert(ChannelsCompanion.insert(
          playlistId: 1,
          name: 'NFL 01: Ravens @ Browns (12.26 11:55PM ET)',
          streamUrl: 'http://example.com/1.ts',
          group: const Value('NFL'),
          sortOrder: const Value(9)));
      await waitUntil(() => counts()['NFL'] == 1);
      expect(orders, ['NBA NHL TV NFL', 'NFL NHL TV NBA']);

      orders.clear();
      now
        ..now = _eastern(27, 5)
        ..update();
      await waitUntil(() => orders.isNotEmpty);
      expect(orders, ['TV NBA NHL NFL']);
    });

    test('the selected category gives way to Today when it is gone', () async {
      await addPlaylist('A', channels: ['News 1', 'News 2'], category: 'News');
      final b = await addPlaylist('B',
          isActive: false, channels: ['News 3'], category: 'News');
      final c = await addPlaylist('C',
          isActive: false, channels: ['Sport 1', 'Other'], category: 'Sport');
      final container = open();
      final selected = <String?>[];
      container.listen(selectedGroupProvider, (_, group) => selected.add(group));
      Future<void> loaded(String channel) => waitUntil(() =>
          container.read(channelsProvider).value?.first.name == channel);
      final select = container.read(selectedGroupProvider.notifier).select;

      // Before anything is loaded, nobody knows what there is.
      select('News');
      await loaded('News 1');
      await container.read(playlistManagerProvider).setActivePlaylist(b);
      await loaded('News 3');
      expect(selected, ['News']);

      await container.read(playlistManagerProvider).setActivePlaylist(c);
      await loaded('Sport 1');
      expect(selected, ['News', todayFilterKey]);

      // A refresh that leaves the category out, and lists that always exist.
      selected.clear();
      select('Sport');
      await (db.update(db.channels)..where((t) => t.name.equals('Other')))
          .write(const ChannelsCompanion(group: Value(null)));
      await waitUntil(
          () => container.read(channelsProvider).value!.last.group == null);
      expect(selected, ['Sport']);
      for (final group in [null, favoritesFilterKey, 'Uncategorized']) {
        select(group);
        await container
            .read(channelManagerProvider)
            .markAsWatched((await channelCalled('Other')).id);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(container.read(selectedGroupProvider), group);
      }
      select('Sport');
      await (db.delete(db.channels)..where((t) => t.name.equals('Sport 1')))
          .go();
      await waitUntil(
          () => container.read(selectedGroupProvider) == todayFilterKey);
    });

    test('what is on now, the same until it changes', () async {
      await addPlaylist('A', channels: ['Channel 20']);
      await addProgram('Channel 20', 'News', _eastern(26, 19),
          length: const Duration(hours: 2));
      await addProgram('Channel 20', 'Special', _eastern(26, 20, 10),
          length: const Duration(minutes: 20));
      await addProgram('Channel 20', 'Movie', _eastern(26, 21));
      final container = open();
      var changes = 0;
      container.listen(programsOnNowProvider, (_, _) => changes++);
      String? title() =>
          container.read(programsOnNowProvider)['Channel 20.tv']?.title;
      await waitUntil(() => title() != null);
      expect(title(), 'News');

      changes = 0;
      void moveTo(DateTime time) => now
        ..now = time
        ..update();
      moveTo(_eastern(26, 20, 1));
      await container.pump();
      expect(changes, 0);
      moveTo(_eastern(26, 20, 10));
      expect(title(), 'Special');
      moveTo(_eastern(26, 20, 30));
      expect(title(), 'News');
      // On the hour, without a gap while the next part of the guide loads.
      moveTo(_eastern(26, 21));
      expect(title(), 'Movie');
      moveTo(_eastern(27, 0, 0));
      expect(title(), isNull);
    });
  });

  group('without one', () {
    ProviderContainer open({
      List<SportEvent> events = const [],
      List<Channel> channels = const [],
    }) {
      final container = ProviderContainer(
          overrides: todayOverrides(events: events, channels: channels));
      addTearDown(container.dispose);
      return container;
    }

    test('channels that cannot be loaded are an error at once', () async {
      final container = ProviderContainer(overrides: [
        nowProvider.overrideWith(() => _TestNow(testNow)),
        channelsProvider.overrideWith((ref) => Stream.error(Exception('no'))),
      ]);
      addTearDown(container.dispose);
      container.listen(todayScheduleProvider, (_, _) {});
      await waitUntil(() => container.read(todayScheduleProvider).hasError);
    });

    test('the hour is the one it is, also when the clocks change', () {
      for (var i = 0; i < 24 * 370 * 4; i++) {
        final time = DateTime(2026)
            .add(const Duration(minutes: 15) * i + const Duration(seconds: 7));
        final hour = hourOf(time);
        expect(hour.isAfter(time), isFalse);
        expect(time.difference(hour), lessThan(const Duration(hours: 1)),
            reason: '$time');
        expect((hour.minute, hour.second), (0, 0));
      }
    });

    test('a copy with the same content is not a change', () {
      EpgProgram news() => testProgram('a', 'News',
          start: testNow, end: testNow.add(const Duration(hours: 1)));
      expect(Content({'a': news()}), Content({'a': news()}));
      expect(Content({'a': news()}), isNot(Content({'b': news()})));
      expect(Content({'a': news()}),
          isNot(Content({'a': news().copyWith(title: 'More')})));
      expect(Content([news()]), Content([news()]));
      expect(Content([news()]), isNot(Content([news(), news()])));
      expect(Content([news()]).hashCode, Content([news()]).hashCode);
      expect(const Content<List<int>?>(null), const Content<List<int>?>(null));
      expect(const Content<List<int>?>(null), isNot(const Content<List<int>?>([])));
    });

    test('the time goes with the clock, and stops with the app', () {
      final start = DateTime(2026, 12, 26, 19, 59, 7, 300);
      var slept = Duration.zero;
      fakeAsync((async) {
        // Time passes in there, but no timer runs while the device sleeps.
        withClock(Clock(() => async.getClock(start).now().add(slept)), () {
          final container = ProviderContainer();
          final times = <String>[];
          container.listen(
              nowProvider, (_, now) => times.add('$now'.substring(11, 19)));
          async.elapse(const Duration(seconds: 53));
          expect(times, ['19:59:30', '20:00:00']);
          async.elapse(const Duration(minutes: 2));
          expect(times, hasLength(6));
          expect(times.last, '20:02:00');

          slept = const Duration(minutes: 40, seconds: 11);
          container.read(nowProvider.notifier).update();
          expect(times.last, '20:42:11');
          async.elapse(const Duration(seconds: 19));
          expect(times.last, '20:42:30');

          container.dispose();
          expect(async.periodicTimerCount, 0);
          expect(async.nonPeriodicTimerCount, 0);
        });
      });
    });

    test('regular channels come first in what is yours', () async {
      final container = open(events: [
        testEvent('Chicago Bears', 'Green Bay Packers', firstChannel: 50),
      ], channels: [
        listedChannel(50, 'NFL 00: Chicago Bears @ Green Bay Packers',
            isFavorite: true),
        listedChannel(1, 'BBC 1', isFavorite: true),
        listedChannel(2, 'Seinfeld 24/7', isFavorite: true),
        listedChannel(3, 'NFL 71: No Event Scheduled', isFavorite: true),
        listedChannel(4, 'NFL 01: Colts vs Texans (12.24 8:15PM ET)',
            isFavorite: true),
        listedChannel(5, 'Channel 20', lastWatched: DateTime(2026, 12, 25)),
        listedChannel(6, 'ESPN 2', lastWatched: DateTime(2026, 12, 26)),
        listedChannel(7, 'Arena 03:', lastWatched: DateTime(2026, 12, 26)),
        listedChannel(8, 'Channel 30'),
        listedChannel(9, 'Sky Sports 01', epgId: 'sky1', isFavorite: true),
      ]);
      container.listen(yourChannelsProvider, (_, _) {});
      await waitUntil(() => container.read(yourChannelsProvider).isNotEmpty);
      expect([for (final c in container.read(yourChannelsProvider)) c.name],
          ['BBC 1', 'Seinfeld 24/7', 'Sky Sports 01', 'ESPN 2', 'Channel 20']);
    });

    test('and no more than twelve of them', () async {
      final container = open(channels: [
        for (var i = 1; i <= 15; i++)
          listedChannel(i, 'Channel $i', isFavorite: true),
      ]);
      container.listen(yourChannelsProvider, (_, _) {});
      await waitUntil(() => container.read(yourChannelsProvider).isNotEmpty);
      expect([for (final c in container.read(yourChannelsProvider)) c.id],
          [for (var i = 1; i <= 12; i++) i]);
    });

    test('the channel before this one is not a feed of the same game', () async {
      final game = testEvent('Las Vegas Raiders', 'Tennessee Titans',
          feeds: 14, firstChannel: 50);
      final container = open(events: [game], channels: [
        listedChannel(1, 'ESPN 2', lastWatched: DateTime(2026, 12, 26, 18)),
        listedChannel(2, 'BBC 1', lastWatched: DateTime(2026, 12, 26, 17)),
        // The user has tried all of them.
        for (final (i, feed) in game.feeds.indexed)
          feed.channel
              .copyWith(lastWatched: Value(DateTime(2026, 12, 26, 19, i))),
      ]);
      container.listen(previousChannelProvider, (_, _) {});
      await waitUntil(() => container.read(channelsProvider).hasValue);
      void watch(Channel channel) =>
          container.read(currentChannelProvider.notifier).select(channel);
      String? previous() => container.read(previousChannelProvider)?.name;

      watch(game.feeds.last.channel);
      expect(previous(), 'ESPN 2');
      // And back to the one that worked.
      watch(listedChannel(1, 'ESPN 2'));
      expect(previous(), game.feeds.last.channel.name);
    });

    test('nor one that has no event any more', () async {
      final container = open(channels: [
        listedChannel(1, 'ESPN 2', lastWatched: DateTime(2026, 12, 26, 18)),
        listedChannel(2, 'NFL 03:', lastWatched: DateTime(2026, 12, 25, 18)),
        listedChannel(3, 'TSN 05', lastWatched: DateTime(2026, 12, 25, 17)),
        listedChannel(4, 'Sky Sports 01',
            epgId: 'sky1', lastWatched: DateTime(2026, 12, 24)),
      ]);
      container.listen(previousChannelProvider, (_, _) {});
      await waitUntil(() => container.read(channelsProvider).hasValue);
      container
          .read(currentChannelProvider.notifier)
          .select(listedChannel(1, 'ESPN 2'));
      expect(container.read(previousChannelProvider)?.name, 'Sky Sports 01');
    });

    test('a game is still known by its teams after it should be over', () {
      final game = testEvent('Las Vegas Raiders', 'Tennessee Titans',
          start: DateTime(2026, 12, 26, 15), firstChannel: 50);
      final channel = game.feeds.single.channel;
      final events = {
        channel.id: [game],
      };
      final late = DateTime(2026, 12, 26, 20);
      expect(eventOn(channel, events, late), isNull);
      expect(eventWatchedOn(channel, events, late), game);
      expect(eventWatchedOn(channel, events, DateTime(2026, 12, 26, 14)), game);
      expect(eventWatchedOn(listedChannel(1, 'BBC 1'), events, late), isNull);
    });

    test('nor one that has another event than when it was watched', () async {
      final container = open(channels: [
        listedChannel(1, 'ESPN 2', lastWatched: DateTime(2026, 12, 26, 19)),
        listedChannel(2, 'NFL 03: Packers vs Bears (12.27 1:00PM ET)',
            lastWatched: DateTime(2026, 12, 25, 18)),
        listedChannel(3, 'BBC 1', lastWatched: DateTime(2026, 12, 20)),
      ]);
      container.listen(previousChannelProvider, (_, _) {});
      await waitUntil(() => container.read(channelsProvider).hasValue);
      container
          .read(currentChannelProvider.notifier)
          .select(listedChannel(1, 'ESPN 2'));
      expect(container.read(previousChannelProvider)?.name, 'BBC 1');
    });

    test('a star does not look for waiting channels again', () async {
      final stored = StreamController<List<Channel>>();
      final container = ProviderContainer(
          overrides: [channelsProvider.overrideWith((ref) => stored.stream)]);
      addTearDown(container.dispose);
      container.listen(idleChannelIdsProvider, (_, _) {});
      final channels = [listedChannel(1, 'ESPN 2'), listedChannel(2, 'NFL 03:')];
      stored.add(channels);
      await waitUntil(() => container.read(channelsProvider).hasValue);
      final idle = container.read(idleChannelIdsProvider);
      expect(idle, {2});

      stored.add([channels.first.copyWith(isFavorite: true), channels.last]);
      await waitUntil(
          () => container.read(favoriteChannelsProvider).isNotEmpty);
      expect(container.read(idleChannelIdsProvider), same(idle));
    });

    test('the list of channels can be closed after everything is gone', () {
      final container = ProviderContainer();
      final panel = container.read(channelPanelOpenProvider.notifier)..toggle();
      expect(container.read(channelPanelOpenProvider), isTrue);
      panel.close();
      expect(container.read(channelPanelOpenProvider), isFalse);
      container.dispose();
      panel.close();
    });

    test('a league without games is not a filter any more', () async {
      final nfl = testEvent('A', 'B', firstChannel: 1);
      final nba = testEvent('C', 'D', league: League.nba, firstChannel: 2);
      final container = open(events: [nfl, nba]);
      container.listen(leagueFilterProvider, (_, _) {});
      container.read(leagueFilterProvider.notifier).select(League.nba);
      await container.pump();
      expect(container.read(leagueFilterProvider), League.nba);

      container.updateOverrides(todayOverrides(events: [nfl]));
      await container.pump();
      expect(container.read(leagueFilterProvider), isNull);
    });
  });

  group('what a channel shows', () {
    final channel = listedChannel(1, 'Channel');
    SportEvent event(String home, int hoursAhead, {bool isNetwork = false}) {
      final start = testNow.add(Duration(hours: hoursAhead));
      return SportEvent(
        id: home,
        league: League.nfl,
        title: home,
        teams: ['A', home],
        start: start,
        end: start.add(const Duration(hours: 4)),
        feeds: [EventFeed(channel: channel, label: 'x', isNetwork: isNetwork)],
      );
    }

    String? shown(List<SportEvent> events) =>
        eventOn(channel, {1: events}, testNow)?.title;

    /// The same for the channel the user is watching.
    String? watched(List<SportEvent> events) {
      final container = ProviderContainer(
          overrides: todayOverrides(events: events, channels: [channel]));
      addTearDown(container.dispose);
      container.read(currentChannelProvider.notifier).select(channel);
      return container.read(currentEventProvider)?.title;
    }

    test('the game that is on, the last one to start', () {
      expect(shown([event('over', -5), event('on', -1), event('next', 2)]), 'on');
      expect(shown([event('long', -3), event('new', -1)]), 'new');
    });

    test('or the next one, if the channel is there for that', () {
      expect(shown([event('over', -5), event('next', 2)]), 'next');
      expect(shown([event('next', 2, isNetwork: true)]), isNull);
      expect(shown([event('over', -5)]), isNull);
    });

    test('to whoever is watching, the last one until another one starts', () {
      expect(watched([event('over', -5)]), 'over');
      expect(watched([event('first', -9), event('over', -5)]), 'over');
      expect(watched([event('over', -5), event('next', 2)]), 'over');
      expect(watched([event('over', -5), event('on', -1)]), 'on');
      expect(watched([event('next', 2)]), 'next');
      expect(watched([]), isNull);
    });

    test('but not on a TV channel, which goes on with something else', () {
      expect(watched([event('over', -5, isNetwork: true)]), isNull);
      expect(watched([event('on', -1, isNetwork: true)]), 'on');
    });

    test('nothing for no channel or an unknown one', () {
      expect(eventOn(null, const {}, testNow), isNull);
      expect(eventOn(channel, const {}, testNow), isNull);
    });
  });
}
