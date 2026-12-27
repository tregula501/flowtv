import 'package:flowtv/app.dart';
import 'package:flowtv/core/errors/playlist_problem.dart';
import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/core/themes/flow_colors.dart';
import 'package:flowtv/core/themes/motion.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram, Playlist, PlaylistType;
import 'package:flowtv/domain/entities/guide.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_panel_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/event_list_updater.dart';
import 'package:flowtv/presentation/providers/guide_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/playlist_problem_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flowtv/presentation/screens/home/guide_view.dart';
import 'package:flowtv/presentation/screens/home/home_screen.dart';
import 'package:flowtv/presentation/screens/home/mobile_home_screen.dart';
import 'package:flowtv/presentation/screens/home/today_view.dart';
import 'package:flowtv/presentation/screens/player/fullscreen_player_screen.dart';
import 'package:flowtv/presentation/screens/player/player_screen.dart';
import 'package:flowtv/presentation/screens/settings/settings_screen.dart';
import 'package:flowtv/presentation/widgets/category_sidebar.dart';
import 'package:flowtv/presentation/widgets/channel_grid.dart';
import 'package:flowtv/presentation/widgets/common/anchored_list.dart';
import 'package:flowtv/presentation/widgets/common/skeleton.dart';
import 'package:flowtv/presentation/widgets/guide/guide_list.dart';
import 'package:flowtv/presentation/widgets/today/channel_panel.dart';
import 'package:flowtv/presentation/widgets/today/event_tile.dart';
import 'package:flowtv/presentation/widgets/today/league_filter.dart';
import 'package:flowtv/presentation/widgets/today/search_results.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shimmer/shimmer.dart';

import '../helpers/fake_player.dart';
import '../helpers/guide_view_fixtures.dart';
import '../helpers/test_database.dart';
import '../helpers/today_fixtures.dart';

const _pc = Size(1280, 800);
const _tablet = Size(1333, 800);
const _uprightTablet = Size(800, 1333);
const _phone = Size(390, 844);

/// Selects the channel like the real one, without playing it.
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
  int calls = 0;

  @override
  Future<bool> updateNow() async {
    calls++;
    await Future<void>.delayed(const Duration(seconds: 1));
    return false;
  }
}

/// Downloads the guide for a second, and fails.
class _FakeEpgManager extends Fake implements EpgManager {
  _FakeEpgManager(this._ref);

  final Ref _ref;
  int calls = 0;

  @override
  Future<void> fetchEpg() async {
    calls++;
    final loading = _ref.read(epgLoadingProvider.notifier)..setLoading(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    loading.setLoading(false);
    throw Exception('No answer');
  }
}

final _casting = CastState(
  isSupported: true,
  sessionState: CastSessionState(
    isConnected: true,
    connectedDevice: CastDeviceInfo(id: 'tv', name: 'TV'),
    playbackState: CastPlaybackState.playing,
  ),
);

class _Cast extends CastControllerNotifier {
  _Cast(this.initial);

  final CastState initial;

  @override
  CastState build() => initial;

  void start() => state = _casting;
}

Override _cast({CastState initial = const CastState(isSupported: true)}) =>
    castControllerProvider.overrideWith(() => _Cast(initial));

Playlist _playlist({DateTime? lastRefresh, DateTime? epgUpdatedAt}) => Playlist(
      id: 1,
      name: 'My playlist',
      url: 'http://example.com/list.m3u',
      epgUrl: 'http://example.com/guide.xml',
      type: PlaylistType.m3u,
      lastRefresh: lastRefresh,
      epgUpdatedAt: epgUpdatedAt,
      channelCount: 1,
      isActive: true,
      createdAt: testNow,
      sortOrder: 0,
    );

/// [event] shown by a regular TV channel.
SportEvent _onNetwork(SportEvent event, Channel channel) => SportEvent(
      id: event.id,
      league: event.league,
      teams: event.teams,
      title: event.title,
      start: event.start,
      end: event.end,
      feeds: [
        EventFeed(channel: channel, label: 'ESPN', isNetwork: true),
        ...event.feeds,
      ],
    );

final _espn = listedChannel(1, 'US: ESPN', group: 'US Sports', epgId: 'espn');
final _movies = listedChannel(
  2,
  'Classic Movies',
  group: 'Movies',
  epgId: 'movies',
  lastWatched: testNow.subtract(const Duration(hours: 1)),
);
final _arts = listedChannel(
  3,
  'Arts',
  group: 'Arts',
  lastWatched: testNow.subtract(const Duration(hours: 2)),
);
final _idleSlot = listedChannel(4, 'NFL 01: No Event Scheduled', group: 'NFL');
final _redZone = listedChannel(5, 'Red Zone', group: 'NFL', isFavorite: true);

final _raiders = _onNetwork(
  testEvent('Las Vegas Raiders', 'Tennessee Titans', feeds: 2, firstChannel: 100),
  _espn,
);
final _packers = testEvent(
  'Green Bay Packers',
  'Chicago Bears',
  start: testNow.add(const Duration(hours: 1)),
  firstChannel: 110,
);
final _blazers = testEvent(
  'Portland Trail Blazers',
  'Washington Wizards',
  league: League.nba,
  firstChannel: 200,
);
final _lakers = testEvent(
  'Los Angeles Lakers',
  'Phoenix Suns',
  league: League.nba,
  start: testNow.add(const Duration(days: 1)),
  firstChannel: 210,
);

final _channels = [_espn, _movies, _arts, _idleSlot, _redZone];

/// The guide knows two of the channels, and enough others to scroll.
final _guide = guideOverrides(
  stations: AsyncData([
    GuideStation(guideId: 'espn', channels: [_espn]),
    GuideStation(guideId: 'movies', channels: [_movies]),
    for (var i = 0; i < 40; i++) testStation(2000 + i, 'Station $i'),
  ]),
  programs: [
    for (final (guideId, title) in [
      ('espn', 'Bowl game'),
      ('movies', 'Casablanca'),
      for (var i = 0; i < 40; i++) ('station${2000 + i}', 'Program $i'),
    ])
      for (final day in [0, 1])
        testProgram(
          guideId,
          day == 0 ? title : '$title tomorrow',
          start: testNow.add(Duration(days: day, hours: -1)),
          end: testNow.add(Duration(days: day, hours: 2)),
        ),
  ],
);
final _events = [_raiders, _blazers, _packers, _lakers];

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = _pc,
  double textScale = 1,
  ThemeData? theme,
  bool reduceMotion = true,
  TargetPlatform platform = TargetPlatform.windows,
  List<Channel>? channels,
  List<SportEvent>? events,
  List<EpgProgram> programs = const [],
  DateTime? now,
  DateTime? lastRefresh,
  DateTime? epgUpdatedAt,
  bool hasPlaylist = true,
  Set<int> finished = const {},
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      ...FakePlayers().overrides,
      ...todayOverrides(
        events: events ?? _events,
        channels: channels ?? _channels,
        programs: programs,
        finished: finished,
        now: now,
      ),
      playlistsProvider.overrideWith((ref) => Stream.value([
            if (hasPlaylist)
              _playlist(lastRefresh: lastRefresh, epgUpdatedAt: epgUpdatedAt),
          ])),
      watchControllerProvider.overrideWith(_FakeWatchController.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: (theme ?? AppTheme.darkTheme).copyWith(platform: platform),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  ));
  await tester.pump();
  await tester.pump();
  return container;
}

List<int> _watched(ProviderContainer container) =>
    (container.read(watchControllerProvider) as _FakeWatchController).watched;

final _searchField = find.byType(TextField);

Finder _inSidebar(String text) => find.descendant(
      of: find.byType(CategorySidebar),
      matching: find.text(text),
    );

/// Past the wait for the user to finish typing.
Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(_searchField, text);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump();
}

/// What the back button of the device does.
Future<void> _goBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump();
}

/// The first channel of the list of which nothing is cut off, and its height on
/// the screen.
({Channel channel, double top}) _firstTile(WidgetTester tester) {
  final edge = tester.getTopLeft(find.byType(ChannelGrid)).dy;
  for (final tile in tester.widgetList<ChannelTile>(find.byType(ChannelTile))) {
    final top = tester.getTopLeft(find.byWidget(tile)).dy;
    if (top >= edge) return (channel: tile.channel, top: top);
  }
  fail('There is none');
}

bool _isFullscreen(ProviderContainer container) =>
    container.read(playerControllerProvider).isFullscreen;

void main() {
  setUp(() {
    mockWakelock();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('window_manager'), (_) async => null);
  });

  group('sidebar', () {
    /// The categories from top to bottom.
    List<String> order(WidgetTester tester, List<String> names) => [...names]
      ..sort((a, b) => tester
          .getTopLeft(_inSidebar(a))
          .dy
          .compareTo(tester.getTopLeft(_inSidebar(b)).dy));

    /// What stands at the end of the row, if anything.
    String? count(WidgetTester tester, String label) {
      final y = tester.getCenter(_inSidebar(label)).dy;
      final texts = find.descendant(
        of: find.byType(CategorySidebar),
        matching: find.byType(Text),
      );
      for (final element in texts.evaluate()) {
        final text = (element.widget as Text).data!;
        final box = element.renderObject! as RenderBox;
        final center = box.localToGlobal(box.size.center(Offset.zero));
        if (text != label && (center.dy - y).abs() < 5) return text;
      }
      return null;
    }

    testWidgets('lists categories with events first, the others as they come',
        (tester) async {
      await _pump(tester, const HomeScreen());
      const names = ['NFL', 'NBA', 'US Sports', 'Movies', 'Arts'];
      expect(order(tester, names), names);
      expect(
        {for (final name in names) name: count(tester, name)},
        // Tomorrow's game does not count, and the one on two feeds counts once.
        {
          'NFL': '2',
          'NBA': '1',
          'US Sports': '1',
          'Movies': null,
          'Arts': null,
        },
      );
      expect(count(tester, 'Today'), '2');
      expect(count(tester, 'Favorites'), '1');
    });

    testWidgets('more events come first within a league', (tester) async {
      Channel move(Channel channel, String group) =>
          listedChannel(channel.id, channel.name, group: group);
      SportEvent moved(SportEvent event, String group) => SportEvent(
            id: event.id,
            league: event.league,
            teams: event.teams,
            title: event.title,
            start: event.start,
            end: event.end,
            feeds: [
              for (final feed in event.feeds)
                EventFeed(
                  channel: move(feed.channel, group),
                  label: feed.label,
                ),
            ],
          );
      final events = [
        moved(_blazers, 'Few'),
        moved(
          testEvent('Miami Heat', 'Orlando Magic',
              league: League.nba, firstChannel: 220),
          'Many',
        ),
        moved(
          testEvent('Boston Celtics', 'New York Knicks',
              league: League.nba, firstChannel: 230),
          'Many',
        ),
      ];
      await _pump(tester, const HomeScreen(), channels: [], events: events);
      expect(order(tester, ['Few', 'Many']), ['Many', 'Few']);
    });

    testWidgets('has icons for leagues and none for what it does not know',
        (tester) async {
      await _pump(tester, const HomeScreen());
      Finder iconIn(String label) => find.descendant(
            of: find
                .ancestor(of: _inSidebar(label), matching: find.byType(Row))
                .first,
            matching: find.byType(Icon),
          );
      IconData? icon(String label) => tester.widget<Icon>(iconIn(label)).icon;
      expect(icon('NFL'), Icons.sports_football);
      expect(icon('NBA'), Icons.sports_basketball);
      expect(icon('Movies'), Icons.movie);
      // One football game does not make a category of TV channels about it.
      expect(icon('US Sports'), isNot(Icons.sports_football));
      expect(iconIn('Arts'), findsNothing);
      expect(tester.getTopLeft(_inSidebar('Arts')).dx,
          tester.getTopLeft(_inSidebar('NFL')).dx);
    });

    testWidgets('always has favorites, and settings at the bottom',
        (tester) async {
      await _pump(
        tester,
        const HomeScreen(),
        events: [],
        channels: [
          for (var i = 0; i < 40; i++)
            listedChannel(i, 'Channel $i', group: 'Category $i'),
        ],
      );
      expect(_inSidebar('My playlist'), findsOneWidget);
      expect(count(tester, 'Today'), isNull);
      expect(count(tester, 'Favorites'), '0');
      expect(find.text('Add Playlist'), findsNothing);
      expect(tester.getCenter(_inSidebar('Settings')).dy, greaterThan(740));
      expect(_inSidebar('Multi-View').hitTestable(), findsOneWidget);
      // Or a half cut category would seem to be part of them.
      final line = find.descendant(
        of: find.byType(CategorySidebar),
        matching: find.byType(Divider),
      );
      expect(
        tester.getRect(line.last).bottom,
        tester
            .getRect(find.ancestor(
                of: _inSidebar('Multi-View'), matching: find.byType(Pressable)))
            .top,
      );

      await tester.tap(_inSidebar('Favorites'));
      await tester.pump();
      expect(find.text('No favorites yet'), findsOneWidget);
    });

    testWidgets('opens the settings as a page of their own', (tester) async {
      useTestDatabase();
      await _pump(tester, const HomeScreen());
      await tester.tap(_inSidebar('Settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(TodayView), findsOneWidget);
    });

    testWidgets('Esc closes the settings, but a dialog in them first',
        (tester) async {
      useTestDatabase();
      await _pump(tester, const HomeScreen());
      await tester.tap(_inSidebar('Settings'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      showDialog<void>(
        context: tester.element(find.byType(SettingsScreen)),
        builder: (_) => const AlertDialog(title: Text('Sure?')),
      ).ignore();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await _press(tester, LogicalKeyboardKey.escape);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Sure?'), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.escape);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(TodayView), findsOneWidget);
    });

    testWidgets('puts the names under the icons where room is short',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final container =
          await _pump(tester, const HomeScreen(), size: _uprightTablet);
      expect(tester.getSize(find.byType(CategorySidebar)).width, 224);

      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      expect(tester.getSize(find.byType(CategorySidebar)).width, 72);
      for (final label in ['Today', 'NFL', 'Arts', 'Settings']) {
        // Leagues share their icons, and a tooltip takes a long press.
        expect(_inSidebar(label).hitTestable(), findsOneWidget);
        expect(
          tester.getSemantics(find.descendant(
            of: find.byTooltip(label),
            matching: find.bySemanticsLabel(label),
          )),
          isSemantics(label: label, isButton: true, hasTapAction: true),
        );
      }

      await tester.tap(find.byTooltip('Arts'));
      await tester.pump();
      expect(container.read(selectedGroupProvider), 'Arts');
      semantics.dispose();
    });
  });

  group('TV guide', () {
    bool isSelected(WidgetTester tester, String label) =>
        tester
            .widget<Pressable>(find.ancestor(
                of: _inSidebar(label), matching: find.byType(Pressable)))
            .isSelected ??
        false;

    testGuide('is a page like the others', (tester) async {
      await _pump(
        tester,
        const HomeScreen(),
        overrides: _guide,
        epgUpdatedAt: DateTime.now().subtract(const Duration(hours: 5)),
      );
      expect(isSelected(tester, 'TV Guide'), isFalse);
      await tester.tap(_inSidebar('TV Guide'));
      await tester.pump();
      expect(find.byType(GuideView), findsOneWidget);
      expect(tester.widget<GuideView>(find.byType(GuideView)).compact, isFalse);
      expect(find.byType(TodayView), findsNothing);
      expect(find.byType(CategorySidebar), findsOneWidget);
      expect(isSelected(tester, 'TV Guide'), isTrue);
      expect(isSelected(tester, 'Today'), isFalse);
      expect(find.text('TV Guide'), findsNWidgets(2));
      expect(find.text('42 stations, updated 5h ago'), findsOneWidget);

      await tester.tap(_inSidebar('Today'));
      await tester.pump();
      expect(find.byType(GuideView), findsNothing);
      expect(isSelected(tester, 'TV Guide'), isFalse);
    });

    testGuide('says nothing about stations before they are there',
        (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        overrides: guideOverrides(stations: const AsyncLoading()),
        epgUpdatedAt: DateTime.now(),
      );
      container.read(selectedGroupProvider.notifier).select(guideFilterKey);
      await tester.pump();
      expect(find.textContaining('station'), findsNothing);
      expect(find.textContaining('updated'), findsNothing);
      // The title stands where it will be.
      final y = tester.getTopLeft(find.text('TV Guide').last).dy;
      await tester.pumpWidget(const SizedBox());
      final other =
          await _pump(tester, const HomeScreen(), overrides: _guide);
      other.read(selectedGroupProvider.notifier).select(guideFilterKey);
      await tester.pump();
      expect(find.text('42 stations'), findsOneWidget);
      expect(tester.getTopLeft(find.text('TV Guide').last).dy, y);
    });

    testGuide('leaves the player alone', (tester) async {
      for (final size in [_pc, _uprightTablet]) {
        final container = await _pump(
          tester,
          const HomeScreen(),
          size: size,
          overrides: _guide,
        );
        container.read(currentChannelProvider.notifier).select(_espn);
        await tester.pump();
        final player = tester.element(find.byType(PlayerScreen));
        final video = tester.element(find.byType(PlayerVideo));
        final place = tester.getRect(find.byType(PlayerScreen));
        for (final group in [
          guideFilterKey,
          todayFilterKey,
          guideFilterKey,
          null,
          guideFilterKey,
          'Arts',
        ]) {
          container.read(selectedGroupProvider.notifier).select(group);
          await tester.pump();
          expect(find.byType(GuideView),
              findsNWidgets(group == guideFilterKey ? 1 : 0));
          expect(tester.element(find.byType(PlayerScreen)), same(player));
          expect(tester.element(find.byType(PlayerVideo)), same(video));
          expect(tester.getRect(find.byType(PlayerScreen)), place);
        }
        expect(_watched(container), isEmpty);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testGuide('stays next to the player that it opens', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        size: _uprightTablet,
        platform: TargetPlatform.android,
        overrides: _guide,
      );
      container.read(currentChannelProvider.notifier).select(_arts);
      container.read(selectedGroupProvider.notifier).select(guideFilterKey);
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Casablanca'));
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [_movies.id]);
      expect(find.byType(GuideView), findsOneWidget);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testGuide('can be searched from, and is there again afterwards',
        (tester) async {
      final container =
          await _pump(tester, const HomeScreen(), overrides: _guide);
      container.read(selectedGroupProvider.notifier).select(guideFilterKey);
      await tester.pump();
      await _search(tester, 'titans');
      expect(find.byType(SearchResults), findsOneWidget);
      expect(find.byType(GuideView), findsNothing);
      expect(isSelected(tester, 'TV Guide'), isFalse);
      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(GuideView), findsOneWidget);

      await _search(tester, 'titans');
      await tester.tap(_inSidebar('TV Guide'));
      await tester.pump();
      expect(find.byType(GuideView), findsOneWidget);
      expect(find.text('titans'), findsNothing);
    });

    testGuide('can be updated, and says if that fails', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        overrides: [
          ..._guide,
          epgManagerProvider.overrideWith(_FakeEpgManager.new),
        ],
      );
      await tester.tap(_inSidebar('TV Guide'));
      await tester.pump();
      expect(find.byTooltip('Update the list of games'), findsNothing);
      final button = find.byTooltip('Update the TV guide');
      expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(44));
      await tester.tap(button);
      await tester.pump();
      final progress = find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(progress, findsOneWidget);
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect((container.read(epgManagerProvider) as _FakeEpgManager).calls, 1);
      expect(progress, findsNothing);
      expect(
          find.textContaining('Could not update the TV guide'), findsOneWidget);
    });

    testGuide('back goes to Today, and leaves the app from there',
        (tester) async {
      var exits = 0;
      final container = await _pump(
        tester,
        TouchHome(onExit: () => exits++),
        size: _tablet,
        platform: TargetPlatform.android,
        overrides: _guide,
      );
      container.read(selectedGroupProvider.notifier).select(guideFilterKey);
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await _goBack(tester);
      expect(container.read(currentChannelProvider), isNull);
      expect(find.byType(GuideView), findsOneWidget);
      await _goBack(tester);
      expect(find.byType(TodayView), findsOneWidget);
      expect(exits, 0);
      await _goBack(tester);
      expect(exits, 1);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('header', () {
    testWidgets('goes by the evening before until 4 AM', (tester) async {
      for (final (now, label) in [
        (DateTime(2026, 12, 27, 3, 59), 'Sat, Dec 26'),
        (DateTime(2026, 12, 27, 4), 'Sun, Dec 27'),
      ]) {
        for (final (home, size) in [
          (const HomeScreen(), _pc),
          (const MobileHomeScreen(), _phone),
        ]) {
          await _pump(tester, home as Widget, size: size, now: now);
          expect(find.text(label), findsOneWidget, reason: '$home at $now');
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('says what is shown', (tester) async {
      await _pump(
        tester,
        const HomeScreen(),
        lastRefresh: DateTime.now().subtract(const Duration(hours: 2)),
      );
      expect(find.byType(TodayView), findsOneWidget);
      expect(find.text('Sat, Dec 26, updated 2h ago'), findsOneWidget);

      await tester.tap(_inSidebar('All Channels'));
      await tester.pump();
      expect(find.byType(ChannelGrid), findsOneWidget);
      expect(find.text('All Channels'), findsNWidgets(2));
      expect(find.text('10 channels'), findsOneWidget);
      expect(find.byTooltip('Update the list of games'), findsNothing);

      await tester.tap(_inSidebar('Arts'));
      await tester.pump();
      expect(find.text('1 channel'), findsOneWidget);
    });

    testWidgets('updates the list', (tester) async {
      final updater = _FakeUpdater();
      await _pump(
        tester,
        const HomeScreen(),
        overrides: [eventListUpdaterProvider.overrideWithValue(updater)],
      );
      final button = find.byTooltip('Update the list of games');
      await tester.tap(button);
      await tester.pump();
      final progress = find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(progress, findsOneWidget);
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(updater.calls, 1);
      expect(progress, findsNothing);
    });

    testWidgets('says that the list could not be updated', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        lastRefresh: DateTime.now().subtract(const Duration(hours: 2)),
      );
      final problems = container.read(playlistProblemsProvider.notifier);
      // Another playlist.
      problems.set(2, PlaylistProblem.noList);
      await tester.pump();
      expect(find.text('Sat, Dec 26, updated 2h ago'), findsOneWidget);

      problems.set(1, PlaylistProblem.noAnswer);
      await tester.pump();
      expect(
        find.text('Sat, Dec 26, update failed, last updated 2h ago'),
        findsOneWidget,
      );
      problems.clear(1);
      await tester.pump();
      expect(find.text('Sat, Dec 26, updated 2h ago'), findsOneWidget);
    });

    testWidgets('says that also where there is less room', (tester) async {
      for (final (home, size, shown) in [
        (const HomeScreen(), _uprightTablet, 'update failed'),
        (const MobileHomeScreen(), _phone, 'Sat, Dec 26, update failed'),
      ]) {
        final container = await _pump(tester, home, size: size);
        if (size == _uprightTablet) {
          container.read(currentChannelProvider.notifier).select(_espn);
        }
        container
            .read(playlistProblemsProvider.notifier)
            .set(1, PlaylistProblem.noAnswer);
        await tester.pump();
        await tester.pump();
        expect(find.text(shown), findsOneWidget, reason: '$home');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testGuide('shows every download, and the buttons keep the keyboard',
        (tester) async {
      final updater = _FakeUpdater();
      final container = await _pump(
        tester,
        const HomeScreen(),
        overrides: [
          ..._guide,
          eventListUpdaterProvider.overrideWithValue(updater),
          epgManagerProvider.overrideWith(_FakeEpgManager.new),
        ],
      );
      final list = container.read(playlistProgressProvider.notifier);
      final guide = container.read(epgLoadingProvider.notifier);
      for (final (group, tooltip, start, stop) in [
        (
          todayFilterKey,
          'Update the list of games',
          () => list.startLoading('Downloading'),
          list.stopLoading,
        ),
        (
          guideFilterKey,
          'Update the TV guide',
          () => guide.setLoading(true),
          () => guide.setLoading(false),
        ),
      ]) {
        container.read(selectedGroupProvider.notifier).select(group);
        await tester.pump();
        await tester.pump();
        final button = find.byTooltip(tooltip);
        Finder inButton(Type type) =>
            find.descendant(of: button, matching: find.byType(type));
        expect(inButton(CircularProgressIndicator), findsNothing);
        final focus = Focus.of(tester.element(inButton(Icon)))..requestFocus();
        await tester.pump();

        start();
        await tester.pump();
        expect(inButton(CircularProgressIndicator), findsOneWidget);
        expect(focus.hasPrimaryFocus, isTrue, reason: tooltip);
        await tester.tap(button);
        await tester.pump();
        stop();
        await tester.pump();
        expect(inButton(CircularProgressIndicator), findsNothing);
      }
      expect(updater.calls, 0);
      expect((container.read(epgManagerProvider) as _FakeEpgManager).calls, 0);
    });

    testWidgets('mentions Ctrl+F only where there is a keyboard',
        (tester) async {
      await _pump(tester, const HomeScreen());
      expect(find.text('Search teams and channels (Ctrl+F)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, const HomeScreen(), platform: TargetPlatform.android);
      expect(find.text('Search teams and channels'), findsOneWidget);
    });

    testWidgets('gives the search field all the room it has next to the player',
        (tester) async {
      final container =
          await _pump(tester, const HomeScreen(), size: _uprightTablet);
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      final resting = tester.getSize(_searchField).width;
      expect(find.text('Sat, Dec 26'), findsOneWidget);

      await tester.tap(_searchField);
      await tester.pump();
      expect(tester.getSize(_searchField).width, greaterThan(resting * 1.8));
      expect(find.text('Sat, Dec 26'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(_searchField).width, resting);
    });
  });

  group('search', () {
    testWidgets('needs more than a space', (tester) async {
      for (final (home, size) in [
        (const HomeScreen(), _pc),
        (const MobileHomeScreen(), _phone),
      ]) {
        final container = await _pump(tester, home as Widget, size: size);
        if (size == _phone) {
          await tester.tap(find.byTooltip('Search'));
          await tester.pump();
        }
        await _search(tester, ' ');
        expect(container.read(channelSearchQueryProvider), ' ');
        expect(find.byType(TodayView), findsOneWidget);
        expect(find.byType(SearchResults), findsNothing);
        if (size == _pc) {
          expect(find.text('Today'), findsNWidgets(2));
          expect(find.text('Search'), findsNothing);
          expect(
            tester
                .widget<Pressable>(find.ancestor(
                    of: _inSidebar('Today'), matching: find.byType(Pressable)))
                .isSelected,
            isTrue,
          );
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('empties the field when something else ends it',
        (tester) async {
      for (final (home, size) in [
        (const HomeScreen(), _pc),
        (const MobileHomeScreen(), _phone),
      ]) {
        final container = await _pump(tester, home as Widget, size: size);
        if (size == _phone) {
          await tester.tap(find.byTooltip('Search'));
          await tester.pump();
        }
        await _search(tester, 'titans');
        container.read(channelSearchQueryProvider.notifier).clear();
        await tester.pump();
        expect(find.text('titans'), findsNothing);
        expect(find.byType(TodayView), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('replaces the list until another one is picked',
        (tester) async {
      await _pump(tester, const HomeScreen());
      expect(find.byTooltip('Clear'), findsNothing);
      await tester.enterText(_searchField, 'titans');
      await tester.pump();
      expect(find.byTooltip('Clear'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SearchResults), findsOneWidget);
      expect(find.byType(TodayView), findsNothing);

      // Also if that one was open before.
      await tester.tap(_inSidebar('Today'));
      await tester.pump();
      expect(find.byType(SearchResults), findsNothing);
      expect(find.byType(TodayView), findsOneWidget);
      expect(find.text('titans'), findsNothing);
      expect(find.byTooltip('Clear'), findsNothing);
    });

    testWidgets('does not start after a list was picked', (tester) async {
      await _pump(tester, const HomeScreen());
      await tester.enterText(_searchField, 'titans');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(_inSidebar('Arts'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ChannelGrid), findsOneWidget);
      expect(find.text('titans'), findsNothing);
    });

    testWidgets('the button clears it and leaves the cursor in the field',
        (tester) async {
      await _pump(tester, const HomeScreen());
      await _search(tester, 'titans');
      await tester.tap(find.byTooltip('Clear'));
      await tester.pump();
      expect(find.byType(TodayView), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isTrue);
    });
  });

  group('keyboard', () {
    testWidgets('Tab goes through one part of the page after the other',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();

      String part() {
        final focused = FocusManager.instance.primaryFocus!.context!;
        for (final (name, isPart) in <(String, bool Function(Widget))>[
          ('sidebar', (w) => w is CategorySidebar),
          ('content', (w) => w is TodayView),
          ('player', (w) => w is PlayerScreen),
          ('header', (w) => w is TextField || w is IconButton),
        ]) {
          var found = isPart(focused.widget);
          focused.visitAncestorElements((element) {
            found = found || isPart(element.widget);
            return !found;
          });
          if (found) return name;
        }
        return 'nothing to see';
      }

      final parts = <String>[];
      final rows = <double>[];
      while (parts.length < 6) {
        await _press(tester, LogicalKeyboardKey.tab);
        if (parts.isEmpty || parts.last != part()) parts.add(part());
        if (part() == 'content') {
          rows.add(FocusManager.instance.primaryFocus!.rect.top);
        }
      }
      expect(parts,
          ['sidebar', 'header', 'content', 'player', 'sidebar', 'header']);
      expect(rows, [...rows]..sort(), reason: 'row by row');
    });

    testWidgets('the search field shows that it has the focus',
        (tester) async {
      for (final (home, size) in [
        (const HomeScreen(), _pc),
        (const MobileHomeScreen(), _phone),
      ]) {
        await _pump(tester, home as Widget, size: size);
        if (size == _phone) await tester.tap(find.byTooltip('Search'));
        await tester.pump();
        final border = tester
            .widget<InputDecorator>(find.byType(InputDecorator))
            .decoration
            .focusedBorder!
            .borderSide;
        expect(border.width, 2);
        expect(border.color, AppTheme.darkTheme.colorScheme.onSurface);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('shortcuts work after search and click', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      await _search(tester, 'arts');
      await tester.tap(find.byType(ChannelTile));
      await tester.pump();
      await tester.pump();
      expect(_watched(container), [_arts.id]);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      await _press(tester, LogicalKeyboardKey.keyF);
      expect(_isFullscreen(container), isTrue);
      expect(find.byType(FullscreenPlayerScreen), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.keyF);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(FullscreenPlayerScreen), findsNothing);
    });

    testWidgets('shortcuts work after Enter in the search field',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await _search(tester, 'arts');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(container.read(playerControllerProvider).isMuted, isTrue);
      expect(find.byType(SearchResults), findsOneWidget);
    });

    testWidgets('Enter goes from the search field to the first result',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      await tester.enterText(_searchField, 'nfl');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.byType(SearchResults), findsOneWidget,
          reason: 'without the wait for another letter');
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(_watched(container), isEmpty, reason: 'it was only held down');

      final results = find.byType(SearchResults);
      final first = find.descendant(of: results, matching: find.byType(Pressable));
      final card = tester.widget<Material>(find
          .descendant(of: first.first, matching: find.byType(Material))
          .first);
      expect((card.shape! as OutlinedBorder).side.width, 2);

      await _press(tester, LogicalKeyboardKey.enter);
      expect([for (final feed in _raiders.feeds) feed.channel.id],
          contains(_watched(container).single));
    });

    testWidgets('Enter goes to the first result also from far down the list',
        (tester) async {
      await _pump(tester, const HomeScreen(), events: [], channels: [
        for (var i = 10; i < 99; i++) listedChannel(i, 'Sports $i'),
      ]);
      await _search(tester, 'sports');
      await tester.drag(find.byType(SearchResults), const Offset(0, -2000));
      await tester.pump();
      expect(find.text('Sports 10'), findsNothing);

      await tester.showKeyboard(_searchField);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
      final focused = FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<ChannelTile>();
      expect(focused?.channel.name, 'Sports 10');
    });

    testWidgets('Enter leaves the keyboard to the page without results',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.enterText(_searchField, 'nothing like it');
      await _press(tester, LogicalKeyboardKey.enter);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.byType(SearchResults), findsOneWidget,
          reason: 'without the wait for another letter');
      await tester.pump();
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'Home');
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(container.read(playerControllerProvider).isMuted, isTrue);
    });

    testWidgets('on a tablet Enter only closes the keyboard', (tester) async {
      await _pump(tester, const HomeScreen(),
          size: _tablet, platform: TargetPlatform.android);
      await _search(tester, 'nfl');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isFalse);
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'Home');
    });

    testWidgets('shortcuts survive anything that takes the focus away',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.tap(_searchField);
      await tester.pump();
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(container.read(playerControllerProvider).isMuted, isTrue);
    });

    testWidgets('typing never triggers a shortcut', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await tester.tap(_searchField);
      await tester.pump();
      final before = container.read(playerControllerProvider);
      for (final key in [
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.keyM,
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.keyP,
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.backspace,
      ]) {
        await _press(tester, key);
      }
      final after = container.read(playerControllerProvider);
      expect(after.isFullscreen, isFalse);
      expect(after.isPiPMode, isFalse);
      expect(after.isMuted, before.isMuted);
      expect(after.isPlaying, before.isPlaying);
      expect(after.aspectRatioMode, before.aspectRatioMode);
      expect(container.read(channelPanelOpenProvider), isFalse);
      expect(_watched(container), isEmpty);
    });

    testWidgets('Esc clears the search and gives the keyboard back',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await _search(tester, 'titans');
      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.text('titans'), findsNothing);
      expect(find.byType(TodayView), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(container.read(playerControllerProvider).isMuted, isTrue);
    });

    testWidgets('Ctrl+F goes to the search field, but not from fullscreen',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();

      Future<void> pressCtrlF() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await _press(tester, LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }

      await _press(tester, LogicalKeyboardKey.keyF);
      await pressCtrlF();
      expect(_isFullscreen(container), isTrue);
      await _press(tester, LogicalKeyboardKey.escape);
      expect(_isFullscreen(container), isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      await pressCtrlF();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(_isFullscreen(container), isFalse);
    });

    testWidgets('Esc closes the channel list first, then fullscreen',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();

      await _press(tester, LogicalKeyboardKey.keyC);
      expect(container.read(channelPanelOpenProvider), isFalse,
          reason: 'only in fullscreen');
      await _press(tester, LogicalKeyboardKey.keyF);
      await _press(tester, LogicalKeyboardKey.keyC);
      expect(container.read(channelPanelOpenProvider), isTrue);

      await _press(tester, LogicalKeyboardKey.escape);
      expect(container.read(channelPanelOpenProvider), isFalse);
      expect(_isFullscreen(container), isTrue);
      await _press(tester, LogicalKeyboardKey.escape);
      expect(_isFullscreen(container), isFalse);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('C takes the keyboard to the channel list, and everything '
        'still works there', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);

      bool isInList() =>
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<ChannelPanel>() !=
          null;
      PlayerState state() => container.read(playerControllerProvider);
      await _press(tester, LogicalKeyboardKey.keyC);
      expect(isInList(), isTrue);
      await _press(tester, LogicalKeyboardKey.space);
      expect(state().isActive, isTrue);
      await _press(tester, LogicalKeyboardKey.space);
      expect(state().isActive, isFalse);
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(state().isMuted, isTrue);

      await _press(tester, LogicalKeyboardKey.tab);
      final button = FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<FilterButton>();
      expect(button?.label, 'On now');

      for (final key in [LogicalKeyboardKey.keyC, LogicalKeyboardKey.escape]) {
        await _press(tester, key);
        expect(container.read(channelPanelOpenProvider), isFalse);
        await _press(tester, LogicalKeyboardKey.keyC);
        expect(isInList(), isTrue);
      }
      await _press(tester, LogicalKeyboardKey.keyF);
      expect(_isFullscreen(container), isFalse);
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(state().isMuted, isFalse);
      container.read(playerControllerProvider.notifier).stop();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('leaving fullscreen closes the channel list', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      await _press(tester, LogicalKeyboardKey.keyC);
      await _press(tester, LogicalKeyboardKey.keyF);
      expect(_isFullscreen(container), isFalse);
      expect(container.read(channelPanelOpenProvider), isFalse);
    });

    testWidgets('Backspace goes back to the previous channel', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      await _press(tester, LogicalKeyboardKey.backspace);
      expect(_watched(container), isEmpty, reason: 'nothing is playing');

      container.read(currentChannelProvider.notifier).select(_movies);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.backspace);
      expect(_watched(container), [_arts.id]);
    });

    testWidgets('only Backspace works while casting', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        overrides: [_cast(initial: _casting)],
      );
      container.read(currentChannelProvider.notifier).select(_movies);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      await _press(tester, LogicalKeyboardKey.keyM);
      expect(_isFullscreen(container), isFalse);
      expect(container.read(playerControllerProvider).isMuted, isFalse);
      await _press(tester, LogicalKeyboardKey.backspace);
      expect(_watched(container), [_arts.id]);
    });

    testWidgets('Space plays and pauses after a click', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(selectedGroupProvider.notifier).select('Arts');
      await tester.pump();
      await tester.tap(find.byType(ChannelTile));
      await tester.pump();
      final controller = container.read(playerControllerProvider.notifier);
      controller.playChannel(_arts);
      await tester.pump(const Duration(seconds: 1));
      final player = controller.player as FakePlayer;

      player.calls.clear();
      await _press(tester, LogicalKeyboardKey.space);
      expect(player.calls, ['pause']);
      expect(_watched(container), [_arts.id], reason: 'not opened again');

      controller.stop();
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('Space presses the button that was reached with Tab',
        (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      final wasPlaying = container.read(playerControllerProvider).isActive;

      // Today, Favorites
      await _press(tester, LogicalKeyboardKey.tab);
      await _press(tester, LogicalKeyboardKey.tab);
      await _press(tester, LogicalKeyboardKey.space);
      expect(container.read(selectedGroupProvider), favoritesFilterKey);
      expect(container.read(playerControllerProvider).isActive, wasPlaying);
    });
  });

  group('player', () {
    testWidgets('has a sensible width in every window and is never remounted',
        (tester) async {
      final container =
          await _pump(tester, const HomeScreen(), size: _tablet);
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      final player = tester.element(find.byType(PlayerScreen));

      final widths = <double, double>{};
      for (final size in const [
        _tablet,
        _uprightTablet,
        Size(1280, 800),
        Size(1000, 700),
        Size(600, 960),
        Size(2560, 1300),
        _tablet,
      ]) {
        tester.view.physicalSize = size;
        await tester.pump();
        final sidebar = tester.getSize(find.byType(CategorySidebar)).width;
        final width = tester.getSize(find.byType(PlayerScreen)).width;
        widths[size.width] = width.roundToDouble();
        expect(size.width - sidebar - width, greaterThanOrEqualTo(300),
            reason: '$size');
        expect(tester.element(find.byType(PlayerScreen)), same(player),
            reason: '$size');
      }
      expect(widths, {
        1333: 427,
        800: 360,
        1280: 410,
        1000: 360,
        // Too small for everything: the list comes first.
        600: 228,
        2560: 560,
      });
    });

    testGuide('is not started again by a press on what is on, unless it has '
        'failed', (tester) async {
      // A game, a station and a channel of the user all at once.
      final espn = _espn.copyWith(isFavorite: true);
      final container = await _pump(
        tester,
        const HomeScreen(),
        channels: [espn, _movies],
        overrides: _guide,
      );
      container.read(currentChannelProvider.notifier).select(espn);
      final player = container.read(playerControllerProvider.notifier);
      player.playChannel(espn);
      await tester.pump(const Duration(milliseconds: 100));

      Future<void> pressAll() async {
        for (final (group, target) in [
          (todayFilterKey, find.text('Las Vegas Raiders')),
          (todayFilterKey, find.text('ESPN')),
          (guideFilterKey, find.text('Bowl game')),
          (guideFilterKey, find.text('ESPN')),
          ('US Sports', find.byType(ChannelTile)),
        ]) {
          container.read(selectedGroupProvider.notifier).select(group);
          await tester.pump();
          await tester.pump();
          await tester.tap(target);
          await tester.pump(kDoubleTapTimeout);
        }
        await _search(tester, 'espn');
        await tester.tap(find.byType(ChannelTile));
        await tester.pump(kDoubleTapTimeout);
        container.read(channelSearchQueryProvider.notifier).clear();
        await tester.pump();
      }

      await pressAll();
      expect(container.read(playerControllerProvider).isBuffering, isTrue,
          reason: 'still loading');
      expect(_watched(container), isEmpty);

      await tester.pump(const Duration(seconds: 5));
      expect(container.read(playerControllerProvider).error, isNotNull);
      await pressAll();
      expect(_watched(container), List.filled(6, espn.id));
      player.stop();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('says in picture-in-picture that it is loading, or why it is '
        'not playing', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async => switch (call.method) {
          'getBounds' => {'x': 0.0, 'y': 0.0, 'width': 1280.0, 'height': 800.0},
          'isAlwaysOnTop' => false,
          _ => null,
        },
      );
      final container = await _pump(tester, const HomeScreen());
      final channel = _raiders.feeds.last.channel;
      container.read(currentChannelProvider.notifier).select(channel);
      final player = container.read(playerControllerProvider.notifier);
      await player.setPiPMode(true);
      tester.view.physicalSize = const Size(400, 250);
      player.playChannel(channel);
      await tester.pump();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      player.setAutoRetryEnabled(false);
      (player.player as FakePlayer)
          .emitError('Failed to open http://tv.example/somebody/secret/1.ts');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('This channel is not sending anything right now.'),
          findsOneWidget);
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      await tester.tap(find.byTooltip('Exit PiP (double-click)'));
      tester.view.physicalSize = _pc;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(container.read(playerControllerProvider).isPiPMode, isFalse);
      player.stop();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('leaves fullscreen when there is no picture any more',
        (tester) async {
      final container =
          await _pump(tester, const HomeScreen(), overrides: [_cast()]);
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      expect(find.byType(FullscreenPlayerScreen), findsOneWidget);
      (container.read(castControllerProvider.notifier) as _Cast).start();
      await tester.pump();
      await tester.pump();
      expect(_isFullscreen(container), isFalse);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      final other = await _pump(tester, const HomeScreen());
      other.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      other.read(currentChannelProvider.notifier).select(null);
      await tester.pump();
      other.read(currentChannelProvider.notifier).select(_movies);
      await tester.pump();
      expect(_isFullscreen(other), isFalse);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('can be resized within limits', (tester) async {
      final container = await _pump(tester, const HomeScreen());
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      final player = tester.element(find.byType(PlayerScreen));
      double width() => tester.getSize(find.byType(PlayerScreen)).width;

      Future<void> drag(double dx) async {
        final edge = tester.getRect(find.byType(PlayerScreen)).centerLeft;
        final mouse = await tester.startGesture(edge + const Offset(4, 0));
        // Two steps: the first one only starts the drag.
        await mouse.moveBy(Offset(dx.sign * 20, 0));
        await mouse.moveBy(Offset(dx - dx.sign * 20, 0));
        await mouse.up();
        await tester.pump();
      }

      await drag(-1000);
      expect(width(), 560);
      await drag(1000);
      expect(width(), 360);
      await drag(-80);
      expect(width(), inInclusiveRange(410, 450));

      // Also when the window gets smaller afterwards.
      await drag(-1000);
      tester.view.physicalSize = const Size(800, 700);
      await tester.pump();
      expect(width(), 800 - 72 - 300);
      expect(tester.element(find.byType(PlayerScreen)), same(player));
    });

    testWidgets('the pressed channel stays where it is when the player opens',
        (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        channels: [
          for (var i = 0; i < 200; i++) listedChannel(i + 1000, 'Channel $i'),
        ],
        events: [],
      );
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();
      ScrollPosition position() => tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(ChannelGrid),
            matching: find.byType(Scrollable),
          ))
          .position;
      Finder tile(int i) => find.byWidgetPredicate(
          (w) => w is ChannelTile && w.channel.name == 'Channel $i');
      double topOf(int i) => tester.getTopLeft(tile(i)).dy;
      void close() =>
          container.read(currentChannelProvider.notifier).select(null);
      Future<void> dragEdge(double dx) async {
        final edge = tester.getTopLeft(find.byType(PlayerScreen)) +
            const Offset(4, 300);
        final mouse = await tester.startGesture(edge);
        await mouse.moveBy(Offset(dx.sign * 20, 0));
        await mouse.moveBy(Offset(dx - dx.sign * 20, 0));
        await mouse.up();
        await tester.pump();
      }

      position().jumpTo(2900);
      await tester.pump();
      final top = topOf(108);
      await tester.tap(tile(108));
      await tester.pump();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(position().pixels, greaterThan(4000), reason: 'fewer columns');
      expect(topOf(108), moreOrLessEquals(top));

      await _press(tester, LogicalKeyboardKey.keyF);
      expect(find.byType(ChannelGrid), findsNothing);
      await _press(tester, LogicalKeyboardKey.escape);
      expect(topOf(108), moreOrLessEquals(top));

      final open = position().pixels;
      await dragEdge(50);
      expect(position().pixels, isNot(moreOrLessEquals(open)));
      expect(topOf(108), moreOrLessEquals(top));
      await dragEdge(-50);
      expect(position().pixels, moreOrLessEquals(open));

      close();
      await tester.pump();
      expect(topOf(108), moreOrLessEquals(top));
      expect(position().pixels, moreOrLessEquals(2900));

      // It is closed while the video covers the list.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(tile(108));
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      close();
      await tester.pump();
      await tester.pump();
      expect(topOf(108), moreOrLessEquals(top));

      // Whoever scrolls is looking at something else.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(tile(108));
      await tester.pump();
      position().jumpTo(position().pixels + 1000);
      await tester.pump();
      final first = _firstTile(tester);
      close();
      await tester.pump();
      expect(topOf(first.channel.id - 1000), moreOrLessEquals(first.top));
    });

    testWidgets('and when channels above it are gone', (tester) async {
      var channels = [
        for (var i = 0; i < 200; i++) listedChannel(i + 1000, 'Channel $i'),
      ];
      final container = await _pump(
        tester,
        const HomeScreen(),
        channels: channels,
        events: [],
        overrides: [arrangedChannelsProvider.overrideWith((ref) => channels)],
      );
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();
      final list = tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(ChannelGrid),
            matching: find.byType(Scrollable),
          ))
          .position;
      double topOf(int id) => tester
          .getTopLeft(find.byWidgetPredicate(
              (w) => w is ChannelTile && w.channel.id == id))
          .dy;
      Future<void> loseTen() async {
        final before = list.pixels;
        channels = channels.sublist(10);
        container.invalidate(arrangedChannelsProvider);
        await tester.pump();
        expect(list.pixels, isNot(moreOrLessEquals(before)));
      }

      list.jumpTo(2900);
      await tester.pump();
      final top = topOf(1108);
      await tester.tap(find.text('Channel 108'));
      await tester.pump();
      expect(topOf(1108), moreOrLessEquals(top));
      await loseTen();
      expect(topOf(1108), moreOrLessEquals(top));
      // What can be seen is what is going to be scrolled.
      list.jumpTo(list.pixels + 1);
      await tester.pump();
      expect(topOf(1108), moreOrLessEquals(top - 1));

      // Now it is the first one in sight.
      list.jumpTo(list.pixels + 1000);
      await tester.pump();
      final first = _firstTile(tester);
      await loseTen();
      expect(topOf(first.channel.id), moreOrLessEquals(first.top));
    });

    testWidgets('and when a tablet is turned', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        size: _tablet,
        platform: TargetPlatform.android,
        channels: [
          for (var i = 0; i < 200; i++) listedChannel(i + 1000, 'Channel $i'),
        ],
        events: [],
      );
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();
      await tester.drag(find.byType(ChannelGrid), const Offset(0, -700));
      await tester.pump(const Duration(seconds: 1));
      final first = _firstTile(tester);
      for (final size in [_uprightTablet, _tablet, _uprightTablet, _tablet]) {
        tester.view.physicalSize = size;
        await tester.pump();
        final tile = find.byWidgetPredicate(
            (w) => w is ChannelTile && w.channel.id == first.channel.id);
        expect(tester.getTopLeft(tile).dy, moreOrLessEquals(first.top),
            reason: '$size');
      }
      expect(_firstTile(tester).channel, first.channel);
    });
  });

  group('pressing the open page again', () {
    final channels = [
      for (var i = 0; i < 200; i++) listedChannel(i + 1000, 'Channel $i'),
    ];
    final events = [
      for (var i = 0; i < 60; i++)
        testEvent('Visitors $i', 'Hosts $i', firstChannel: 2000 + i),
    ];

    /// Of the page, not of the categories.
    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(find
            .descendant(
              of: find.byType(AnchoredList),
              matching: find.byType(Scrollable),
            )
            .first)
        .position;

    testWidgets('goes to its top', (tester) async {
      await _pump(
        tester,
        const HomeScreen(),
        channels: channels,
        events: events,
        reduceMotion: false,
      );
      for (final page in ['Today', 'All Channels']) {
        await tester.tap(_inSidebar(page));
        await tester.pump(const Duration(seconds: 1));
        final list = position(tester);
        final screen = list.viewportDimension;
        list.jumpTo(3 * screen);
        await tester.pump();
        await tester.tap(_inSidebar(page));
        await tester.pump();
        // Not all of the way.
        expect(list.pixels, screen, reason: page);
        await tester.pump(const Duration(milliseconds: 100));
        expect(list.pixels, inExclusiveRange(0, screen));
        await tester.pump(const Duration(milliseconds: 200));
        expect(list.pixels, 0, reason: page);
        await tester.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('but not with a double click, nor out of a search',
        (tester) async {
      await _pump(
        tester,
        const HomeScreen(),
        channels: channels,
        events: events,
      );
      position(tester).jumpTo(1000);
      await tester.pump();
      await tester.tap(_inSidebar('All Channels'));
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 2; i++) {
        await tester.tap(_inSidebar('Today'));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(position(tester).pixels, 1000);

      await tester.pump(const Duration(seconds: 1));
      await _search(tester, 'hosts');
      expect(find.byType(SearchResults), findsOneWidget);
      await tester.tap(_inSidebar('Today'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TodayView), findsOneWidget);
      expect(position(tester).pixels, 1000);

      await tester.tap(_inSidebar('Today'));
      await tester.pump();
      expect(position(tester).pixels, 0, reason: 'at once without motion');
    });

    testGuide('works for the lists of a phone, not for the guide',
        (tester) async {
      await _pump(
        tester,
        const MobileHomeScreen(),
        size: _phone,
        platform: TargetPlatform.android,
        channels: channels,
        events: events,
        overrides: _guide,
      );
      for (final (label, isAtTop) in [
        ('Today', true),
        ('Channels', true),
        ('Guide', false),
      ]) {
        final tab = find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.text(label),
        );
        await tester.tap(tab);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        position(tester).jumpTo(1000);
        await tester.pump();
        await tester.tap(tab);
        await tester.pump(const Duration(seconds: 1));
        expect(position(tester).pixels, isAtTop ? 0 : 1000, reason: label);

        // The first press only closes a search.
        position(tester).jumpTo(1000);
        await tester.pump();
        await tester.tap(find.byTooltip('Search'));
        await tester.pump();
        await tester.tap(tab);
        await tester.pump(const Duration(seconds: 1));
        expect(_searchField, findsNothing);
        expect(position(tester).pixels, 1000, reason: label);
      }
    });
  });

  group('channel list', () {
    /// Fails if [text] is fainter than its own color.
    Color colorOf(WidgetTester tester, Finder text) {
      expect(find.ancestor(of: text, matching: find.byType(Opacity)),
          findsNothing);
      return tester.renderObject<RenderParagraph>(text).text.style!.color!;
    }

    testWidgets('puts idle slots last, with a pale logo', (tester) async {
      // The guide would not know it if it were one.
      final numbered =
          listedChannel(6, 'Gridiron 01', group: 'NFL', epgId: 'gridiron');
      final channels = [..._channels, numbered];
      final container =
          await _pump(tester, const HomeScreen(), channels: channels);
      container.read(selectedGroupProvider.notifier).select('NFL');
      await tester.pump();
      final tiles = tester.widgetList<ChannelTile>(find.byType(ChannelTile));
      expect(
        [for (final tile in tiles) tile.channel.id],
        [_redZone.id, numbered.id, 100, 101, 110, _idleSlot.id],
      );

      double opacityOf(Channel channel) => tester
          .widget<Opacity>(find.descendant(
            of: find.byWidgetPredicate(
                (w) => w is ChannelTile && w.channel.id == channel.id),
            matching: find.byType(Opacity),
          ))
          .opacity;
      expect(opacityOf(_redZone), 1);
      expect(opacityOf(numbered), 1);
      expect(opacityOf(_idleSlot), lessThan(1));
      expect(
          colorOf(tester, find.text(_idleSlot.name)), FlowColors.dark.muted);
      expect(colorOf(tester, find.text(_redZone.name)),
          isNot(FlowColors.dark.muted));

      // Everything together stays as the playlist has it.
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();
      expect(
        container.read(arrangedChannelsProvider).map((c) => c.id).take(6),
        channels.map((c) => c.id),
      );
    });

    testWidgets('is complete in the first frame', (tester) async {
      final channels = [
        for (var i = 0; i < 200; i++)
          listedChannel(i + 1000, 'Channel $i', group: 'News'),
      ];
      void expectComplete(String when) {
        final first = find.text('Channel 0');
        expect(first.hitTestable(), findsOneWidget, reason: when);
        for (final fade in tester.widgetList<FadeTransition>(find.ancestor(
            of: first, matching: find.byType(FadeTransition)))) {
          expect(fade.opacity.value, 1, reason: when);
        }
      }

      final container = await _pump(
        tester,
        const HomeScreen(),
        channels: channels,
        events: [],
        reduceMotion: false,
      );
      for (final group in ['News', null]) {
        container.read(selectedGroupProvider.notifier).select(group);
        await tester.pump();
        expectComplete('$group');
      }

      final list = tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(ChannelGrid),
            matching: find.byType(Scrollable),
          ))
          .position;
      list.jumpTo(3000);
      await tester.pump(const Duration(seconds: 1));
      list.jumpTo(0);
      await tester.pump();
      expectComplete('after scrolling');

      container.read(currentChannelProvider.notifier).select(channels.first);
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.keyF);
      expect(find.byType(ChannelGrid), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expectComplete('after fullscreen');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      // The change of the tab is the only movement on a phone.
      await _pump(
        tester,
        const MobileHomeScreen(),
        channels: channels,
        events: [],
        size: _phone,
        reduceMotion: false,
      );
      await tester.tap(find.text('Channels'));
      await tester.pump();
      await tester.pump(MotionTokens.base);
      expectComplete('on a phone');
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('idle slots can be read on a phone, too', (tester) async {
      await _pump(tester, const MobileHomeScreen(), size: _phone);
      await tester.tap(find.text('Channels'));
      await tester.pump();
      final name = find.text(_idleSlot.name);
      expect(colorOf(tester, name), FlowColors.dark.muted);
      final group = find.descendant(
        of: find.ancestor(of: name, matching: find.byType(Pressable)),
        matching: find.text('NFL'),
      );
      expect(colorOf(tester, group), FlowColors.dark.muted);
    });

    testWidgets('a double click only counts once', (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        channels: [
          for (var i = 0; i < 40; i++) listedChannel(i + 1000, 'Channel $i'),
        ],
        events: [],
      );
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();
      ChannelTile tileAt(Offset place) => tester
          .widgetList<ChannelTile>(find.byType(ChannelTile))
          .firstWhere((tile) =>
              tester.getRect(find.byWidget(tile)).contains(place));

      final place = tester.getCenter(find.text('Channel 7'));
      await tester.tapAt(place);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tileAt(place).channel.id, isNot(1007),
          reason: 'the player has moved it');
      await tester.tapAt(place);
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [1007]);

      await tester.tapAt(place);
      await tester.pump();
      expect(_watched(container), [1007, tileAt(place).channel.id]);
    });

    testWidgets('shows games by their teams and TV channels by their name',
        (tester) async {
      final container = await _pump(
        tester,
        const HomeScreen(),
        programs: [
          testProgram(
            'movies',
            'Casablanca',
            start: testNow.subtract(const Duration(hours: 1)),
            end: testNow.add(const Duration(hours: 1)),
          ),
          testProgram(
            'zone',
            'Red Zone',
            start: testNow.subtract(const Duration(hours: 1)),
            end: testNow.add(const Duration(hours: 1)),
          ),
        ],
        channels: [
          ..._channels,
          listedChannel(7, 'Red Zone', group: 'Other', epgId: 'zone'),
        ],
      );
      container.read(selectedGroupProvider.notifier).select(null);
      await tester.pump();

      Finder inTile(int id, String text) => find.descendant(
            of: find.byWidgetPredicate(
                (w) => w is ChannelTile && w.channel.id == id),
            matching: find.text(text),
          );
      for (final text in [
        'NFL',
        'Las Vegas Raiders',
        'Tennessee Titans',
        'Started 7:00 PM',
        'NFL 00',
      ]) {
        expect(inTile(100, text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('NFL 00: '), findsNothing);
      expect(inTile(110, '9:00 PM'), findsOneWidget);
      expect(inTile(210, 'Sun 8:00 PM'), findsOneWidget);

      expect(inTile(_espn.id, 'US: ESPN'), findsOneWidget);
      expect(inTile(_espn.id, _raiders.title), findsOneWidget);
      expect(inTile(_movies.id, 'Classic Movies'), findsOneWidget);
      expect(inTile(_movies.id, 'Casablanca, until 9:00 PM'), findsOneWidget);
      // Not its own name again.
      expect(inTile(7, 'Red Zone'), findsOneWidget);
      expect(inTile(7, 'Until 9:00 PM'), findsOneWidget);
    });

    testWidgets('has a star that can be seen and is not on the logo',
        (tester) async {
      for (final (theme, colors) in [
        (AppTheme.darkTheme, FlowColors.dark),
        (AppTheme.lightTheme, FlowColors.light),
      ]) {
        final container =
            await _pump(tester, const HomeScreen(), theme: theme);
        container.read(selectedGroupProvider.notifier).select('Arts');
        await tester.pump();
        final star = find.byTooltip('Add to Favorites');
        expect(
          tester
              .widget<IconButton>(find.ancestor(
                  of: find.byIcon(Icons.star_border).last,
                  matching: find.byType(IconButton)))
              .color,
          colors.muted,
        );
        expect(tester.getSize(star).shortestSide, greaterThanOrEqualTo(44));
        // Where the logo would be.
        expect(
          tester.getRect(star).overlaps(tester.getRect(find.text('AR'))),
          isFalse,
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('placeholders shimmer in both themes', (tester) async {
      for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: const SkeletonChannelGrid(),
        ));
        final colors =
            tester.widget<Shimmer>(find.byType(Shimmer)).gradient.colors;
        final base = colors.first.computeLuminance() + 0.05;
        final highlight = colors[2].computeLuminance() + 0.05;
        final contrast = base > highlight ? base / highlight : highlight / base;
        expect(contrast, greaterThan(1.2));
      }
    });
  });

  group('back on a tablet', () {
    Future<ProviderContainer> pumpTablet(
      WidgetTester tester,
      VoidCallback onExit, {
      Size size = _tablet,
    }) =>
        _pump(
          tester,
          TouchHome(onExit: onExit),
          size: size,
          platform: TargetPlatform.android,
        );

    testWidgets('closes one thing after the other', (tester) async {
      var exits = 0;
      final container = await pumpTablet(tester, () => exits++);
      container.read(currentChannelProvider.notifier).select(_espn);
      await _search(tester, 'titans');
      await container
          .read(playerControllerProvider.notifier)
          .setFullscreen(true);
      container.read(channelPanelOpenProvider.notifier).toggle();
      await tester.pump();

      await _goBack(tester);
      expect(container.read(channelPanelOpenProvider), isFalse);
      expect(_isFullscreen(container), isTrue);

      await _goBack(tester);
      expect(_isFullscreen(container), isFalse);
      expect(find.byType(SearchResults), findsOneWidget);

      // Next to the player, and nothing is lost with it.
      await _goBack(tester);
      expect(find.byType(SearchResults), findsNothing);
      expect(find.text('titans'), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);

      await _goBack(tester);
      expect(container.read(currentChannelProvider), isNull);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(exits, 0);

      await _goBack(tester);
      expect(exits, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('leads from any list to where Today was left',
        (tester) async {
      var exits = 0;
      final container =
          await pumpTablet(tester, () => exits++, size: const Size(1000, 600));
      ScrollPosition today() => tester
          .state<ScrollableState>(find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first)
          .position;
      today().jumpTo(60);
      await tester.pump();
      for (final group in [favoritesFilterKey, null, 'NFL']) {
        container.read(selectedGroupProvider.notifier).select(group);
        await tester.pump();
        expect(find.byType(TodayView), findsNothing);
        await _goBack(tester);
        expect(today().pixels, 60, reason: '$group');
      }
      expect(exits, 0);
    });

    testWidgets('closes a search that was typed just now', (tester) async {
      var exits = 0;
      await pumpTablet(tester, () => exits++);
      await tester.enterText(_searchField, 'titans');
      await tester.pump(const Duration(milliseconds: 100));
      await _goBack(tester);
      expect(exits, 0);
      expect(find.text('titans'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TodayView), findsOneWidget);
    });

    testWidgets('gives the header its title back', (tester) async {
      final container =
          await pumpTablet(tester, () {}, size: _uprightTablet);
      container.read(currentChannelProvider.notifier).select(_espn);
      await tester.pump();
      await tester.tap(_searchField);
      await tester.pump();
      expect(find.text('Sat, Dec 26'), findsNothing);
      await _goBack(tester);
      expect(find.text('Sat, Dec 26'), findsOneWidget);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });
  });

  testWidgets('a double click does not press the player that opens there',
      (tester) async {
    final container = await _pump(
      tester,
      const HomeScreen(),
      channels: const [],
      events: [
        for (var i = 0; i < 15; i++)
          testEvent(
            'Visitors $i',
            'Hosts $i',
            // Two leagues, for the row with the filter.
            league: i.isEven ? League.nfl : League.nba,
            feeds: 3,
            firstChannel: 1000 + 10 * i,
          ),
      ],
    );
    // In the right column. The player has another event there, "Try another
    // feed", and the fullscreen button.
    for (final place in const [
      Offset(1100, 514),
      Offset(1100, 418),
      Offset(1240, 298),
    ]) {
      _watched(container).clear();
      await tester.tapAt(place);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(find.byType(PlayerScreen)).contains(place), isTrue);
      await tester.tapAt(place);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_watched(container), hasLength(1), reason: 'at $place');
      expect(_isFullscreen(container), isFalse, reason: 'at $place');

      // The same place works a moment later.
      if (place.dy > 400) {
        await tester.tapAt(place);
        await tester.pump(const Duration(milliseconds: 500));
        expect(_watched(container), hasLength(2), reason: 'at $place');
      }
      container.read(currentChannelProvider.notifier).select(null);
      await tester.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('games that are over are listed last, without loud colors',
      (tester) async {
    final over = listedChannel(
        7, 'NFL 02: Bears vs Packers (12.25 1:00PM ET)', group: 'NFL');
    final container = await _pump(
      tester,
      const HomeScreen(),
      channels: [over, _redZone],
      events: const [],
      finished: {over.id},
    );
    container.read(selectedGroupProvider.notifier).select('NFL');
    await tester.pump();
    final tiles = tester.widgetList<ChannelTile>(find.byType(ChannelTile));
    expect([for (final tile in tiles) tile.channel.id], [_redZone.id, over.id]);
    expect(
      find.descendant(
        of: find.byWidget(tiles.last),
        matching: find.byIcon(Icons.sports_football),
      ),
      findsOneWidget,
    );
    expect(find.text('N0'), findsNothing);
  });

  testWidgets('screen readers get the titles one by one', (tester) async {
    final semantics = tester.ensureSemantics();
    final container = await _pump(
      tester,
      const HomeScreen(),
      platform: TargetPlatform.android,
      overrides: [_cast()],
    );
    container.read(currentChannelProvider.notifier).select(_espn);
    await tester.pump();
    expect(find.bySemanticsLabel('My playlist'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Today').last),
      isSemantics(label: 'Today', isHeader: true, isButton: false),
    );
    expect(
      tester.getSemantics(find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.text('Raiders at Titans'),
      )).rect.height,
      lessThan(100),
    );

    final buttons = <SemanticsData>[];
    bool visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.flagsCollection.isButton) buttons.add(data);
      node.visitChildren(visit);
      return true;
    }

    visit(tester.getSemantics(find.byType(HomeScreen)));
    expect(buttons.where((button) => button.tooltip == 'Cast to device'),
        hasLength(1));
    expect(
      [
        for (final button in buttons)
          if (!button.hasAction(SemanticsAction.tap)) button.label,
      ],
      isEmpty,
    );
    semantics.dispose();
  });

  testWidgets('without a playlist there is a button to add one',
      (tester) async {
    await _pump(tester, const HomeScreen(), hasPlaylist: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Add Playlist'), findsOneWidget);
    expect(find.byType(CategorySidebar), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await _pump(
      tester,
      const MobileHomeScreen(),
      size: _phone,
      platform: TargetPlatform.android,
      hasPlaylist: false,
    );
    for (final label in ['Today', 'Channels', 'Favorites', 'Guide']) {
      await tester.tap(find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text(label),
      ));
      await tester.pump();
      expect(find.text('Add Playlist'), findsOneWidget, reason: label);
      expect(
        find.widgetWithText(AppBar, label == 'Guide' ? 'TV Guide' : label),
        findsOneWidget,
      );
      expect(find.byTooltip('Update the TV guide'), findsNothing);
    }
  });

  group('large texts', () {
    for (final size in [_pc, _uprightTablet]) {
      testGuide('fit on $size', (tester) async {
        final container = await _pump(
          tester,
          const HomeScreen(),
          size: size,
          textScale: 1.5,
          lastRefresh: DateTime.now(),
          epgUpdatedAt: DateTime.now(),
          overrides: _guide,
        );
        for (final group in [
          todayFilterKey,
          guideFilterKey,
          null,
          'NFL',
          favoritesFilterKey,
        ]) {
          container.read(selectedGroupProvider.notifier).select(group);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$group');
        }
      });
    }

    testWidgets('fit on a phone', (tester) async {
      await _pump(
        tester,
        const MobileHomeScreen(),
        size: _phone,
        textScale: 1.5,
        platform: TargetPlatform.android,
      );
      await tester.tap(find.text('Channels'));
      await tester.pump();
      expect(find.text('Tennessee Titans'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('phone', () {
    Future<ProviderContainer> pumpPhone(
      WidgetTester tester, {
      Widget home = const MobileHomeScreen(),
      ThemeData? theme,
    }) =>
        _pump(
          tester,
          home,
          size: _phone,
          theme: theme,
          platform: TargetPlatform.android,
        );

    Finder tab(String label) => find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.text(label),
        );
    Finder inAppBar(String text) => find.descendant(
          of: find.byType(AppBar),
          matching: find.text(text),
        );

    testWidgets('starts with Today, and the title follows the tab',
        (tester) async {
      await pumpPhone(tester);
      expect(tester.widget<TodayView>(find.byType(TodayView)).compact, isTrue);
      expect(inAppBar('Today'), findsOneWidget);
      expect(inAppBar('Sat, Dec 26'), findsOneWidget);
      expect(find.byTooltip('Search'), findsOneWidget);

      for (final label in ['Channels', 'Favorites']) {
        await tester.tap(tab(label));
        await tester.pump();
        expect(inAppBar(label), findsOneWidget);
        expect(inAppBar('Sat, Dec 26'), findsNothing);
        expect(find.byTooltip('Search'), findsOneWidget);
      }
      expect(find.text('Red Zone'), findsOneWidget);
    });

    testWidgets('leaves the app bar to the settings', (tester) async {
      useTestDatabase();
      await pumpPhone(tester);
      await tester.tap(tab('Settings'));
      await tester.pump();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byTooltip('Search'), findsNothing);
      expect(find.byTooltip('Update the TV guide'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testGuide('has the guide as a list, with search and update',
        (tester) async {
      final container = await _pump(
        tester,
        const MobileHomeScreen(),
        size: _phone,
        platform: TargetPlatform.android,
        overrides: [
          ..._guide,
          epgManagerProvider.overrideWith(_FakeEpgManager.new),
        ],
      );
      expect(find.byTooltip('Update the TV guide'), findsNothing);
      await tester.tap(tab('Guide'));
      await tester.pump();
      await tester.pump();
      expect(
          tester.widget<GuideView>(find.byType(GuideView)).compact, isTrue);
      expect(find.byType(GuideList), findsOneWidget);
      expect(inAppBar('TV Guide'), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);

      final update = find.byTooltip('Update the TV guide');
      expect(tester.getSize(update).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(update);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect((container.read(epgManagerProvider) as _FakeEpgManager).calls, 1);
      expect(
          find.textContaining('Could not update the TV guide'), findsOneWidget);

      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      expect(find.byType(GuideView), findsOneWidget,
          reason: 'nothing to search for yet');
      await _search(tester, 'titans');
      expect(find.byType(SearchResults), findsOneWidget);
      expect(find.byType(GuideView), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      expect(find.byType(GuideView), findsOneWidget);
      expect(inAppBar('TV Guide'), findsOneWidget);
    });

    testGuide('comes back to the same place and time of the guide',
        (tester) async {
      var exits = 0;
      final container = await _pump(
        tester,
        TouchHome(onExit: () => exits++),
        size: _phone,
        platform: TargetPlatform.android,
        overrides: _guide,
      );
      await tester.tap(tab('Guide'));
      await tester.pump();
      await tester.pump();
      final tomorrow = find.widgetWithText(FilterButton, 'Sun 8:00 PM');
      await tester.ensureVisible(tomorrow);
      await tester.tap(tomorrow);
      await tester.pump();
      await tester.pump();
      ScrollPosition position() => tester
          .state<ScrollableState>(find.descendant(
            of: find.byType(GuideList),
            matching: find.byType(Scrollable),
          ))
          .position;
      position().jumpTo(1000);
      await tester.pump();

      // It is on tomorrow, so there is more about it first.
      await tester.tap(find.textContaining(RegExp(r'^Program \d+ tomorrow$')).at(4));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.textContaining('Watch Station'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), hasLength(1));
      expect(find.byType(GuideView), findsNothing);

      // Long enough for what was read to be forgotten.
      await tester.pump(const Duration(minutes: 1));
      await _goBack(tester);
      await tester.pump();
      expect(container.read(currentChannelProvider), isNull);
      expect(find.byType(GuideList), findsOneWidget);
      expect(position().pixels, 1000);
      expect(container.read(guideTimeProvider), DateTime(2026, 12, 27, 20));
      expect(find.textContaining('tomorrow'), findsWidgets);
      await _goBack(tester);
      expect(inAppBar('Today'), findsOneWidget);
      expect(exits, 0);
      await _goBack(tester);
      expect(exits, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('back leads from every tab to Today', (tester) async {
      useTestDatabase();
      var exits = 0;
      final container =
          await pumpPhone(tester, home: TouchHome(onExit: () => exits++));
      // The category of the Channels tab, also while another one is open.
      container.read(selectedGroupProvider.notifier).select('NFL');
      for (final label in ['Channels', 'Favorites', 'Settings']) {
        await tester.tap(tab(label));
        await tester.pump();
        expect(inAppBar('Today'), findsNothing);
        await _goBack(tester);
        expect(inAppBar('Today'), findsOneWidget, reason: label);
        expect(find.byType(TodayView), findsOneWidget);
      }
      expect(container.read(selectedGroupProvider), 'NFL');
      expect(exits, 0);
      await _goBack(tester);
      expect(exits, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('has a way out of Today without games', (tester) async {
      final container = await _pump(
        tester,
        const MobileHomeScreen(),
        size: _phone,
        platform: TargetPlatform.android,
        events: [],
      );
      container.read(selectedGroupProvider.notifier).select('Arts');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'All Channels'));
      await tester.pump();
      expect(inAppBar('Channels'), findsOneWidget);
      expect(find.text('Classic Movies'), findsOneWidget);
    });

    testWidgets('going back closes the search before the app', (tester) async {
      var exits = 0;
      final container =
          await pumpPhone(tester, home: TouchHome(onExit: () => exits++));
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(find.byType(TodayView), findsOneWidget,
          reason: 'nothing to search for yet');
      await _goBack(tester);
      expect(_searchField, findsNothing);

      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await _search(tester, 'titans');
      expect(tester.widget<SearchResults>(find.byType(SearchResults)).compact,
          isTrue);
      await _goBack(tester);
      expect(exits, 0);
      expect(find.byType(SearchResults), findsNothing);
      expect(find.byType(TodayView), findsOneWidget);
      expect(inAppBar('Today'), findsOneWidget);
      expect(container.read(channelSearchQueryProvider), isEmpty);

      await _goBack(tester);
      expect(exits, 1);
    });

    testWidgets('comes back to the results after a channel', (tester) async {
      var exits = 0;
      final container =
          await pumpPhone(tester, home: TouchHome(onExit: () => exits++));
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await _search(tester, 'arts');
      await tester.tap(find.text('Arts').first);
      await tester.pump();
      expect(container.read(currentChannelProvider), _arts);
      expect(find.byType(SearchResults), findsNothing);

      // The player is in front of them.
      await _goBack(tester);
      expect(container.read(currentChannelProvider), isNull);
      expect(find.byType(SearchResults), findsOneWidget);
      expect(find.text('arts'), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isFalse,
          reason: 'the keyboard would cover the results');
      await _goBack(tester);
      expect(find.byType(SearchResults), findsNothing);
      expect(exits, 0);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('another tab closes the search', (tester) async {
      final container = await pumpPhone(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await _search(tester, 'titans');
      await tester.tap(tab('Channels'));
      await tester.pump();
      expect(container.read(channelSearchQueryProvider), isEmpty);
      expect(inAppBar('Channels'), findsOneWidget);
    });

    testWidgets('filters channels by category', (tester) async {
      for (final (theme, colors) in [
        (AppTheme.darkTheme, FlowColors.dark),
        (AppTheme.lightTheme, FlowColors.light),
      ]) {
        final container = await pumpPhone(tester, theme: theme);
        expect(container.read(selectedGroupProvider), todayFilterKey);
        await tester.tap(tab('Channels'));
        await tester.pump();

        FilterChip chip(String label) =>
            tester.widget(find.widgetWithText(FilterChip, label));
        expect(chip('All').selected, isTrue);
        expect(chip('All').selectedColor, colors.selected);
        expect(chip('All').labelStyle!.color, colors.onSelected);
        expect(find.text('Classic Movies'), findsOneWidget);
        // The same order as in the sidebar.
        expect(
          tester.getTopLeft(find.widgetWithText(FilterChip, 'NFL')).dx,
          lessThan(tester.getTopLeft(find.widgetWithText(FilterChip, 'NBA')).dx),
        );

        await tester.tap(find.widgetWithText(FilterChip, 'NFL'));
        await tester.pump();
        expect(chip('All').selected, isFalse);
        expect(chip('NFL').selected, isTrue);
        expect(find.text('Classic Movies'), findsNothing);
        expect(find.text('Las Vegas Raiders'), findsNWidgets(2));
        expect(find.text('Started\n7:00 PM'), findsNWidgets(2));
        expect(find.text('NFL 01'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(_idleSlot.name)).dy,
          greaterThan(tester.getTopLeft(find.text('Chicago Bears')).dy),
        );
        await tester.pumpWidget(const SizedBox());
      }
    });
  });
}
