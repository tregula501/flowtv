import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/core/themes/flow_colors.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram, Playlist, PlaylistType;
import 'package:flowtv/domain/entities/guide.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/guide_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flowtv/presentation/screens/home/guide_view.dart';
import 'package:flowtv/presentation/widgets/common/skeleton.dart';
import 'package:flowtv/presentation/widgets/guide/grid_steps.dart';
import 'package:flowtv/presentation/widgets/guide/guide_actions.dart';
import 'package:flowtv/presentation/widgets/guide/guide_details.dart';
import 'package:flowtv/presentation/widgets/guide/guide_grid.dart';
import 'package:flowtv/presentation/widgets/guide/guide_list.dart';
import 'package:flowtv/presentation/widgets/guide/guide_toolbar.dart';
import 'package:flowtv/presentation/widgets/today/event_tile.dart';
import 'package:flowtv/presentation/widgets/today/league_filter.dart';
import 'package:flowtv/presentation/widgets/today/your_channels.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/guide_view_fixtures.dart';
import '../helpers/today_fixtures.dart';

const _pc = Size(1280, 800);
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

/// Downloads for a second.
class _FakeEpgManager extends Fake implements EpgManager {
  _FakeEpgManager(this._ref);

  final Ref _ref;
  int calls = 0;
  bool works = true;

  @override
  Future<void> fetchEpg() async {
    calls++;
    final loading = _ref.read(epgLoadingProvider.notifier)..setLoading(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    loading.setLoading(false);
    if (!works) throw Exception('No answer');
  }
}

/// A clock that only moves when it is told to.
class _Clock extends NowNotifier {
  _Clock(this._start);

  final DateTime _start;

  @override
  DateTime build() => _start;

  @override
  void update() {}

  void moveTo(DateTime time) => state = time;
}

Playlist _playlist({String? epgUrl = 'http://example.com/guide.xml'}) =>
    Playlist(
      id: 1,
      name: 'My playlist',
      url: 'http://example.com/list.m3u',
      epgUrl: epgUrl,
      type: PlaylistType.m3u,
      channelCount: 1,
      isActive: true,
      createdAt: testNow,
      sortOrder: 0,
    );

/// With [channels], the stations are not given but found by the real providers.
Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget view, {
  AsyncValue<List<GuideStation>>? stations,
  Stream<List<Channel>>? channels,
  List<EpgProgram>? programs,
  FakeEpgRepository? repository,
  List<SportEvent> events = const [],
  Playlist? playlist,
  DateTime? now,
  Duration length = const Duration(days: 3),
  Size size = _phone,
  double textScale = 1,
  ThemeData? theme,
  TargetPlatform platform = TargetPlatform.android,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final listed = stations ?? AsyncData(_stations);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      nowProvider.overrideWith(() => _Clock(now ?? testNow)),
      channelsProvider.overrideWith((ref) =>
          channels ?? Stream.value(channelsOf(listed.value ?? const []))),
      sportEventsProvider.overrideWithValue(AsyncData(events)),
      finishedChannelIdsProvider.overrideWithValue(const {}),
      activePlaylistProvider.overrideWithValue(playlist ?? _playlist()),
      watchControllerProvider.overrideWith(_FakeWatchController.new),
      playerControllerProvider.overrideWith(OnAirPlayer.new),
      epgManagerProvider.overrideWith(_FakeEpgManager.new),
      if (channels == null)
        ...guideOverrides(
          stations: listed,
          programs: programs ?? _programs,
          repository: repository,
          from: now,
          length: length,
        )
      else ...[
        playlistsProvider.overrideWith((ref) => Stream.value([_playlist()])),
        guideChangesProvider.overrideWith(FakeGuideChanges.new),
        epgRepositoryProvider
            .overrideWithValue(FakeEpgRepository(programs ?? _programs)),
      ],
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
  await tester.pump();
  return container;
}

List<int> _watched(ProviderContainer container) =>
    (container.read(watchControllerProvider) as _FakeWatchController).watched;

Future<void> _moveClock(
  WidgetTester tester,
  ProviderContainer container,
  DateTime time,
) async {
  (container.read(nowProvider.notifier) as _Clock).moveTo(time);
  await tester.pump();
  await tester.pump();
}

DateTime _at(int hour, [int minute = 0]) =>
    DateTime(2026, 12, 26, hour, minute);

final _espn = testStation(10, 'US: ESPN');
final _tennis = testStation(
  20,
  'Tennis Channel (A)',
  others: ['Tennis Channel (B)', 'Tennis Channel (C)'],
);
final _movies = testStation(30, 'Classic Movies', group: 'Movies');
final _news = testStation(40, 'City News', group: 'News', isFavorite: true);

/// Nothing is listed for the last but one of them this evening.
final _stations = [_news, _movies, _espn, _tennis];

final _bowlGame = testProgram(
  'station10',
  'College Football',
  start: _at(19),
  end: _at(23),
  description: 'Two teams meet in the last game of their season.',
);
final _programs = [
  _bowlGame,
  testProgram('station10', 'SportsCenter', start: _at(23), end: _at(24)),
  testProgram('station20', 'Tennis Classics', start: _at(18), end: _at(21)),
  testProgram('station20', 'Center Court', start: _at(21), end: _at(24)),
  testProgram('station30', 'Casablanca', start: _at(34), end: _at(36)),
  testProgram('station40', 'Evening News', start: _at(20), end: _at(20, 30)),
  testProgram('station40', 'Weather', start: _at(20, 30), end: _at(22)),
  // Sunday evening
  testProgram('station10', 'Sunday Countdown', start: _at(43), end: _at(45)),
  testProgram('station30', 'The Third Man', start: _at(43, 30), end: _at(46)),
];

Finder _row(GuideStation station) => find.ancestor(
      of: find.text(station.name),
      matching: find.byType(Pressable),
    );

Finder _inRow(GuideStation station, String text) =>
    find.descendant(of: _row(station), matching: find.text(text));

/// The names of the stations from top to bottom.
List<String> _order(WidgetTester tester) {
  final names = [
    for (final station in _stations)
      if (find.text(station.name).evaluate().isNotEmpty) station.name,
  ];
  double top(String name) => tester.getTopLeft(find.text(name)).dy;
  return names..sort((a, b) => top(a).compareTo(top(b)));
}

Finder _time(String label) => find.widgetWithText(FilterButton, label);

/// Presses a button of the toolbar, which may have to be scrolled there.
Future<void> _goTo(WidgetTester tester, String label) async {
  await tester.ensureVisible(_time(label));
  await tester.pump();
  await tester.tap(_time(label));
  await tester.pump();
  await tester.pump();
}

/// Until something has opened or closed.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

bool _isSelected(WidgetTester tester, String label) =>
    tester.widget<FilterButton>(_time(label)).isSelected;

bool _isEnabled(WidgetTester tester, String tooltip) =>
    tester
        .widget<IconButton>(find.ancestor(
            of: find.byTooltip(tooltip), matching: find.byType(IconButton)))
        .onPressed !=
    null;

final _details = find.text('Watch ESPN now');

void main() {
  group('states', () {
    testGuide('loading looks like the guide', (tester) async {
      for (final (compact, size, hasTable) in [
        (true, _phone, false),
        (false, _pc, true),
        (false, const Size(559, 800), false),
      ]) {
        await _pump(
          tester,
          GuideView(compact: compact),
          size: size,
          stations: const AsyncLoading(),
        );
        final skeleton =
            tester.widget<GuideSkeleton>(find.byType(GuideSkeleton));
        expect(skeleton.hasTable, hasTable);
        expect(find.byType(SkeletonList), findsNWidgets(hasTable ? 0 : 1));
        expect(find.byType(GuideToolbar), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testGuide('an error can be tried again', (tester) async {
      var reads = 0;
      final container = await _pump(
        tester,
        const GuideView(),
        stations: AsyncError(Exception('Broken'), StackTrace.empty),
      );
      container.listen(channelsProvider, (_, _) => reads++);
      await tester.pump();
      reads = 0;
      expect(find.text('Failed to load TV guide data.'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(reads, greaterThan(0));
      expect(
        (container.read(guideChangesProvider.notifier) as FakeGuideChanges)
            .reloads,
        1,
      );
    });

    testGuide('without a guide there is a button to get it', (tester) async {
      final container = await _pump(
        tester,
        const GuideView(),
        size: _pc,
        stations: const AsyncData([]),
      );
      expect(find.text("TV Guide hasn't loaded yet"), findsOneWidget);
      expect(find.byType(GuideToolbar), findsNothing);
      final button = find.text('Update the TV guide');
      await tester.tap(button);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      final manager = container.read(epgManagerProvider) as _FakeEpgManager;
      expect(manager.calls, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      manager.works = false;
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        find.text(
            'Could not update the TV guide. The programs may be out of date.'),
        findsOneWidget,
      );
    });

    testGuide('says so if there is no address to load it from',
        (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        stations: const AsyncData([]),
        playlist: _playlist(epgUrl: null),
      );
      await tester.tap(find.text('Update the TV guide'));
      await tester.pump();
      expect(find.textContaining('no address for a TV guide'), findsOneWidget);
      expect(
          (container.read(epgManagerProvider) as _FakeEpgManager).calls, 0);
    });

    testGuide('is a table where there is room for one', (tester) async {
      for (final (compact, width, hasTable) in [
        (false, 560.0, true),
        (false, 559.0, false),
        (true, 844.0, false),
      ]) {
        await _pump(
          tester,
          GuideView(compact: compact),
          size: Size(width, 700),
        );
        expect(find.byType(GuideGrid), findsNWidgets(hasTable ? 1 : 0));
        expect(find.byType(GuideList), findsNWidgets(hasTable ? 0 : 1));
      }
    });
  });

  group('toolbar', () {
    testGuide('goes to the evenings and back to now', (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        size: const Size(844, 390),
        now: _at(18),
      );
      expect(_isSelected(tester, 'Now'), isTrue);
      final labels = ['Tonight 8:00 PM', 'Sun 8:00 PM', 'Mon 8:00 PM'];
      for (final label in labels) {
        expect(_isSelected(tester, label), isFalse, reason: label);
      }

      await _goTo(tester, 'Sun 8:00 PM');
      await tester.pump();
      expect(container.read(guideTimeProvider), DateTime(2026, 12, 27, 20));
      expect(_isSelected(tester, 'Sun 8:00 PM'), isTrue);
      expect(_isSelected(tester, 'Now'), isFalse);

      await _goTo(tester, 'Now');
      await tester.pump();
      expect(container.read(guideTimeProvider), isNull);
      expect(_isSelected(tester, 'Now'), isTrue);
    });

    testGuide('offers no evening without a program', (tester) async {
      for (final (length, evenings) in const [
        (Duration(hours: 2, minutes: 30), <String>[]),
        (Duration(hours: 2, minutes: 31), ['Tonight 8:00 PM']),
        (Duration(hours: 27), ['Tonight 8:00 PM', 'Sun 8:00 PM']),
      ]) {
        // The guide begins half an hour before.
        await _pump(tester, const GuideView(compact: true),
            now: _at(18), length: length);
        final buttons =
            tester.widgetList<FilterButton>(find.byType(FilterButton));
        expect([for (final button in buttons) button.label],
            ['Now', ...evenings]);
      }
    });

    testGuide('leaves out this evening when it has begun', (tester) async {
      await _pump(tester, const GuideView(compact: true), now: _at(19, 40));
      expect(_time('Tonight 8:00 PM'), findsNothing);
      expect(_time('Sun 8:00 PM'), findsOneWidget);
    });

    testGuide('says which time is shown until it has come', (tester) async {
      for (final view in [const GuideView(compact: true), const GuideView()]) {
        final container =
            await _pump(tester, view, size: const Size(844, 390), now: _at(18));
        await _goTo(tester, 'Tonight 8:00 PM');
        await _settle(tester);
        // From 7:30 on it is not offered any more.
        await _moveClock(tester, container, _at(19, 40));
        expect(
          [
            for (final button in tester.widgetList<FilterButton>(
                find.descendant(
                    of: find.byType(GuideToolbar),
                    matching: find.byType(FilterButton))))
              (button.label, button.isSelected),
          ],
          [
            ('Now', false),
            ('Tonight 8:00 PM', true),
            ('Sun 8:00 PM', false),
            ('Mon 8:00 PM', false),
          ],
        );
        await _goTo(tester, 'Now');
        await _settle(tester);
        expect(_time('Tonight 8:00 PM'), findsNothing);
      }
    });

    testGuide('returns to now when the chosen time has come',
        (tester) async {
      final container =
          await _pump(tester, const GuideView(compact: true), now: _at(18));
      await _goTo(tester, 'Tonight 8:00 PM');
      await tester.pump();
      await _moveClock(tester, container, _at(20));
      expect(_isSelected(tester, 'Now'), isTrue);
      expect(_time('Tonight 8:00 PM'), findsNothing);
    });

    testGuide('returns to now also while the guide is not shown',
        (tester) async {
      final container =
          await _pump(tester, const GuideView(compact: true), now: _at(18));
      final page = tester.widget(find.byType(UncontrolledProviderScope));
      await _goTo(tester, 'Tonight 8:00 PM');
      // A phone shows nothing but the player.
      await tester.pumpWidget(const SizedBox());
      (container.read(nowProvider.notifier) as _Clock).moveTo(_at(20, 40));
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpWidget(page);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_isSelected(tester, 'Now'), isTrue);
      expect(_inRow(_news, 'Weather'), findsOneWidget);
    });

    testGuide('shows all of the chosen time', (tester) async {
      await _pump(
        tester,
        const GuideView(compact: true),
        size: const Size(360, 640),
        now: _at(18),
      );
      final times = find.descendant(
        of: find.byType(GuideToolbar),
        matching: find.byType(SingleChildScrollView),
      );
      // Half hidden behind the menu.
      final button = tester.getRect(_time('Tonight 8:00 PM'));
      expect(button.right, greaterThan(tester.getRect(times).right));
      await tester.tapAt(button.centerLeft + const Offset(8, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(_isSelected(tester, 'Tonight 8:00 PM'), isTrue);
      final chosen = tester.getCenter(_time('Tonight 8:00 PM'));
      expect(tester.getRect(times).contains(chosen), isTrue);
    });

    testGuide('tells the table when the chosen time is pressed again',
        (tester) async {
      final container =
          await _pump(tester, const GuideView(compact: true), now: _at(18));
      final heard = <DateTime?>[];
      container.listen(guideTimeProvider, (_, time) => heard.add(time));
      await _goTo(tester, 'Now');
      await tester.pump(const Duration(seconds: 1));
      expect(heard.last, isNull);
      expect(heard, isNotEmpty);

      heard.clear();
      await _goTo(tester, 'Tonight 8:00 PM');
      await tester.pump(const Duration(seconds: 1));
      expect(heard, [_at(20)]);
      heard.clear();
      await _goTo(tester, 'Tonight 8:00 PM');
      await tester.pump();
      expect(heard.last, _at(20));
      expect(heard.length, greaterThan(1));
    });

    testGuide('moves a table by what fits on the screen', (tester) async {
      final container = await _pump(tester, const GuideView(), size: _pc);
      expect(container.read(guideStepProvider), 0);
      await tester.tap(find.byTooltip('Later'));
      await tester.tap(find.byTooltip('Later'));
      expect(container.read(guideStepProvider), 2);
      await tester.tap(find.byTooltip('Earlier'));
      expect(container.read(guideStepProvider), 1);
      await tester.pump(const Duration(seconds: 1));

      for (final (view, size) in [
        (const GuideView(), const Size(600, 800)),
        (const GuideView(compact: true), const Size(844, 390)),
      ]) {
        await _pump(tester, view, size: size);
        expect(find.byTooltip('Later'), findsNothing);
        expect(find.byTooltip('Earlier'), findsNothing);
      }
    });

    testGuide('shows a time as chosen only while the table is there',
        (tester) async {
      Future<ProviderContainer> show({required bool hasTable}) => _pump(
            tester,
            GuideToolbar(hasTable: hasTable),
            size: _pc,
            now: _at(18),
          );
      final table = Object();
      void moveTable(ProviderContainer container, {required bool isAway}) =>
          container.read(guideStandProvider.notifier).report(table, (
            isAtChosenTime: !isAway,
            canGoEarlier: true,
            canGoLater: true,
          ));

      final container = await show(hasTable: true);
      for (final label in ['Now', 'Sun 8:00 PM']) {
        moveTable(container, isAway: false);
        await _goTo(tester, label);
        expect(_isSelected(tester, label), isTrue);
        moveTable(container, isAway: true);
        await tester.pump();
        expect(_isSelected(tester, label), isFalse, reason: label);
      }

      // A list cannot be moved away.
      moveTable(await show(hasTable: false), isAway: true);
      await tester.pump();
      expect(_isSelected(tester, 'Now'), isTrue);
    });

    testGuide('does not go on at the ends of the guide', (tester) async {
      final container = await _pump(
        tester,
        const GuideToolbar(hasTable: true),
        size: _pc,
        platform: TargetPlatform.windows,
      );
      final table = Object();
      Future<void> stand({
        required bool canGoEarlier,
        required bool canGoLater,
      }) async {
        container.read(guideStandProvider.notifier).report(table, (
          isAtChosenTime: false,
          canGoEarlier: canGoEarlier,
          canGoLater: canGoLater,
        ));
        await tester.pump();
      }

      await stand(canGoEarlier: false, canGoLater: true);
      expect(_isEnabled(tester, 'Earlier'), isFalse);
      expect(_isEnabled(tester, 'Later'), isTrue);
      await stand(canGoEarlier: true, canGoLater: false);
      expect(_isEnabled(tester, 'Earlier'), isTrue);
      expect(_isEnabled(tester, 'Later'), isFalse);

      // The keyboard stays on a button that has brought the table to the end.
      // On any other one, the next press would do something else.
      Focus.of(tester.element(find.byIcon(Icons.chevron_left))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(container.read(guideStepProvider), -1);
      final focused = FocusManager.instance.primaryFocus;
      await stand(canGoEarlier: false, canGoLater: true);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, focused);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(guideStepProvider), -1);
    });

    testGuide('brings a table back that was moved away', (tester) async {
      await _pump(tester, const GuideView(), size: _pc);
      double place() => tester.getTopLeft(find.text('Weather')).dx;
      final atFirst = place();
      await tester.tap(find.byTooltip('Earlier'));
      await _settle(tester);
      expect(_isEnabled(tester, 'Earlier'), isFalse);
      await tester.drag(find.byType(GuideGrid), const Offset(-150, 0));
      await _settle(tester);
      expect(place(), lessThan(atFirst - 50));

      expect(_isSelected(tester, 'Now'), isFalse);
      await _goTo(tester, 'Now');
      await _settle(tester);
      expect(place(), moreOrLessEquals(atFirst, epsilon: 1));
      expect(_isSelected(tester, 'Now'), isTrue);

      await tester.tap(find.byTooltip('Later'));
      await _settle(tester);
      expect(find.text('Weather').hitTestable(), findsNothing);
    });

    testGuide('has a menu with the categories and their stations',
        (tester) async {
      final container = await _pump(tester, const GuideView(compact: true));
      final button = find.widgetWithIcon(OutlinedButton, Icons.arrow_drop_down);
      Finder onButton(String text) =>
          find.descendant(of: button, matching: find.text(text));
      expect(onButton('All stations'), findsOneWidget);
      expect(onButton('4'), findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final choices = [
        'All stations 4',
        'Favorites 1',
        'US Sports 2',
        'Movies 1',
        'News 1',
      ];
      for (final choice in choices) {
        expect(find.text(choice), findsOneWidget, reason: choice);
      }

      await tester.tap(find.text('US Sports 2'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(guideFilterProvider), 'US Sports');
      expect(onButton('US Sports'), findsOneWidget);
      expect(onButton('2'), findsOneWidget);
      expect(_order(tester), ['ESPN', 'Tennis Channel']);

      // "All" has no key, just like a menu that was closed.
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(const Offset(5, 800));
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(guideFilterProvider), 'US Sports');
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('All stations 4'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(guideFilterProvider), isNull);
    });

    testGuide('shows all stations when nothing is left of a category',
        (tester) async {
      for (final (choice, stations) in [
        // The last star was removed.
        ('Favorites 1', [_movies, _espn, _tennis]),
        // Another playlist, or a refresh of this one.
        ('News 1', [_movies, _espn]),
      ]) {
        for (final isShown in [true, false]) {
          final reason = '$choice, shown: $isShown';
          final channels = StreamController<List<Channel>>()
            ..add(channelsOf(_stations));
          final isOpen = ValueNotifier(true);
          final container = await _pump(
            tester,
            ValueListenableBuilder(
              valueListenable: isOpen,
              builder: (_, isOpen, _) => isOpen
                  ? const GuideView(compact: true)
                  : const SizedBox(),
            ),
            channels: channels.stream,
          );
          // Other parts of the app always do.
          container.listen(channelsProvider, (_, _) {});
          await tester.pump();
          await tester.tap(find.byIcon(Icons.arrow_drop_down));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.text(choice));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(_order(tester), ['City News'], reason: reason);

          isOpen.value = isShown;
          await tester.pump(const Duration(seconds: 1));
          channels.add(channelsOf(stations));
          await tester.pump(const Duration(seconds: 1));
          isOpen.value = true;
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull, reason: reason);
          expect(container.read(guideFilterProvider), isNull, reason: reason);
          expect(_order(tester).toSet(),
              {for (final station in stations) station.name},
              reason: reason);
          expect(find.text('All stations'), findsOneWidget, reason: reason);
          unawaited(channels.close());
        }
      }
    });

    testGuide('has no menu without a choice', (tester) async {
      GuideStation withoutGroup(int id) => GuideStation(
            guideId: 'station$id',
            channels: [listedChannel(id, 'Station $id', epgId: 'station$id')],
          );
      await _pump(
        tester,
        const GuideView(compact: true),
        stations: AsyncData([withoutGroup(1), withoutGroup(2)]),
      );
      expect(find.byIcon(Icons.arrow_drop_down), findsNothing);
      expect(find.text('Station 1'), findsOneWidget);
    });

    testGuide('leaves room for the times next to a long category',
        (tester) async {
      await _pump(
        tester,
        const GuideView(compact: true),
        size: const Size(360, 640),
        textScale: 1.5,
        stations: AsyncData([
          testStation(1, 'One', group: 'Entertainment and lifestyle, all day'),
          testStation(2, 'Two', group: 'Movies'),
        ]),
        overrides: [
          guideFilterProvider.overrideWith(() =>
              _Filter('Entertainment and lifestyle, all day')),
        ],
      );
      expect(tester.takeException(), isNull);
      final menu = find.widgetWithIcon(OutlinedButton, Icons.arrow_drop_down);
      expect(tester.getRect(menu).right, lessThanOrEqualTo(344));
      expect(tester.getRect(_time('Now')).right,
          lessThan(tester.getRect(menu).left));
    });
  });

  group('list', () {
    testGuide('says what is on now and what comes next', (tester) async {
      await _pump(tester, const GuideView(compact: true));
      for (final text in [
        'College Football',
        '7:00 PM to 11:00 PM',
        'Next: SportsCenter',
        ' 11:00 PM',
      ]) {
        expect(_inRow(_espn, text), findsOneWidget, reason: text);
      }
      expect(tester.getSize(_row(_espn)).height, greaterThanOrEqualTo(72));
      // An hour of four.
      final progress = tester.widget<FractionallySizedBox>(find.descendant(
        of: _row(_espn),
        matching: find.byType(FractionallySizedBox),
      ));
      expect(progress.widthFactor, 0.25);
      expect(find.byTooltip('Watch ESPN'), findsOneWidget);
      expect(find.textContaining(RegExp('live', caseSensitive: false)),
          findsNothing);
    });

    testGuide('lists stations without a program last, and pale',
        (tester) async {
      await _pump(tester, const GuideView(compact: true));
      expect(_order(tester),
          ['City News', 'ESPN', 'Tennis Channel', 'Classic Movies']);
      expect(_inRow(_movies, 'Nothing listed at this time'), findsOneWidget);
      expect(_inRow(_movies, 'Next: Casablanca'), findsOneWidget);
      expect(_inRow(_movies, ' Sun 10:00 AM'), findsOneWidget);
      double opacityOf(GuideStation station) => tester
          .widget<Opacity>(find.descendant(
              of: _row(station), matching: find.byType(Opacity)))
          .opacity;
      expect(opacityOf(_movies), lessThan(1));
      expect(opacityOf(_espn), 1);

      // They can still be watched.
      expect(find.byTooltip('Watch Classic Movies'), findsOneWidget);
    });

    testGuide('shows a later time', (tester) async {
      final container = await _pump(tester, const GuideView(compact: true));
      await _goTo(tester, 'Sun 8:00 PM');
      await tester.pump();
      await tester.pump();
      expect(_inRow(_espn, 'Sunday Countdown'), findsOneWidget);
      expect(_inRow(_movies, 'The Third Man'), findsOneWidget);
      expect(_order(tester),
          ['Classic Movies', 'ESPN', 'City News', 'Tennis Channel']);
      expect(find.byType(FractionallySizedBox), findsNothing);
      expect(find.byTooltip('About this program'), findsNWidgets(2));

      await tester.tap(_row(_espn));
      await tester.pump();
      expect(_details, findsOneWidget);
      expect(_watched(container), isEmpty);
    });

    testGuide('shows a program that is on now as such at a later time',
        (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        now: _at(19, 10),
      );
      await _goTo(tester, 'Tonight 8:00 PM');
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip('Watch ESPN'), findsOneWidget);
      expect(
        find.descendant(
            of: _row(_news), matching: find.byType(FractionallySizedBox)),
        findsNothing,
      );
      await tester.tap(_row(_espn));
      expect(_watched(container), [_espn.channel.id]);
    });

    testGuide('follows the clock without moving the stations',
        (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        now: _at(20, 10),
      );
      final before = _order(tester);
      expect(_inRow(_news, 'Evening News'), findsOneWidget);

      await _moveClock(tester, container, _at(20, 30));
      expect(_inRow(_news, 'Weather'), findsOneWidget);
      expect(_order(tester), before);

      // Its last program is over.
      await _moveClock(tester, container, _at(21, 59));
      final places = {
        for (final station in _stations)
          station.name: tester.getRect(_row(station)),
      };
      await _pumpUntilOver(tester, container);
      expect(_inRow(_news, 'Nothing listed at this time'), findsOneWidget);
      expect(
        {
          for (final station in _stations)
            station.name: tester.getRect(_row(station)),
        },
        places,
      );
    });

    testGuide('puts them in order again when a time is chosen',
        (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        now: _at(20, 10),
      );
      await _pumpUntilOver(tester, container);
      await _goTo(tester, 'Now');
      await tester.pump();
      await tester.pump();
      expect(_order(tester).take(2), ['ESPN', 'Tennis Channel']);
    });

    testGuide('has its stations while the programs are read',
        (tester) async {
      final repository = FakeEpgRepository(_programs)
        ..gate = Completer<void>();
      await _pump(
        tester,
        const GuideView(compact: true),
        repository: repository,
      );
      expect(find.text('ESPN'), findsOneWidget);
      expect(find.text('Nothing listed at this time'), findsNothing);
      expect(find.byType(ShimmerBox), findsNWidgets(_stations.length));
      final size = tester.getSize(_row(_espn));

      repository.gate!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('College Football'), findsOneWidget);
      expect(find.byType(ShimmerBox), findsNothing);
      expect(tester.getSize(_row(_espn)), size);
    });

    testGuide('can be read again after an error', (tester) async {
      final repository = FakeEpgRepository(_programs)..isBroken = true;
      await _pump(
        tester,
        const GuideView(compact: true),
        repository: repository,
      );
      expect(find.text('Failed to load TV guide data.'), findsOneWidget);
      expect(find.byType(GuideToolbar), findsOneWidget);
      repository.isBroken = false;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('College Football'), findsOneWidget);
    });

    testGuide('names a game by its teams', (tester) async {
      final game = testEvent('Las Vegas Raiders', 'Tennessee Titans',
          start: _at(19), firstChannel: 100);
      await _pump(
        tester,
        const GuideView(compact: true),
        programs: [
          testProgram('station10', 'NFL Football',
              start: _at(19),
              end: _at(23),
              description: 'The Raiders visit the Titans.'),
        ],
        events: [
          SportEvent(
            id: game.id,
            league: game.league,
            teams: game.teams,
            title: game.title,
            start: game.start,
            end: game.end,
            feeds: [
              EventFeed(
                  channel: _espn.channel, label: 'ESPN', isNetwork: true),
            ],
          ),
        ],
      );
      expect(_inRow(_espn, 'Raiders at Titans'), findsOneWidget);
      await tester.longPress(_row(_espn));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('NFL Football'), findsOneWidget);
    });

    testGuide('marks the station that is on', (tester) async {
      for (final (theme, colors) in [
        (AppTheme.darkTheme, FlowColors.dark),
        (AppTheme.lightTheme, FlowColors.light),
      ]) {
        final container =
            await _pump(tester, const GuideView(compact: true), theme: theme);
        // Any of its channels.
        container
            .read(currentChannelProvider.notifier)
            .select(_tennis.channels.last);
        await tester.pump();
        expect(tester.widget<Pressable>(_row(_tennis)).isSelected, isTrue);
        expect(tester.widget<Pressable>(_row(_espn)).isSelected, isNull);
        final fill = tester.widget<Material>(
            find.ancestor(of: _row(_tennis), matching: find.byType(Material)).first);
        expect(fill.color, colors.selected);
        // It is on already, so there is nothing to play.
        expect(find.byTooltip('Watch Tennis Channel'), findsNothing);
        await tester.tap(find.byTooltip('About this program'));
        await tester.pump();
        expect(find.text('Channels with this program'), findsOneWidget);
      }
    });

    testGuide('makes only the rows that can be seen, and keeps its place',
        (tester) async {
      final stations = [
        for (var i = 0; i < 5000; i++) testStation(i, 'Station $i'),
      ];
      final repository = FakeEpgRepository([
        for (var i = 0; i < 5000; i++)
          testProgram('station$i', 'Program $i', start: _at(19), end: _at(23)),
      ]);
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        stations: AsyncData(stations),
        repository: repository,
      );
      expect(find.byType(ChannelLogo).evaluate().length, lessThan(20));
      ScrollPosition position() => tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(GuideList),
            matching: find.byType(Scrollable),
          ))
          .position;
      position().jumpTo(position().maxScrollExtent);
      await tester.pump();
      expect(find.text('Program 4999'), findsOneWidget);

      position().jumpTo(90000);
      await tester.pump();
      await _goTo(tester, 'Sun 8:00 PM');
      await tester.pump();
      await tester.pump();
      expect(position().pixels, 90000);

      container.read(guideTimeProvider.notifier).goTo(null);
      container.read(guideFilterProvider.notifier).select('US Sports');
      await tester.pump();
      expect(position().pixels, 0, reason: 'another list');
    });

    testGuide('starts at the top for another playlist', (tester) async {
      List<GuideStation> stationsOf(int playlist) => [
            for (var i = 0; i < 40; i++)
              GuideStation(guideId: 'station$i', channels: [
                listedChannel(playlist * 100 + i, 'Station $i',
                        epgId: 'station$i')
                    .copyWith(playlistId: playlist),
              ]),
          ];
      final channels = StreamController<List<Channel>>()
        ..add(channelsOf(stationsOf(1)));
      await _pump(
        tester,
        const GuideView(compact: true),
        channels: channels.stream,
        programs: [
          for (var i = 0; i < 40; i++)
            testProgram('station$i', 'Program $i', start: _at(19), end: _at(23)),
        ],
      );
      await tester.pump();
      ScrollPosition position() => tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(GuideList),
            matching: find.byType(Scrollable),
          ))
          .position;
      Future<void> switchTo(int playlist) async {
        channels.add(channelsOf(stationsOf(playlist)));
        await tester.pump();
        await tester.pump();
      }

      position().jumpTo(1000);
      await tester.pump();
      // A channel was watched, or the playlist refreshed.
      await switchTo(1);
      expect(position().pixels, 1000);
      await switchTo(2);
      expect(position().pixels, 0);
      await switchTo(1);
      expect(position().pixels, 1000);
      unawaited(channels.close());
    });

    testGuide('works with the keyboard', (tester) async {
      final container = await _pump(
        tester,
        const GuideView(compact: true),
        platform: TargetPlatform.windows,
      );
      bool isIn(Type type) {
        var found = false;
        FocusManager.instance.primaryFocus!.context!
            .visitAncestorElements((element) {
          found = found || element.widget.runtimeType == type;
          return !found;
        });
        return found;
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(isIn(GuideToolbar), isTrue);
      for (var i = 0; i < 20 && !isIn(GuideList); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(isIn(GuideList), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(_watched(container), [_news.channel.id]);
      await tester.pump(const Duration(seconds: 1));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(_watched(container), [_news.channel.id, _espn.channel.id]);
    });

    testGuide('screen readers get each row as one button', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, const GuideView(compact: true));
      expect(
        tester.getSemantics(_row(_espn)),
        isSemantics(
          label: 'ESPN\nCollege Football\n7:00 PM to 11:00 PM\n'
              'Next: SportsCenter\n 11:00 PM',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      final unnamed = <SemanticsNode>[];
      bool visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.hasAction(SemanticsAction.tap) &&
            data.label.isEmpty &&
            data.tooltip.isEmpty) {
          unnamed.add(node);
        }
        node.visitChildren(visit);
        return true;
      }

      visit(tester.getSemantics(find.byType(Scaffold)));
      expect(unnamed, isEmpty);
      semantics.dispose();
    });
  });

  group('table and list', () {
    // An upright tablet, without the player and with it.
    const table = Size(576, 1200);
    const list = Size(368, 1200);

    final stations = [
      for (var i = 0; i < 60; i++) testStation(100 + i, 'TV $i'),
    ];

    /// Every fifth station has nothing now, and comes last in the list.
    FakeEpgRepository repository() => FakeEpgRepository([
          for (var i = 0; i < 60; i++)
            testProgram('station${100 + i}', 'Program $i',
                start: _at(i % 5 == 0 ? 23 : 19), end: _at(24)),
        ]);

    Finder row(int i) => find.byKey(ValueKey('station${100 + i}'));
    double topOf(WidgetTester tester, int i) => tester.getTopLeft(row(i)).dy;

    /// Of the stations. The table has another one for the time.
    ScrollPosition position(WidgetTester tester) => tester
        .stateList<ScrollableState>(find.descendant(
          of: find.byWidgetPredicate((w) => w is GuideGrid || w is GuideList),
          matching: find.byType(Scrollable),
        ))
        .map((state) => state.position)
        .firstWhere((position) => position.axis == Axis.vertical);

    /// What opening or closing the player does.
    Future<void> show(
      WidgetTester tester,
      ProviderContainer container,
      Size size, {
      required int? playing,
    }) async {
      tester.view.physicalSize = size;
      container
          .read(currentChannelProvider.notifier)
          .select(playing == null ? null : stations[playing].channel);
      await tester.pump();
      expect(
          find.byType(size == table ? GuideGrid : GuideList), findsOneWidget);
    }

    testGuide('keep the station that is playing, or the first one in sight',
        (tester) async {
      final container = await _pump(
        tester,
        const GuideView(),
        size: table,
        stations: AsyncData(stations),
        repository: repository(),
      );
      position(tester).jumpTo(1300);
      await tester.pump();
      final top = topOf(tester, 31);
      await show(tester, container, list, playing: 31);
      expect(topOf(tester, 31), moreOrLessEquals(top));
      await show(tester, container, table, playing: null);
      expect(topOf(tester, 31), moreOrLessEquals(top));
      expect(position(tester).pixels, moreOrLessEquals(1300));

      // One that is out of sight, and then one that nobody has seen.
      position(tester).jumpTo(1360);
      await tester.pump();
      final first = topOf(tester, 22);
      await show(tester, container, list, playing: 3);
      expect(topOf(tester, 22), moreOrLessEquals(first));
      position(tester).jumpTo(position(tester).pixels + 400);
      await tester.pump();
      final edge = tester.getTopLeft(find.byType(GuideList)).dy;
      final next = [
        for (var i = 0; i < 60; i++)
          if (row(i).evaluate().isNotEmpty && topOf(tester, i) >= edge) i,
      ].first;
      final nextTop = topOf(tester, next);
      await show(tester, container, table, playing: null);
      expect(topOf(tester, next), moreOrLessEquals(nextTop));
    });

    testGuide('also when the order is known only later', (tester) async {
      for (final scrolls in [false, true]) {
        final programs = repository()..gate = Completer<void>();
        final container = await _pump(
          tester,
          const GuideView(),
          size: table,
          stations: AsyncData(stations),
          repository: programs,
        );
        position(tester).jumpTo(1300);
        await tester.pump();
        final top = topOf(tester, 31);
        await show(tester, container, list, playing: 31);
        expect(topOf(tester, 31), moreOrLessEquals(top));
        if (scrolls) {
          position(tester).jumpTo(1500);
          await tester.pump();
        }
        final before = position(tester).pixels;

        programs.gate!.complete();
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('Program '), findsWidgets);
        if (scrolls) {
          expect(position(tester).pixels, before);
        } else {
          expect(position(tester).pixels, lessThan(before - 400));
          expect(topOf(tester, 31), moreOrLessEquals(top));
        }
      }
    });

    testGuide('do not follow a station to the end of the list', (tester) async {
      final container = await _pump(
        tester,
        const GuideView(),
        size: table,
        stations: AsyncData(stations),
        repository: FakeEpgRepository([
          ...repository().programs,
          for (var i = 0; i < 60; i++)
            if (i != 31)
              testProgram('station${100 + i}', 'Sunday $i',
                  start: _at(43), end: _at(46)),
        ]),
      );
      position(tester).jumpTo(1300);
      await tester.pump();
      await show(tester, container, list, playing: 31);
      final before = position(tester).pixels;
      await _goTo(tester, 'Sun 8:00 PM');
      await tester.pump();
      expect(find.textContaining('Sunday '), findsWidgets);
      expect(position(tester).pixels, before);
    });
  });

  group('opening', () {
    testGuide('plays what is on, once', (tester) async {
      final container = await _pump(tester, const GuideView(compact: true));
      await tester.tap(_row(_espn));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(_row(_espn));
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [_espn.channel.id]);

      // It is on already.
      await tester.tap(_row(_espn));
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [_espn.channel.id]);

      await tester.tap(find.byTooltip('Watch Tennis Channel'));
      expect(_watched(container), [_espn.channel.id, _tennis.channel.id]);
    });

    testGuide('does not switch between the channels of a station',
        (tester) async {
      final container = await _pump(tester, const GuideView(compact: true));
      container
          .read(currentChannelProvider.notifier)
          .select(_tennis.channels[1]);
      await tester.pump();
      await tester.tap(_row(_tennis));
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), isEmpty);
    });

    testGuide('a double click only counts once', (tester) async {
      late BuildContext context;
      late WidgetRef ref;
      final container = await _pump(
        tester,
        Consumer(builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox();
        }),
      );
      GuideEntry entry(EpgProgram program) => GuideEntry(program: program);
      final later = entry(_programs[1]);
      final details = find.text('SportsCenter');

      // The player that opens has moved a later program under the mouse.
      openEntry(context, ref, _espn, entry(_bowlGame));
      await tester.pump(const Duration(milliseconds: 100));
      openEntry(context, ref, _espn, later);
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [_espn.channel.id]);
      expect(details, findsNothing);

      openEntry(context, ref, _espn, later);
      await tester.pump(const Duration(seconds: 1));
      expect(details, findsOneWidget);
      expect(_watched(container), [_espn.channel.id]);
    });

    testGuide('a double click does not close the details again',
        (tester) async {
      for (final size in [_phone, _pc]) {
        await _pump(
          tester,
          const GuideView(compact: true),
          size: size,
        );
        await _goTo(tester, 'Sun 8:00 PM');
        await tester.pump(const Duration(seconds: 1));
        final place = tester.getTopLeft(_row(_espn)) + const Offset(90, 20);
        await tester.tapAt(place);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(place);
        await _settle(tester);
        expect(_details, findsOneWidget, reason: '$size');

        // Later, a press next to them does.
        await tester.tapAt(place);
        await _settle(tester);
        expect(_details, findsNothing, reason: '$size');
      }
    });

    testGuide('a long press and a right click tell more about it',
        (tester) async {
      final container = await _pump(tester, const GuideView(compact: true));
      await tester.longPress(_row(_espn));
      await _settle(tester);
      expect(_details, findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await _settle(tester);
      expect(_details, findsNothing);

      await tester.tap(_row(_espn), buttons: kSecondaryButton);
      await _settle(tester);
      expect(_details, findsOneWidget);
      expect(_watched(container), isEmpty);
    });
  });

  group('details', () {
    Future<ProviderContainer> open(
      WidgetTester tester,
      GuideStation station,
      EpgProgram program, {
      SportEvent? event,
      Size size = _pc,
      double textScale = 1,
      ThemeData? theme,
      Channel? playing,
    }) async {
      late BuildContext context;
      final container = await _pump(
        tester,
        Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
        size: size,
        textScale: textScale,
        theme: theme,
      );
      if (playing != null) {
        container.read(currentChannelProvider.notifier).select(playing);
      }
      unawaited(showGuideDetails(
          context, station, GuideEntry(program: program, event: event)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return container;
    }

    testGuide('are a dialog on wide screens and a sheet on phones',
        (tester) async {
      for (final (size, isPhone) in [
        (_pc, false),
        (const Size(800, 1232), false),
        (_phone, true),
        (const Size(844, 390), true),
      ]) {
        await open(tester, _espn, _bowlGame, size: size);
        expect(find.byType(BottomSheet), findsNWidgets(isPhone ? 1 : 0));
        expect(find.byType(Dialog), findsNWidgets(isPhone ? 0 : 1));
        expect(find.text('College Football'), findsOneWidget);
        expect(find.text('ESPN'), findsOneWidget);
        expect(find.text('Today, 7:00 PM to 11:00 PM'), findsOneWidget);
        expect(find.text(_bowlGame.description!), findsOneWidget);
        expect(find.text('Channels with this program'), findsNothing);
      }
    });

    testGuide('watch the station and close', (tester) async {
      for (final size in [_pc, _phone]) {
        final container = await open(tester, _espn, _bowlGame, size: size);
        await tester.tap(_details);
        await tester.pump();
        expect(_watched(container), [_espn.channel.id]);
        await _settle(tester);
        expect(_details, findsNothing);
      }
    });

    testGuide('let the user pick one of several channels', (tester) async {
      final semantics = tester.ensureSemantics();
      final program = _programs[2];
      final container = await open(tester, _tennis, program,
          playing: _tennis.channels[1]);
      expect(find.text('Channels with this program'), findsOneWidget);
      expect(find.text(program.title), findsOneWidget);
      expect(
        {
          for (final channel in _tennis.channels)
            channel.name: tester
                .getSemantics(find.text(channel.name))
                .flagsCollection
                .isSelected,
        },
        {
          'Tennis Channel (A)': Tristate.isFalse,
          'Tennis Channel (B)': Tristate.isTrue,
          'Tennis Channel (C)': Tristate.isFalse,
        },
      );
      semantics.dispose();

      await tester.tap(find.text('Tennis Channel (C)'));
      await _settle(tester);
      expect(_watched(container), [_tennis.channels[2].id]);
      expect(find.byType(Dialog), findsNothing);
    });

    testGuide('do not start again what is on, unless it has failed',
        (tester) async {
      final container = await open(tester, _tennis, _programs[2],
          playing: _tennis.channels[1]);
      final button = find.ancestor(
        of: find.text('Playing'),
        matching: find.bySubtype<FilledButton>(),
      );
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.textContaining('Watch Tennis'), findsNothing);

      (container.read(playerControllerProvider.notifier) as OnAirPlayer)
          .show(const PlayerState(isPlaying: true, error: 'Failed'));
      await tester.pump();
      await tester.tap(find.text('Watch Tennis Channel now'));
      await _settle(tester);
      expect(find.byType(Dialog), findsNothing);
      expect(_watched(container), [_tennis.channels[1].id]);
    });

    testGuide('close when the channel that is on is picked', (tester) async {
      final container = await open(tester, _tennis, _programs[2],
          playing: _tennis.channels[1]);
      await tester.tap(find.text('Tennis Channel (B)'));
      await _settle(tester);
      expect(find.byType(Dialog), findsNothing);
      expect(_watched(container), isEmpty);
    });

    testGuide('say the day and what the guide calls a game',
        (tester) async {
      await open(
        tester,
        _espn,
        testProgram('station10', 'NFL Football',
            start: _at(44),
            end: _at(47),
            description: 'The Raiders visit the 🏈 [NFL] Titans. [NEW]'),
        event: testEvent('Las Vegas Raiders', 'Tennessee Titans',
            start: _at(44), firstChannel: 100),
      );
      expect(find.text('The Raiders visit the Titans.'), findsOneWidget);
      expect(find.text('Raiders at Titans'), findsOneWidget);
      expect(find.text('NFL Football'), findsOneWidget);
      expect(
          find.text('Sun, Dec 27, 8:00 PM to 11:00 PM'), findsOneWidget);
    });

    testGuide('close with Esc', (tester) async {
      await open(tester, _espn, _bowlGame);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(_details, findsNothing);
    });

    testGuide('show the end of a channel name, which tells it apart',
        (tester) async {
      final names = [
        for (final quality in ['HD', 'FHD', '4K'])
          'US: Food and Garden Television East $quality',
      ];
      final station =
          testStation(50, names.first, others: names.skip(1).toList());
      for (final textScale in [1.0, 1.5]) {
        await open(tester, station, _bowlGame,
            size: const Size(360, 640), textScale: textScale);
        for (final name in names) {
          final text = tester.renderObject<RenderParagraph>(find.descendant(
              of: find.text(name), matching: find.byType(RichText)));
          expect(text.didExceedMaxLines, isFalse, reason: name);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testGuide('have room for long texts everywhere', (tester) async {
      final station = testStation(
        50,
        'The Station With the Longest Name of the Whole Playlist HD',
        others: [
          for (var i = 0; i < 5; i++)
            'The Station With the Longest Name of the Whole Playlist, Source $i',
        ],
      );
      final program = testProgram(
        'station50',
        'The Extraordinary Adventures of a Rather Long Program Title',
        start: _at(19),
        end: _at(23),
        description: 'And then something else happened to all of them. ' * 40,
      );
      for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
        for (final size in const [
          Size(360, 640),
          Size(844, 390),
          Size(800, 1232),
          _pc,
        ]) {
          await open(tester, station, program,
              size: size, textScale: 1.5, theme: theme);
          expect(tester.takeException(), isNull, reason: '$size');
          final watch = find.byType(FilledButton);
          expect(watch.hitTestable(), findsOneWidget, reason: '$size');
          expect(tester.getSize(watch).height, greaterThanOrEqualTo(48));
          expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
          await tester.ensureVisible(find.byType(OutlinedButton).last);
          expect(tester.takeException(), isNull, reason: '$size');
        }
      }
    });
  });

  group('fits', () {
    const long = 'The Extraordinary Adventures of a Rather Long Program Title';
    final stations = [
      ..._stations,
      for (var i = 0; i < 30; i++)
        testStation(100 + i, 'Station $i With a Name That Goes On and On'),
    ];
    final programs = [
      ..._programs,
      for (var i = 0; i < 30; i++) ...[
        testProgram('station${100 + i}', '$long $i',
            start: _at(19, i), end: _at(21)),
        testProgram('station${100 + i}', '$long, Part Two',
            start: _at(21), end: _at(33)),
      ],
    ];
    for (final (size, compact) in [
      (_phone, true),
      (const Size(844, 390), true),
      (const Size(360, 640), true),
      (const Size(800, 1232), false),
      (_pc, false),
    ]) {
      testGuide('on $size', (tester) async {
        for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
          for (final textScale in [1.0, 1.5]) {
            await _pump(
              tester,
              GuideView(compact: compact),
              size: size,
              textScale: textScale,
              theme: theme,
              stations: AsyncData(stations),
              programs: programs,
            );
            expect(tester.takeException(), isNull, reason: 'x$textScale');
            expect(find.byType(GuideToolbar), findsOneWidget);
            await _goTo(tester, 'Sun 8:00 PM');
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeException(), isNull, reason: 'x$textScale');
          }
        }
      });
    }
  });
}

/// The last program of [_news] ends.
Future<void> _pumpUntilOver(
  WidgetTester tester,
  ProviderContainer container,
) =>
    _moveClock(tester, container, _at(22));

class _Filter extends GuideFilterNotifier {
  _Filter(this._initial);

  final String _initial;

  @override
  String? build() {
    super.build();
    return _initial;
  }
}
