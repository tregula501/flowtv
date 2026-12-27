import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/event_list_updater.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flowtv/presentation/screens/home/today_view.dart';
import 'package:flowtv/presentation/widgets/channel_grid.dart';
import 'package:flowtv/presentation/widgets/common/anchored_list.dart';
import 'package:flowtv/presentation/widgets/common/app_error_view.dart';
import 'package:flowtv/presentation/widgets/common/skeleton.dart';
import 'package:flowtv/presentation/widgets/today/event_card.dart';
import 'package:flowtv/presentation/widgets/today/event_labels.dart';
import 'package:flowtv/presentation/widgets/today/event_tile.dart';
import 'package:flowtv/presentation/widgets/today/league_filter.dart';
import 'package:flowtv/presentation/widgets/today/search_results.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/today_fixtures.dart';

const _pc = Size(1280, 800);
const _tablet = Size(800, 1280);
const _phone = Size(390, 844);

/// Selects the channel like the real one, without a player.
class _FakeWatchController extends Fake implements WatchController {
  _FakeWatchController(this._ref);

  final Ref _ref;
  final List<int> watched = [];

  @override
  bool get isBringingBack => false;

  @override
  Future<void> watch(Channel channel) async {
    watched.add(channel.id);
    _ref.read(currentChannelProvider.notifier).select(channel);
  }
}

class _FakeUpdater extends Fake implements EventListUpdater {
  _FakeUpdater({required this.works});

  final bool works;
  int calls = 0;

  @override
  Future<bool> updateNow() async {
    calls++;
    return works;
  }
}

/// How many channels the user has.
class _YourChannels extends Notifier<int> {
  @override
  int build() => 5;

  void set(int count) => state = count;
}

final _yourChannels = NotifierProvider<_YourChannels, int>(_YourChannels.new);

/// Like the home screen, where the player takes a part of the width.
class _NextToPlayer extends ConsumerWidget {
  const _NextToPlayer({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: EdgeInsets.only(
          right: ref.watch(currentChannelProvider) == null ? 0 : 400,
        ),
        child: child,
      );
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget view, {
  required List<Override> overrides,
  Size size = _pc,
  double textScale = 1,
  ThemeData? theme,
  TargetPlatform platform = TargetPlatform.android,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      watchControllerProvider.overrideWith(_FakeWatchController.new),
      playerControllerProvider.overrideWith(OnAirPlayer.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  // The scope of an earlier call cannot take another container.
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: (theme ?? AppTheme.darkTheme).copyWith(platform: platform),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: view),
    ),
  ));
  await tester.pump();
  return container;
}

List<int> _watched(ProviderContainer container) =>
    (container.read(watchControllerProvider) as _FakeWatchController).watched;

Finder _filter(String league) => find.descendant(
      of: find.byType(LeagueFilter),
      matching: find.widgetWithText(OutlinedButton, league),
    );

final _raiders = testEvent(
  'Las Vegas Raiders',
  'Tennessee Titans',
  feeds: 6,
  firstChannel: 100,
);
final _blazers = testEvent(
  'Portland Trail Blazers',
  'Washington Wizards',
  league: League.nba,
  feeds: 3,
  firstChannel: 200,
);
final _packers = testEvent(
  'Green Bay Packers',
  'Chicago Bears',
  start: testNow.add(const Duration(hours: 1)),
  firstChannel: 300,
);
final _bruins = testEvent(
  'Boston Bruins',
  'New York Rangers',
  league: League.nhl,
  start: testNow.add(const Duration(hours: 17)),
  firstChannel: 400,
);
final _events = [_raiders, _blazers, _packers, _bruins];

/// More than fits on any screen: 20 on now, 5 later, 30 tomorrow.
final _busyDay = [
  for (var i = 0; i < 55; i++)
    testEvent(
      'Visitors $i',
      'Hosts $i',
      league: League.values[i % 3],
      start: i < 20
          ? testNow.subtract(const Duration(hours: 1))
          : testNow.add(Duration(hours: i < 25 ? 2 : 17)),
      firstChannel: 1000 + i,
    ),
];

/// [event], also shown by a TV channel.
SportEvent _onTv(SportEvent event, Channel channel) => SportEvent(
      id: event.id,
      league: event.league,
      teams: event.teams,
      title: event.title,
      start: event.start,
      end: event.end,
      feeds: [
        EventFeed(channel: channel, label: channel.name, isNetwork: true),
        ...event.feeds,
      ],
    );

final _espn = listedChannel(1, 'US: ESPN', epgId: 'espn', isFavorite: true);
final _news = listedChannel(2, 'City News', isFavorite: true);
final _bowlGame = testProgram(
  'espn',
  'Bowl game',
  start: testNow.subtract(const Duration(hours: 1)),
  end: testNow.add(const Duration(hours: 1)),
);

void main() {
  group('Today', () {
    for (final compact in [false, true]) {
      testWidgets('lists the events under counted headings, compact: $compact',
          (tester) async {
        await _pump(
          tester,
          TodayView(compact: compact),
          size: compact ? _phone : _pc,
          overrides: todayOverrides(events: _events, channels: [_espn]),
        );

        final headings = [
          'On now 2',
          'Your channels',
          'Later today 1',
          'Tomorrow 1',
        ];
        final tops = [
          for (final heading in headings) tester.getTopLeft(find.text(heading)).dy,
        ];
        expect(tops, [...tops]..sort());

        expect(find.byType(EventCard), findsNWidgets(compact ? 0 : 4));
        expect(find.byType(EventTile), findsNWidgets(compact ? 4 : 0));
        expect(find.text('Las Vegas Raiders'), findsOneWidget);
        expect(find.text('Tennessee Titans'), findsOneWidget);
        expect(find.text('6 feeds'), findsOneWidget);
        expect(
          find.text(compact ? 'Started\n7:00 PM' : 'Started 7:00 PM'),
          findsNWidgets(2),
        );
        expect(find.text('9:00 PM'), findsOneWidget);
        expect(find.textContaining('Live'), findsNothing);
        expect(find.textContaining('LIVE'), findsNothing);
      });
    }

    testWidgets('says the day where no heading does', (tester) async {
      late BuildContext context;
      await _pump(
        tester,
        Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
        overrides: const [],
      );
      final saturday = DateTime(2026, 12, 26, 20);
      final sundayNight = DateTime(2026, 12, 27, 1);
      for (final (now, start, expected) in [
        (saturday, DateTime(2026, 12, 26, 19), 'Started 7:00 PM'),
        (saturday, DateTime(2026, 12, 26, 21), '9:00 PM'),
        // Still tonight.
        (saturday, DateTime(2026, 12, 27, 0, 30), '12:30 AM'),
        (saturday, DateTime(2026, 12, 27, 4), 'Sun 4:00 AM'),
        (saturday, DateTime(2026, 12, 27, 13), 'Sun 1:00 PM'),
        (saturday, DateTime(2026, 12, 28, 0, 30), 'Mon 12:30 AM'),
        (sundayNight, DateTime(2026, 12, 27, 2), '2:00 AM'),
        (sundayNight, DateTime(2026, 12, 27, 13), 'Sun 1:00 PM'),
      ]) {
        expect(startLabel(context, start, now), expected);
      }
      expect(eventDetail(context, _raiders, testNow), 'NFL, started 7:00 PM');
      expect(eventDetail(context, _packers, testNow), 'NFL, starts 9:00 PM');
      expect(eventDetail(context, _bruins, testNow), 'NHL, starts Sun 1:00 PM');
    });

    testWidgets('leaves the day to the heading', (tester) async {
      for (final compact in [false, true]) {
        await _pump(
          tester,
          TodayView(compact: compact),
          overrides: todayOverrides(events: [_bruins]),
        );
        expect(find.text('Tomorrow 1'), findsOneWidget);
        expect(find.text('1:00 PM'), findsOneWidget);
      }
    });

    testWidgets('follows a 24 hour clock', (tester) async {
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(
          events: _events,
          channels: [_espn],
          programs: [_bowlGame],
        ),
      );
      expect(find.text('Started 19:00'), findsNWidgets(2));
      expect(find.text('21:00'), findsOneWidget);
      expect(find.text('Bowl game, until 21:00'), findsOneWidget);
      expect(find.text('13:00'), findsOneWidget);
      expect(find.textContaining('PM'), findsNothing);
    });

    testWidgets('gives cards at least 280 and fills the width', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _busyDay),
      );
      final first = tester.getRect(find.byType(EventCard).first);
      expect(first.left, 16);
      expect(first.size, const Size(303, 128));

      await _pump(
        tester,
        const TodayView(),
        size: const Size(250, 800),
        overrides: todayOverrides(events: _busyDay),
      );
      expect(tester.getSize(find.byType(EventCard).first).width, 218);
    });

    testWidgets('makes only the cards that can be seen', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _busyDay),
      );
      expect(find.text('On now 20'), findsOneWidget);
      expect(find.byType(EventCard).evaluate().length, lessThan(40));
    });

    testWidgets('says so if nothing is on now but something comes later',
        (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: [_packers]),
      );
      expect(find.text('On now'), findsOneWidget);
      expect(find.text('Nothing on right now'), findsOneWidget);
      expect(find.text('Later today 1'), findsOneWidget);
      expect(find.textContaining('Tomorrow'), findsNothing);
    });

    testWidgets('shows a title for events without teams', (tester) async {
      final session = SportEvent(
        id: 'session',
        league: League.other,
        title: 'World Championships, Morning Session',
        start: testNow,
        end: testNow.add(const Duration(hours: 3)),
        feeds: [EventFeed(channel: listedChannel(9, 'Event 1'), label: 'Event 1')],
      );
      for (final compact in [false, true]) {
        await _pump(
          tester,
          TodayView(compact: compact),
          overrides: todayOverrides(events: [session]),
        );
        expect(find.text(session.title), findsOneWidget);
        expect(find.text('1 feed'), findsOneWidget);
      }
    });

    testWidgets('keeps its place when it is taken away and comes back',
        (tester) async {
      final isShown = ValueNotifier(true);
      addTearDown(isShown.dispose);
      await _pump(
        tester,
        ValueListenableBuilder(
          valueListenable: isShown,
          builder: (_, shown, _) =>
              shown ? const TodayView(compact: true) : const SizedBox(),
        ),
        size: _phone,
        overrides: todayOverrides(
          events: _busyDay,
          channels: [
            for (var i = 0; i < 8; i++)
              listedChannel(i, 'City News ${'ABCDEFGH'[i]}', isFavorite: true),
          ],
        ),
      );
      ScrollPosition position(Type view) => tester
          .state<ScrollableState>(find
              .descendant(
                of: find.byType(view),
                matching: find.byType(Scrollable),
              )
              .first)
          .position;

      position(CustomScrollView).jumpTo(1000);
      await tester.pump();
      position(ListView).jumpTo(200);
      await tester.pump();
      isShown.value = false;
      await tester.pump();
      isShown.value = true;
      await tester.pump();
      expect(position(CustomScrollView).pixels, 1000);
      expect(position(ListView).pixels, 200);
    });
  });

  group('Where the cards are', () {
    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first)
        .position;

    Finder card(int i) => find.ancestor(
        of: find.text('Visitors $i'), matching: find.byType(EventCard));

    for (final textScale in [1.0, 1.5]) {
      testWidgets('is known without building them, texts x$textScale',
          (tester) async {
        for (final (size, events, channels) in [
          (_pc, _busyDay, 12),
          (_tablet, _busyDay, 1),
          (const Size(646, 500), _busyDay.sublist(20), 7),
          (const Size(368, 700), [_raiders, ..._busyDay.skip(3)], 0),
          (_pc, [for (var i = 0; i < 55; i += 3) _busyDay[i]], 3),
        ]) {
          await _pump(
            tester,
            const TodayView(),
            size: size,
            textScale: textScale,
            overrides: todayOverrides(events: events, channels: [
              for (var i = 0; i < channels; i++)
                listedChannel(i, 'City News', isFavorite: true),
            ]),
          );
          final layout = tester
              .widget<AnchoredList>(find.byType(AnchoredList))
              .layout!(size.width);
          // More would be too far down at the end of the list. Less is only the
          // pixel that the font adds to each of up to five lines.
          final height = position(tester).maxScrollExtent + size.height;
          expect(height - layout.height, inInclusiveRange(0, 5),
              reason: '$size');
        }
      });
    }

    testWidgets('does not change for the pressed one when the player opens',
        (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: TodayView()),
        overrides: [
          ...todayOverrides(events: _busyDay),
          yourChannelsProvider.overrideWith((ref) => [
                for (var i = 0; i < ref.watch(_yourChannels); i++)
                  listedChannel(i, 'City News $i'),
              ]),
        ],
      );
      // Under the heading for tomorrow.
      position(tester).jumpTo(1500);
      await tester.pump();
      final top = tester.getTopLeft(card(42)).dy;
      await tester.tap(card(42));
      await tester.pump();
      expect(_watched(container), [1042]);
      expect(position(tester).pixels, greaterThan(2000));
      expect(tester.getTopLeft(card(42)).dy, moreOrLessEquals(top));

      // A moment later, the channel is one of the user's.
      container.read(_yourChannels.notifier).set(7);
      await tester.pump();
      expect(tester.getTopLeft(card(42)).dy, moreOrLessEquals(top));

      container.read(currentChannelProvider.notifier).select(null);
      await tester.pump();
      expect(tester.getTopLeft(card(42)).dy, moreOrLessEquals(top));
    });

    testWidgets('nor for one that was opened with the keyboard',
        (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: TodayView()),
        overrides: todayOverrides(events: _busyDay),
      );
      position(tester).jumpTo(1300);
      await tester.pump();
      Focus.of(tester.element(find
              .descendant(of: card(42), matching: find.byType(Material))
              .first))
          .requestFocus();
      await tester.pump();
      final top = tester.getTopLeft(card(42)).dy;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(_watched(container), [1042]);
      expect(tester.getTopLeft(card(42)).dy, moreOrLessEquals(top));
    });

    testWidgets('nor for one that was playing until the player closed',
        (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: TodayView()),
        overrides: todayOverrides(events: _busyDay),
      );
      final player = container.read(currentChannelProvider.notifier)
        ..select(_busyDay.first.feeds.first.channel);
      await tester.pump();
      position(tester).jumpTo(1500);
      await tester.pump();
      // From the list next to the video, so nothing is pressed here.
      player.select(_busyDay[27].feeds.first.channel);
      await tester.pump();
      final top = tester.getTopLeft(card(27)).dy;
      player.select(null);
      await tester.pump();
      expect(position(tester).pixels, isNot(moreOrLessEquals(1500)));
      expect(tester.getTopLeft(card(27)).dy, moreOrLessEquals(top));
    });

    testWidgets('does not go by what the league buttons cover',
        (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: TodayView()),
        overrides: todayOverrides(events: _busyDay),
      );
      final edge = tester.getBottomLeft(find.byType(LeagueFilter)).dy;
      double topOf(int i) => tester.getTopLeft(card(i)).dy;
      // The second row begins behind the buttons.
      position(tester).jumpTo(topOf(4) - edge + 20);
      await tester.pump();
      expect(topOf(4), edge - 20);
      final top = topOf(8);
      container
          .read(currentChannelProvider.notifier)
          .select(_busyDay.last.feeds.first.channel);
      await tester.pump();
      expect(topOf(4), lessThan(edge - 20), reason: 'fewer columns');
      expect(topOf(8), moreOrLessEquals(top));
    });

    testWidgets('starts over with another league', (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _busyDay),
      );
      await tester.tap(_filter('NCAAF'));
      await tester.pump();
      await tester.tap(card(13));
      await tester.pump();
      expect(_watched(container), [1013]);
      final top = tester.getTopLeft(card(13)).dy;
      await tester.tap(_filter('All'));
      await tester.pump();
      expect(tester.getTopLeft(card(13)).dy, greaterThan(top));
      expect(position(tester).pixels, 0);

      // The pressed game is gone, and then it is there again.
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(card(0));
      await tester.pump();
      expect(_watched(container), [1013, 1000]);
      for (final league in ['NCAAF', 'All']) {
        await tester.tap(_filter(league));
        await tester.pump();
      }
      expect(card(0).hitTestable(), findsOneWidget);
      expect(position(tester).pixels, 0);
    });
  });

  group('League filter', () {
    testWidgets('offers the leagues that have events', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _events),
      );
      final labels = tester
          .widgetList<Text>(find.descendant(
            of: find.byType(LeagueFilter),
            matching: find.byType(Text),
          ))
          .map((text) => text.data);
      expect(labels, ['All', '4', 'NFL', '2', 'NBA', '1', 'NHL', '1']);
    });

    testWidgets('leaves only the events of the league', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _events),
      );
      await tester.tap(_filter('NBA'));
      await tester.pump();
      expect(find.text('On now 1'), findsOneWidget);
      expect(find.text('Washington Wizards'), findsOneWidget);
      expect(find.text('Las Vegas Raiders'), findsNothing);
      expect(find.textContaining('Later today'), findsNothing);
      expect(
        tester.getSemantics(_filter('NBA')),
        isSemantics(isButton: true, isSelected: true, label: 'NBA\n1'),
      );

      await tester.tap(_filter('NHL'));
      await tester.pump();
      expect(find.text('Nothing on right now'), findsOneWidget);
      expect(find.text('Tomorrow 1'), findsOneWidget);

      await tester.tap(_filter('All'));
      await tester.pump();
      expect(find.byType(EventCard), findsNWidgets(4));
    });

    testWidgets('is not there for a single league', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: [_raiders, _packers]),
      );
      expect(find.byType(LeagueFilter), findsNothing);
    });

    testWidgets('stays on top and starts the list over', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _busyDay),
      );
      final top = tester.getTopLeft(_filter('NCAAF'));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pump();
      expect(find.textContaining('On now'), findsNothing);
      expect(tester.getTopLeft(_filter('NCAAF')), top);

      await tester.tap(_filter('NCAAF'));
      await tester.pump();
      expect(find.text('On now 7').hitTestable(), findsOneWidget);
    });
  });

  group('Opening an event', () {
    for (final compact in [false, true]) {
      testWidgets('plays its first feed, compact: $compact', (tester) async {
        final container = await _pump(
          tester,
          TodayView(compact: compact),
          size: compact ? _phone : _pc,
          overrides: todayOverrides(events: _events),
        );
        expect(find.text('Playing'), findsNothing);
        await tester.tap(find.text('Washington Wizards'));
        await tester.pump();
        expect(_watched(container), [200]);
        expect(find.text('Playing'), findsOneWidget);
      });
    }

    testWidgets('keeps the feed that is on', (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _events),
      );
      container
          .read(currentChannelProvider.notifier)
          .select(_raiders.feeds[2].channel);
      await tester.pump();
      expect(find.text('Playing'), findsOneWidget);
      await tester.tap(find.text('Las Vegas Raiders'));
      await tester.pump();
      expect(_watched(container), isEmpty);
      expect(container.read(currentChannelProvider)?.id, 102);
    });

    testWidgets('leaves a TV channel that has moved on', (tester) async {
      final next = testEvent(
        'Dallas Cowboys',
        'New York Giants',
        start: testNow.subtract(const Duration(minutes: 10)),
        firstChannel: 500,
      );
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(
          events: [_onTv(_raiders, _espn), _onTv(next, _espn)],
        ),
      );
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await tester.tap(find.text('Dallas Cowboys'));
      await tester.pump(kDoubleTapTimeout);
      expect(_watched(container), isEmpty);

      await tester.tap(find.text('Las Vegas Raiders'));
      await tester.pump();
      expect(_watched(container), [100]);
    });

    testWidgets('waits on the TV channel for a game that comes later',
        (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: [_onTv(_packers, _espn)]),
      );
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await tester.tap(find.text('Green Bay Packers'));
      await tester.pump();
      expect(_watched(container), isEmpty);
    });

    testWidgets('ignores the second click of a double click', (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: TodayView()),
        overrides: todayOverrides(events: _busyDay, channels: [_espn]),
      );
      final sixth = tester.getCenter(find.text('Visitors 6'));
      await tester.tapAt(sixth);
      await tester.pump(const Duration(milliseconds: 100));
      final moved =
          tester.getRect(find.widgetWithText(EventCard, 'Visitors 6'));
      expect(moved.contains(sixth), isFalse);
      await tester.tapAt(sixth);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_watched(container), [1006]);

      // Another click opens the game that is there now.
      await tester.pump(kDoubleTapTimeout);
      await tester.tapAt(sixth);
      await tester.pump();
      expect(_watched(container), hasLength(2));
    });

    testWidgets('counts the clicks on games and channels together',
        (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _events, channels: [_espn]),
      );
      await tester.tap(find.text('ESPN'));
      await tester.pump();
      await tester.tap(find.text('Las Vegas Raiders'));
      await tester.pump(kDoubleTapTimeout);
      expect(_watched(container), [1]);

      await tester.tap(find.text('Las Vegas Raiders'));
      await tester.pump();
      await tester.tap(find.text('ESPN'));
      await tester.pump();
      expect(_watched(container), [1, 100]);
    });

    testWidgets('marks only the game that is on the TV channel now',
        (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(
          events: [_onTv(_raiders, _espn), _onTv(_packers, _espn)],
        ),
      );
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      expect(
        find.descendant(
          of: find.widgetWithText(EventCard, 'Las Vegas Raiders'),
          matching: find.text('Playing'),
        ),
        findsOneWidget,
      );
      expect(find.text('Playing'), findsOneWidget);
    });

    for (final compact in [false, true]) {
      testWidgets('works with the keyboard, compact: $compact', (tester) async {
        final heardByScreen = <LogicalKeyboardKey>[];
        final container = await _pump(
          tester,
          Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) heardByScreen.add(event.logicalKey);
              return KeyEventResult.ignored;
            },
            child: TodayView(compact: compact),
          ),
          overrides: todayOverrides(events: [_raiders, _packers]),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final shape = tester
            .widget<Material>(find
                .ancestor(
                  of: find.text('Las Vegas Raiders'),
                  matching: find.byType(Material),
                )
                .first)
            .shape! as RoundedRectangleBorder;
        expect(shape.side.width, 2);

        heardByScreen.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(_watched(container), [100]);
        // It would pause the player there.
        expect(heardByScreen, isEmpty);

        await tester.pump(kDoubleTapTimeout);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(_watched(container), [100, 300]);
      });
    }

    testWidgets('is announced as one button', (tester) async {
      await _pump(
        tester,
        const TodayView(compact: true),
        size: _phone,
        overrides: todayOverrides(events: [_raiders]),
      );
      expect(
        tester.getSemantics(find.text('Las Vegas Raiders')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          label: 'Started 7:00 PM\nLas Vegas Raiders\nTennessee Titans\n'
              'NFL\n6 feeds',
        ),
      );
    });
  });

  group('A row', () {
    for (final (scale, isBeside) in [(1.0, true), (1.5, false)]) {
      testWidgets('leaves room for the names, text scale $scale',
          (tester) async {
        await _pump(
          tester,
          const TodayView(compact: true),
          size: _phone,
          textScale: scale,
          overrides: todayOverrides(events: [_raiders, _packers]),
        );
        final row = find.widgetWithText(EventTile, 'Las Vegas Raiders');
        Rect rectOf(Finder finder) =>
            tester.getRect(find.descendant(of: row, matching: finder));
        final names = rectOf(find.byType(EventNames));
        for (final detail in ['NFL', '6 feeds']) {
          final rect = rectOf(find.text(detail));
          expect(rect.left >= names.right, isBeside);
          expect(rect.bottom <= names.top, !isBeside);
        }
        expect(
          find.text(isBeside ? 'Started\n7:00 PM' : 'Started 7:00 PM'),
          findsOneWidget,
        );
        // The letters of the test font are as wide as high, so the names take
        // all they can get.
        expect(names.width, isBeside ? greaterThan(175) : _phone.width - 32);
      });
    }
  });

  group('Your channels', () {
    for (final compact in [false, true]) {
      testWidgets('shows what is on, compact: $compact', (tester) async {
        final container = await _pump(
          tester,
          TodayView(compact: compact),
          size: compact ? _phone : _pc,
          overrides: todayOverrides(
            events: _events,
            channels: [_espn, _news],
            programs: [_bowlGame],
          ),
        );
        expect(find.text('ESPN'), findsOneWidget);
        expect(find.text('Bowl game, until 9:00 PM'), findsOneWidget);
        expect(find.text('City News'), findsOneWidget);
        expect(find.byType(FractionallySizedBox), findsOneWidget);

        await tester.tap(find.text('ESPN'));
        expect(_watched(container), [1]);
        await tester.pump();
      });
    }

    testWidgets('uses the width if there are few', (tester) async {
      Future<List<Rect>> cards(int count, double width) async {
        final names = 'ABCDEFGHIJKL'.substring(0, count).split('');
        await _pump(
          tester,
          const TodayView(),
          size: Size(width, 900),
          overrides: todayOverrides(channels: [
            for (final (i, name) in names.indexed)
              listedChannel(i, 'City News $name', isFavorite: true),
          ]),
        );
        return [
          for (final name in names)
            tester.getRect(find.widgetWithText(Pressable, 'City News $name')),
        ];
      }

      // As wide as they may get.
      final five = await cards(5, 1920);
      expect(five.map((card) => card.top).toSet(), hasLength(1));
      expect(five.map((card) => card.width).toSet(), {294});
      expect(five.first.left, 16);

      final four = await cards(4, 1110);
      expect(four.map((card) => card.top).toSet(), hasLength(1));
      expect(four.last.right, 1094);

      // No room for all of them in one row.
      final twelve = await cards(12, 1280);
      expect(twelve.map((card) => card.top).toSet(), hasLength(2));
      expect(twelve[5].right, 1264);
    });

    testWidgets('moves the progress on without an animation', (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(channels: [_espn], programs: [_bowlGame]),
      );
      double progress() => tester
          .widget<FractionallySizedBox>(find.byType(FractionallySizedBox))
          .widthFactor!;
      expect(progress(), 0.5);

      container.read(nowProvider.notifier).state =
          testNow.add(const Duration(minutes: 30));
      await tester.pump();
      expect(progress(), 0.75);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('does not repeat the name of the channel', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(
          channels: [listedChannel(1, 'US: RedZone', epgId: 'rz', isFavorite: true)],
          programs: [
            testProgram(
              'rz',
              'RedZone',
              start: testNow,
              end: testNow.add(const Duration(hours: 2)),
            ),
          ],
        ),
      );
      expect(find.text('Until 10:00 PM'), findsOneWidget);
    });

    testWidgets('is hidden without any', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(events: _events),
      );
      expect(find.text('Your channels'), findsNothing);
    });
  });

  group('Without events', () {
    testWidgets('leads to the channels', (tester) async {
      final container = await _pump(
        tester,
        const TodayView(),
        overrides: todayOverrides(channels: [_news]),
      );
      expect(find.text('No games listed right now'), findsOneWidget);
      expect(
        find.textContaining('The channel names in this playlist mention no'),
        findsOneWidget,
      );
      expect(find.textContaining('On now'), findsNothing);
      expect(find.text('City News'), findsOneWidget);

      await tester.tap(find.text('All Channels'));
      expect(container.read(selectedGroupProvider), isNull);
    });

    testWidgets('lets the screen show the channels in its own way',
        (tester) async {
      var calls = 0;
      final container = await _pump(
        tester,
        TodayView(compact: true, onShowAllChannels: () => calls++),
        overrides: todayOverrides(channels: [_news]),
      );
      await tester.tap(find.text('All Channels'));
      expect(calls, 1);
      expect(container.read(selectedGroupProvider), todayFilterKey);
    });

    testWidgets('shows placeholders while they are read', (tester) async {
      final overrides = [
        ...todayOverrides(),
        todayScheduleProvider.overrideWithValue(const AsyncLoading()),
      ];
      await _pump(tester, const TodayView(compact: true), overrides: overrides);
      expect(find.byType(SkeletonList), findsOneWidget);

      for (final (size, scale) in [
        (_pc, 1.0),
        (_pc, 1.5),
        (const Size(330, 600), 1.0),
      ]) {
        await _pump(
          tester,
          const TodayView(),
          size: size,
          textScale: scale,
          overrides: overrides,
        );
        final box = find.descendant(
          of: find.byType(TodaySkeleton),
          matching: find.byType(ShimmerBox),
        );
        final boxes = [
          for (var i = 0; i < box.evaluate().length; i++)
            tester.getRect(box.at(i)),
        ];
        await _pump(
          tester,
          const TodayView(),
          size: size,
          textScale: scale,
          overrides: todayOverrides(events: _busyDay),
        );
        // Nothing moves when the games arrive.
        for (final index in [0, 1]) {
          final card = tester.getRect(find.byType(EventCard).at(index));
          expect(boxes, contains(rectMoreOrLessEquals(card, epsilon: 1)));
        }
      }
    });

    testWidgets('can try again if the channels cannot be read', (tester) async {
      var attempts = 0;
      await _pump(
        tester,
        const TodayView(),
        overrides: [
          todayScheduleProvider.overrideWithValue(const AsyncLoading()),
          channelsProvider.overrideWith((ref) {
            attempts++;
            return Stream<List<Channel>>.error('broken');
          }),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppErrorView), findsOneWidget);
      expect(attempts, 1);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
    });
  });

  group('Pulling down', () {
    Future<_FakeUpdater> pull(WidgetTester tester, {required bool works}) async {
      final updater = _FakeUpdater(works: works);
      await _pump(
        tester,
        const TodayView(compact: true),
        size: _phone,
        overrides: [
          // Too short to scroll.
          ...todayOverrides(events: [_raiders]),
          eventListUpdaterProvider.overrideWithValue(updater),
        ],
      );
      await tester.fling(
        find.text('Las Vegas Raiders'),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      return updater;
    }

    testWidgets('updates the list', (tester) async {
      final updater = await pull(tester, works: true);
      expect(updater.calls, 1);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('says if that failed', (tester) async {
      final updater = await pull(tester, works: false);
      expect(updater.calls, 1);
      expect(
        find.text(
          'Could not update the list. The games may be out of date.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('is not offered on a PC', (tester) async {
      await _pump(
        tester,
        const TodayView(),
        platform: TargetPlatform.windows,
        overrides: todayOverrides(events: _events),
      );
      expect(find.byType(RefreshIndicator), findsNothing);
    });
  });

  group('Search', () {
    final channels = [
      listedChannel(1, 'US: Raiders TV', group: 'Football', epgId: 'rtv'),
      listedChannel(2, 'City News', group: 'News'),
      listedChannel(3, 'NFL 71: No Event Scheduled', group: 'Football'),
      listedChannel(4, 'Football Classics', group: 'Football'),
    ];

    Future<ProviderContainer> search(
      WidgetTester tester,
      String query, {
      bool compact = false,
    }) async {
      final container = await _pump(
        tester,
        SearchResults(compact: compact),
        size: compact ? _phone : _pc,
        overrides: todayOverrides(events: _events, channels: channels),
      );
      container.read(channelSearchQueryProvider.notifier).setQuery(query);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      return container;
    }

    testWidgets('finds games, then channels', (tester) async {
      final container = await search(tester, 'raiders');
      expect(find.text('Games 1'), findsOneWidget);
      // The one of that name and the six that show the game.
      expect(find.text('Channels 7'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Games 1')).dy,
        lessThan(tester.getTopLeft(find.text('Channels 7')).dy),
      );
      expect(find.byType(EventCard), findsOneWidget);
      expect(find.byType(ChannelTile), findsNWidgets(7));

      await tester.tap(find.byType(EventCard));
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(find.text('US: Raiders TV'));
      await tester.pump();
      expect(_watched(container), [100, 1]);

      // The second click of a double click.
      await tester.tap(find.text('NFL 02'));
      await tester.pump();
      expect(_watched(container), [100, 1]);
    });

    testWidgets('uses rows on a phone', (tester) async {
      final container = await search(tester, 'raiders', compact: true);
      expect(find.byType(EventTile), findsOneWidget);
      expect(find.byType(ChannelTile), findsNothing);
      expect(find.text('Football'), findsOneWidget);
      expect(find.byTooltip('Add to Favorites'), findsWidgets);
      await tester.tap(find.text('US: Raiders TV'));
      await tester.pump();
      expect(_watched(container), [1]);
    });

    testWidgets('lists channels that wait for an event last', (tester) async {
      await search(tester, 'football', compact: true);
      expect(find.text('Channels 3'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('NFL 71: No Event Scheduled')).dy,
        greaterThan(tester.getTopLeft(find.text('Football Classics')).dy),
      );
    });

    testWidgets('says on which day a game is', (tester) async {
      await search(tester, 'bruins');
      expect(
        find.descendant(
          of: find.byType(EventCard),
          matching: find.text('Sun 1:00 PM'),
        ),
        findsOneWidget,
      );
      await search(tester, 'bruins', compact: true);
      expect(find.text('Sun\n1:00 PM'), findsOneWidget);
    });

    testWidgets('leaves out the part without results', (tester) async {
      await search(tester, 'city');
      expect(find.text('Channels 1'), findsOneWidget);
      expect(find.textContaining('Games'), findsNothing);
    });

    testWidgets('stays where it was when the player opens', (tester) async {
      final container = await _pump(
        tester,
        const _NextToPlayer(child: SearchResults()),
        overrides: todayOverrides(events: _busyDay),
      );
      container.read(channelSearchQueryProvider.notifier).setQuery('hosts');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      final list = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final layout = tester
          .widget<AnchoredList>(find.byType(AnchoredList))
          .layout!(_pc.width);
      expect(list.maxScrollExtent + _pc.height - layout.height,
          inInclusiveRange(0, 2));

      // A game, and then a channel below all of them.
      for (final (offset, type, name, id) in [
        (600.0, EventCard, 'Visitors 28', 1028),
        (2700.0, ChannelTile, 'Visitors 27', 1027),
      ]) {
        list.jumpTo(offset);
        await tester.pump();
        final card =
            find.ancestor(of: find.text(name), matching: find.byType(type));
        final top = tester.getTopLeft(card).dy;
        await tester.tap(card);
        await tester.pump();
        expect(_watched(container).last, id);
        expect(list.pixels, greaterThan(offset + 200));
        expect(tester.getTopLeft(card).dy, moreOrLessEquals(top));
        container.read(currentChannelProvider.notifier).select(null);
        await tester.pump(kDoubleTapTimeout);
        expect(list.pixels, moreOrLessEquals(offset));
      }
    });

    testWidgets('says if there is nothing', (tester) async {
      await search(tester, 'curling');
      expect(find.text('Nothing found for "curling"'), findsOneWidget);
    });
  });

  group('With long names and large text', () {
    final events = [
      for (var i = 0; i < 12; i++)
        testEvent(
          'Middle Tennessee Blue Raiders $i',
          'Central Connecticut State Blue Devils $i',
          league: League.values[i % League.values.length],
          start: testNow.add(Duration(hours: const [-1, 2, 17][i % 3])),
          feeds: 14,
          firstChannel: 100 + 20 * i,
        ),
      SportEvent(
        id: 'session',
        league: League.other,
        title: '2026/27 World Championships, Day 14 Morning Session Board 1',
        start: testNow,
        end: testNow.add(const Duration(hours: 3)),
        feeds: [EventFeed(channel: listedChannel(9, 'Event 1'), label: 'Event 1')],
      ),
    ];
    final channels = [
      listedChannel(
        1,
        'US: Middle Tennessee Sports Network Alternate Feed',
        group: 'Regional Sports Networks of the United States',
        epgId: 'long',
        isFavorite: true,
      ),
      listedChannel(
        2,
        'Middle Tennessee Educational Access Television',
        isFavorite: true,
      ),
    ];
    final List<EpgProgram> programs = [
      testProgram(
        'long',
        'The Middle Tennessee Coaches Show With Special Guests',
        start: testNow.subtract(const Duration(hours: 1)),
        end: testNow.add(const Duration(hours: 4)),
      ),
    ];

    for (final (name, theme) in [
      ('dark', AppTheme.darkTheme),
      ('light', AppTheme.lightTheme),
    ]) {
      for (final size in [_pc, _tablet, _phone]) {
        final compact = size == _phone;
        final screen = '${size.width.round()}x${size.height.round()}, $name';

        Future<void> scrollThrough(WidgetTester tester) async {
          for (var i = 0; i < 8; i++) {
            await tester.drag(
              find.byType(CustomScrollView),
              Offset(0, -size.height / 2),
            );
            await tester.pump();
          }
        }

        testWidgets('Today fits $screen', (tester) async {
          final container = await _pump(
            tester,
            TodayView(compact: compact),
            size: size,
            textScale: 1.5,
            theme: theme,
            overrides: todayOverrides(
              events: events,
              channels: channels,
              programs: programs,
            ),
          );
          container
              .read(currentChannelProvider.notifier)
              .select(events.first.feeds.first.channel);
          await tester.pump();
          expect(find.text('Playing'), findsOneWidget);
          await scrollThrough(tester);
          expect(find.textContaining('Tomorrow'), findsWidgets);
        });

        testWidgets('Search fits $screen', (tester) async {
          final container = await _pump(
            tester,
            SearchResults(compact: compact),
            size: size,
            textScale: 1.5,
            theme: theme,
            overrides: todayOverrides(
              events: events,
              channels: channels,
              programs: programs,
            ),
          );
          container
              .read(channelSearchQueryProvider.notifier)
              .setQuery('tennessee');
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();
          expect(find.text('Games 12'), findsOneWidget);
          await scrollThrough(tester);
        });

        testWidgets('is readable and easy to hit, $screen', (tester) async {
          final container = await _pump(
            tester,
            TodayView(compact: compact),
            size: size,
            theme: theme,
            overrides: todayOverrides(
              events: _events,
              channels: [_espn, _news],
              programs: [_bowlGame],
            ),
          );
          container
              .read(currentChannelProvider.notifier)
              .select(_raiders.feeds.first.channel);
          await tester.pump();
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        });
      }
    }
  });
}
