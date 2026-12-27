import 'package:fake_async/fake_async.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/today_fixtures.dart';

void main() {
  final game = SportEvent(
    id: 'game',
    league: League.nfl,
    title: 'Bears at Packers',
    teams: const ['Chicago Bears', 'Green Bay Packers'],
    start: testNow.subtract(const Duration(hours: 1)),
    end: testNow.add(const Duration(hours: 2)),
    feeds: [
      EventFeed(
          channel: listedChannel(1, 'Channel 20'),
          label: 'Channel 20',
          isNetwork: true),
      EventFeed(channel: listedChannel(2, 'NFL 01: CHI @ GB'), label: 'NFL 01'),
    ],
  );
  final over = SportEvent(
    id: 'over',
    league: League.nba,
    title: 'Lakers at Suns',
    teams: const ['Los Angeles Lakers', 'Phoenix Suns'],
    start: testNow.subtract(const Duration(hours: 8)),
    end: testNow.subtract(const Duration(hours: 5)),
    feeds: [
      EventFeed(
          channel: listedChannel(3, 'Télé Sport'), label: 'Télé', isNetwork: true),
    ],
  );
  final later = testEvent('Montréal Canadiens', 'Boston Bruins',
      league: League.nhl,
      start: testNow.add(const Duration(hours: 2)),
      firstChannel: 10);
  final fight = SportEvent(
    id: 'fight',
    league: League.fights,
    title: 'Smith vs Jones',
    start: testNow.subtract(const Duration(hours: 1)),
    end: testNow.add(const Duration(hours: 2)),
    feeds: [
      EventFeed(channel: listedChannel(20, 'PPV 01: Main'), label: 'Español'),
    ],
  );
  final channels = <Channel>[
    listedChannel(30, 'Sports 01'),
    listedChannel(31, 'Sports 03:'),
    listedChannel(1, 'Channel 20', group: 'US SPORTS', epgId: 'c20'),
    listedChannel(2, 'NFL 01: CHI @ GB', group: 'NFL'),
    listedChannel(3, 'Télé Sport', group: 'Français'),
    listedChannel(4, 'Movies', isFavorite: true, epgId: 'movies'),
    listedChannel(5, 'Other', epgId: 'none'),
    // Numbered like the first two, but with a guide.
    listedChannel(32, 'Sports 02', epgId: 's2'),
  ];

  late ProviderContainer container;

  void search(FakeAsync async, String query) {
    container.read(channelSearchQueryProvider.notifier).setQuery(query);
    async.elapse(const Duration(milliseconds: 300));
  }

  /// Run [body] with the channels loaded.
  void withSearch(void Function(FakeAsync async) body) => fakeAsync((async) {
        container = ProviderContainer(
          overrides: todayOverrides(
            // The one that is on is not the first in the list.
            events: [later, over, game, fight],
            channels: channels,
            programs: [
              testProgram('movies', 'The Big Sleep',
                  start: testNow, end: testNow.add(const Duration(hours: 2))),
            ],
          ),
        );
        container.listen(searchedChannelsProvider, (_, _) {});
        container.listen(searchedEventsProvider, (_, _) {});
        async.flushMicrotasks();
        async.elapse(Duration.zero);
        body(async);
        container.dispose();
        expect(async.pendingTimers, isEmpty);
      });

  List<String> found() =>
      [for (final c in container.read(searchedChannelsProvider)) c.name];
  List<String> events() =>
      [for (final e in container.read(searchedEventsProvider)) e.title];

  test('by name and category, whatever the accents and the order', () {
    withSearch((async) {
      search(async, 'tele');
      expect(found(), ['Télé Sport']);
      search(async, 'SPORT  francais ');
      expect(found(), ['Télé Sport']);
      search(async, 'français xyz');
      expect(found(), isEmpty);
    });
  });

  test('by who plays, and by what is on', () {
    withSearch((async) {
      search(async, 'packers');
      expect(found(), ['Channel 20', 'NFL 01: CHI @ GB']);
      expect(events(), ['Bears at Packers']);
      // One word from the name, one from the game.
      search(async, 'bears 20');
      expect(found(), ['Channel 20']);
      search(async, 'big sleep');
      expect(found(), ['Movies']);
      expect(events(), isEmpty);
    });
  });

  test('not by a game that is over', () {
    withSearch((async) {
      search(async, 'lakers');
      expect(found(), isEmpty);
      expect(events(), isEmpty);
    });
  });

  test('events by league and team, what is on first', () {
    withSearch((async) {
      search(async, 'montreal');
      expect(events(), ['Canadiens at Bruins']);
      search(async, 'n');
      expect(events(),
          ['Bears at Packers', 'Smith vs Jones', 'Canadiens at Bruins']);
      search(async, 'nhl bruins');
      expect(events(), ['Canadiens at Bruins']);
    });
  });

  test('events by the name of a feed', () {
    withSearch((async) {
      search(async, 'espanol');
      expect(events(), ['Smith vs Jones']);
    });
  });

  test('channels that wait for an event come last', () {
    withSearch((async) {
      search(async, 'sport');
      expect(found(),
          ['Channel 20', 'Télé Sport', 'Sports 02', 'Sports 01', 'Sports 03:']);
    });
  });

  test('nothing to search for lists the selected category', () {
    withSearch((async) {
      for (final query in ['', '   ', ' - ']) {
        search(async, query);
        expect(container.read(isSearchingProvider), isFalse);
        expect(found(), hasLength(10), reason: '"$query"');
        expect(events(), isEmpty);
      }
      search(async, 'xyz');
      expect(container.read(isSearchingProvider), isTrue);
      search(async, '');
      container.read(selectedGroupProvider.notifier).select(favoritesFilterKey);
      expect(found(), ['Movies']);
      // Searching looks in all of them.
      search(async, 'other');
      expect(found(), ['Other']);
    });
  });

  test('waits until the user has stopped typing', () {
    withSearch((async) {
      final query = container.read(channelSearchQueryProvider.notifier)
        ..setQuery('o');
      async.elapse(const Duration(milliseconds: 200));
      query.setQuery('ot');
      async.elapse(const Duration(milliseconds: 200));
      expect(container.read(channelSearchQueryProvider), '');
      async.elapse(const Duration(milliseconds: 100));
      expect(container.read(channelSearchQueryProvider), 'ot');
      query
        ..setQuery('oth')
        ..clear();
      async.elapse(const Duration(seconds: 1));
      expect(container.read(channelSearchQueryProvider), '');
    });
  });
}
