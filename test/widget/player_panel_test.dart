import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_panel_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flowtv/presentation/screens/player/fullscreen_player_screen.dart';
import 'package:flowtv/presentation/screens/player/mobile_player_screen.dart';
import 'package:flowtv/presentation/screens/player/player_screen.dart';
import 'package:flowtv/presentation/widgets/today/channel_panel.dart';
import 'package:flowtv/presentation/widgets/today/event_tile.dart';
import 'package:flowtv/presentation/widgets/today/feed_bar.dart';
import 'package:flowtv/presentation/widgets/video_player_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../helpers/fake_player.dart';
import '../helpers/today_fixtures.dart';

final _espn = listedChannel(
  1,
  'US: ESPN',
  group: 'US Sports',
  epgId: 'espn',
  lastWatched: testNow.subtract(const Duration(hours: 1)),
);
final _news = listedChannel(2, 'City News', group: 'News');

final _raiders = testEvent(
  'Las Vegas Raiders',
  'Tennessee Titans',
  feeds: 4,
  firstChannel: 100,
);
final _broncos = testEvent(
  'Denver Broncos',
  'Kansas City Chiefs',
  firstChannel: 200,
);
final _blazers = testEvent(
  'Portland Trail Blazers',
  'Washington Wizards',
  league: League.nba,
  // On for longer than all others.
  start: testNow.subtract(const Duration(hours: 2)),
  firstChannel: 300,
);
final _packers = testEvent(
  'Green Bay Packers',
  'Chicago Bears',
  start: testNow.add(const Duration(minutes: 20)),
  firstChannel: 400,
);
final _events = [_blazers, _raiders, _broncos, _packers];

/// [event] with ESPN as its first feed, which the guide says shows it.
SportEvent _onEspn(SportEvent event) => SportEvent(
      id: event.id,
      league: event.league,
      teams: event.teams,
      title: event.title,
      start: event.start,
      end: event.end,
      feeds: [
        EventFeed(channel: _espn, label: 'ESPN', isNetwork: true),
        ...event.feeds,
      ],
    );

class _FixedNow extends NowNotifier {
  @override
  DateTime build() => testNow;
}

/// Counts what is asked of the window, which there is none of in a test.
class _Player extends PlayerControllerNotifier {
  int fullscreenToggles = 0;

  @override
  Future<void> toggleFullscreen() async => fullscreenToggles++;

  void show(PlayerState state) => this.state = state;
}

class _Cast extends CastControllerNotifier {
  _Cast(this._isConnected);

  final bool _isConnected;
  final List<String> titles = [];

  CastSessionState _session({CastFailure? failure}) => CastSessionState(
        isConnected: true,
        connectedDevice: CastDeviceInfo(id: 'tv', name: 'Living Room TV'),
        playbackState: CastPlaybackState.playing,
        failure: failure,
      );

  @override
  CastState build() => _isConnected
      ? CastState(isSupported: true, sessionState: _session())
      : const CastState(isSupported: true);

  void start() => state = state.copyWith(sessionState: _session());

  void fail(CastFailure failure) =>
      state = state.copyWith(sessionState: _session(failure: failure));

  @override
  Future<void> disconnect() async =>
      state = state.copyWith(sessionState: const CastSessionState());

  @override
  Future<void> releaseStream() async {}

  @override
  Future<bool> castMedia({
    required String url,
    required String title,
    String? subtitle,
    String? imageUrl,
    String contentType = 'application/x-mpegurl',
  }) async {
    titles.add(title);
    start();
    return true;
  }
}

/// The stored channels. Gives a star and remembers visits like the real one.
class _Store extends ChannelManager {
  _Store(this.channels);

  List<Channel> channels;
  final _changes = StreamController<List<Channel>>.broadcast();

  /// Visits come after everything the channels were made with.
  DateTime _clock = testNow;

  Stream<List<Channel>> watch() async* {
    yield channels;
    yield* _changes.stream;
  }

  void _change(int id, Channel Function(Channel channel) change) {
    channels = [
      for (final channel in channels)
        channel.id == id ? change(channel) : channel,
    ];
    _changes.add(channels);
  }

  @override
  Future<void> toggleFavorite(int channelId) async => _change(
        channelId,
        (channel) => channel.copyWith(isFavorite: !channel.isFavorite),
      );

  @override
  Future<void> markAsWatched(int channelId) async {
    _clock = _clock.add(const Duration(seconds: 1));
    _change(channelId, (channel) => channel.copyWith(lastWatched: Value(_clock)));
  }
}

class _App {
  _App(this.tester, this.container, this.players);

  final WidgetTester tester;
  final ProviderContainer container;
  final FakePlayers players;

  _Player get player =>
      container.read(playerControllerProvider.notifier) as _Player;
  _Cast get cast => container.read(castControllerProvider.notifier) as _Cast;
  int? get currentId => container.read(currentChannelProvider)?.id;

  /// The ids of the channels that were opened on this device.
  List<String> get opened =>
      [for (final player in players.created) ...player.opened];

  Future<void> wait([int ms = 600]) async {
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await wait();
  }

  /// Close the player, so that no timer is left.
  Future<void> finish() async {
    player.stop();
    await wait(6000);
  }
}

void main() {
  setUp(mockWakelock);

  Future<_App> pumpPlayer(
    WidgetTester tester,
    Widget screen, {
    required Size size,
    Channel? current,
    List<SportEvent>? events,
    List<EpgProgram> programs = const [],
    double textScale = 1,
    bool isCasting = false,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    final shown = events ?? _events;
    final store = _Store([
      _espn,
      _news,
      for (final event in shown)
        for (final feed in event.feeds) feed.channel,
    ]);
    final players = FakePlayers()
      ..alive.addAll(store.channels.map((channel) => channel.streamUrl));
    final container = ProviderContainer(overrides: [
      ...players.overrides,
      nowProvider.overrideWith(_FixedNow.new),
      sportEventsProvider.overrideWithValue(AsyncData(shown)),
      programsOnNowProvider.overrideWithValue({
        for (final program in programs) program.channelId: program,
      }),
      channelsProvider.overrideWith((ref) => store.watch()),
      channelManagerProvider.overrideWithValue(store),
      playerControllerProvider.overrideWith(_Player.new),
      castControllerProvider.overrideWith(() => _Cast(isCasting)),
    ]);
    addTearDown(container.dispose);
    container
        .read(currentChannelProvider.notifier)
        .select(current ?? _raiders.feeds.first.channel);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: screen),
      ),
    ));
    final app = _App(tester, container, players);
    await app.wait();
    return app;
  }

  Future<_App> pumpPanel(
    WidgetTester tester, {
    Size size = const Size(410, 750),
    Channel? current,
    List<SportEvent>? events,
    List<EpgProgram> programs = const [],
    double textScale = 1,
    bool isCasting = false,
    ThemeData? theme,
  }) =>
      pumpPlayer(
        tester,
        const PlayerScreen(),
        size: size,
        current: current,
        events: events,
        programs: programs,
        textScale: textScale,
        isCasting: isCasting,
        theme: theme,
      );

  List<String> alsoOnNow(WidgetTester tester) => [
        for (final tile in tester.widgetList<EventTile>(find.byType(EventTile)))
          tile.event.title,
      ];

  group('title', () {
    testWidgets('of an event', (tester) async {
      await pumpPanel(tester);
      expect(find.text('Raiders at Titans'), findsOneWidget);
      expect(find.text('NFL, started 7:00 PM'), findsOneWidget);
    });

    testWidgets('of an event that has not started', (tester) async {
      await pumpPanel(tester, current: _packers.feeds.first.channel);
      expect(find.text('NFL, starts 8:20 PM'), findsOneWidget);
    });

    testWidgets('of a regular channel with a guide', (tester) async {
      await pumpPanel(
        tester,
        current: _espn,
        programs: [
          testProgram(
            'espn',
            'College Football',
            start: testNow.subtract(const Duration(hours: 2)),
            end: testNow.add(const Duration(hours: 1)),
          ),
        ],
      );
      expect(find.text('ESPN'), findsOneWidget);
      expect(find.text('College Football, until 9:00 PM'), findsOneWidget);
    });

    testWidgets('of a regular channel without a guide', (tester) async {
      await pumpPanel(tester, current: _news);
      expect(find.text('City News'), findsOneWidget);
      expect(find.text('News'), findsOneWidget);
    });
  });

  testWidgets('the star follows the channel', (tester) async {
    await pumpPanel(tester, current: _news);
    await tester.tap(find.byTooltip('Add to Favorites'));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Remove from Favorites'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from Favorites'));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Add to Favorites'), findsOneWidget);
  });

  group('layout', () {
    testWidgets('the video fills the width of the panel, with the buttons below',
        (tester) async {
      await pumpPanel(tester);
      final video = tester.getRect(find.byType(Video));
      expect(video.width, 410);
      expect(video.height, closeTo(410 * 9 / 16, 0.1));
      expect(
        tester.getRect(find.byType(PlayPauseButton)).top,
        greaterThanOrEqualTo(video.bottom),
      );
    });

    testWidgets('the video is never built anew', (tester) async {
      final app = await pumpPanel(tester);
      final video = tester.element(find.byType(Video));

      for (final size in const [Size(300, 750), Size(560, 500), Size(800, 400)]) {
        tester.view.physicalSize = size;
        await app.wait(100);
        expect(tester.element(find.byType(Video)), same(video));
      }
      for (final mode in AspectRatioMode.values) {
        app.player.setAspectRatioMode(mode);
        await app.wait(100);
        expect(tester.element(find.byType(Video)), same(video));
      }
      await app.tap(find.text('Try another feed'));
      expect(tester.element(find.byType(Video)), same(video));
      app.cast.start();
      await app.wait(100);
      expect(tester.element(find.byType(Video)), same(video));
      await app.finish();
    });

    testWidgets('buttons stay in view while the list scrolls', (tester) async {
      final app = await pumpPanel(
        tester,
        events: [
          _raiders,
          for (var i = 0; i < 20; i++)
            testEvent('Away $i', 'Home $i', firstChannel: 500 + i),
        ],
      );
      final before = tester.getRect(find.byType(PlayPauseButton));
      expect(find.byType(EventTile).evaluate().length, lessThan(15),
          reason: 'only those that can be seen are built');
      await tester.drag(find.text('Away 2'), const Offset(0, -200));
      await app.wait();
      expect(find.text('Away 0').hitTestable(), findsNothing);
      expect(tester.getRect(find.byType(PlayPauseButton)), before);
    });

    testWidgets('everything below the video scrolls in a low panel',
        (tester) async {
      final app = await pumpPanel(tester, size: const Size(560, 500));
      expect(find.text('Also on now').hitTestable(), findsNothing);
      await tester.drag(find.text('Feed 1 of 4'), const Offset(0, -200));
      await app.wait();
      expect(find.byType(PlayPauseButton).hitTestable(), findsNothing);
      expect(find.text('Denver Broncos').hitTestable(), findsOneWidget);
    });

    for (final width in const [300.0, 360.0, 560.0]) {
      for (final height in const [500.0, 750.0]) {
        testWidgets('has room for large texts at $width x $height',
            (tester) async {
          final app = await pumpPanel(
            tester,
            size: Size(width, height),
            textScale: 1.5,
          );
          // Every state that has something to say on the video.
          for (final state in const [
            PlayerState(isBuffering: true, isWaitingForConnection: true),
            PlayerState(isPrebuffering: true),
            PlayerState(isReconnecting: true, retryAttempt: 1),
            PlayerState(
              isReconnecting: true,
              retryAttempt: 1,
              isWaitingForConnection: true,
            ),
            PlayerState(error: 'Failed', hadPicture: true),
          ]) {
            app.player.show(state);
            await app.wait(300);
          }
          expect(find.text('Retry').hitTestable(), findsOneWidget);

          app.cast.start();
          await app.wait(300);
          app.cast.fail(CastFailure.noConnection);
          await app.wait(300);
          await tester.ensureVisible(find.text('Stop Casting'));
          await app.wait(100);
          expect(find.text('Stop Casting').hitTestable(), findsOneWidget);
        });
      }
    }

    testWidgets('an error never shows the address, which has the login in it',
        (tester) async {
      final semantics = tester.ensureSemantics();
      for (final screen in [
        const PlayerScreen(),
        const FullscreenPlayerScreen(),
        MobilePlayerScreen(channel: _espn, onBack: () {}),
      ]) {
        final app =
            await pumpPlayer(tester, screen, size: const Size(410, 750));
        app.player.show(const PlayerState(
            error: 'Failed to open http://tv.example/somebody/secret/1.ts'));
        await app.wait(300);
        expect(find.text('This channel is not sending anything right now.'),
            findsOneWidget);
        for (final part in ['tv.example', 'somebody', 'secret']) {
          expect(find.textContaining(part), findsNothing);
          expect(find.bySemanticsLabel(RegExp(part)), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
      }
      semantics.dispose();
    });

    testWidgets('an error after a picture says that the connection was lost',
        (tester) async {
      final app = await pumpPanel(tester);
      app.player.show(const PlayerState(error: 'Failed', hadPicture: true));
      await app.wait(300);
      final text = find.text('The connection was lost. '
          'This channel is not sending anything right now.');
      expect(text, findsOneWidget);
      app.player.show(const PlayerState(isBuffering: true));
      await app.wait(100);
      expect(text, findsOneWidget, reason: 'it does not change while it fades');
    });

    testWidgets('a reconnect says why it takes longer', (tester) async {
      final app = await pumpPanel(tester);
      app.player.show(const PlayerState(isReconnecting: true, retryAttempt: 1));
      await app.wait(300);
      expect(find.text('Attempt 1 of 3'), findsOneWidget);
      app.player.show(const PlayerState(
        isReconnecting: true,
        retryAttempt: 1,
        isWaitingForConnection: true,
      ));
      await app.wait(300);
      expect(find.text('Attempt 1 of 3'), findsNothing);
      expect(find.textContaining('Waiting for a free one'), findsOneWidget);
    });

    testWidgets('the reason for a long wait does not move the circle',
        (tester) async {
      final app = await pumpPanel(tester);
      final circle = find.byType(CircularProgressIndicator);
      app.player.show(const PlayerState(isBuffering: true));
      await app.wait(300);
      final place = tester.getRect(circle);
      expect(place.center, tester.getCenter(find.byType(Video)));
      app.player.show(
          const PlayerState(isBuffering: true, isWaitingForConnection: true));
      await app.wait(300);
      expect(tester.getRect(circle), place);
      final reason = find.textContaining('Waiting for a free one');
      expect(tester.getRect(reason).top, greaterThan(place.bottom));
    });

    testWidgets('the reason for a long wait is as large as other texts',
        (tester) async {
      final app = await pumpPanel(tester, textScale: 1.5);
      app.player.show(
          const PlayerState(isBuffering: true, isWaitingForConnection: true));
      await app.wait(300);
      final reason = find.textContaining('Waiting for a free one');
      final shown = tester.getRect(reason);
      expect(shown.size, tester.getSize(reason), reason: 'not made smaller');
      expect(
        shown.top,
        greaterThan(
            tester.getRect(find.byType(CircularProgressIndicator)).bottom),
      );
      expect(shown.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(Video)).bottom));
    });

    testWidgets('survives a window that is tiny for a moment', (tester) async {
      final app = await pumpPanel(tester);
      final video = tester.element(find.byType(Video));
      tester.view.physicalSize = const Size(200, 230);
      await app.wait(100);
      app.cast.start();
      await app.wait(100);
      expect(tester.element(find.byType(Video)), same(video));
    });

    testWidgets('the volume is there when the panel is wide enough',
        (tester) async {
      final app = await pumpPanel(tester, size: const Size(560, 750));
      expect(find.byType(Slider), findsOneWidget);
      tester.view.physicalSize = const Size(360, 750);
      await app.wait(100);
      expect(find.byType(Slider), findsNothing);
      expect(find.byTooltip('Mute'), findsOneWidget);
    });
  });

  group('feeds', () {
    testWidgets('are not mentioned if there is only one', (tester) async {
      await pumpPanel(tester, current: _broncos.feeds.first.channel);
      expect(find.text('Try another feed'), findsNothing);
      expect(find.textContaining('Feed 1'), findsNothing);
    });

    testWidgets('go on one by one and start again after the last',
        (tester) async {
      final app = await pumpPanel(tester);
      expect(find.text('Feed 1 of 4'), findsOneWidget);
      for (final position in [2, 3, 4, 1]) {
        await app.tap(find.text('Try another feed'));
        expect(find.text('Feed $position of 4'), findsOneWidget);
        expect(app.currentId, 99 + position);
      }
      expect(app.opened, ['101.ts', '102.ts', '103.ts', '100.ts']);
      await app.finish();
    });

    testWidgets('go on by one with each of several quick presses',
        (tester) async {
      final app = await pumpPanel(tester);
      final button = tester.getCenter(find.text('Try another feed'));
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(button);
      }
      expect(app.currentId, 103);
      await app.wait();
      expect(find.text('Feed 4 of 4'), findsOneWidget);
      expect(app.opened.last, '103.ts');
      await app.finish();
    });

    testWidgets('can be picked from a menu that marks the current one',
        (tester) async {
      final app = await pumpPanel(
        tester,
        current: _raiders.feeds[1].channel,
      );
      await app.tap(find.text('Feed 2 of 4'));
      final choices = tester
          .widgetList<MenuChoice<Channel>>(find.byType(MenuChoice<Channel>));
      expect(choices.map((choice) => choice.value!.id), [100, 101, 102, 103]);
      final marked = find.ancestor(
        of: find.byIcon(Icons.check),
        matching: find.byType(MenuChoice<Channel>),
      );
      expect(
        find.descendant(of: marked, matching: find.text('NFL 01')),
        findsOneWidget,
      );

      await app.tap(find.text('NFL 03'));
      expect(app.currentId, 103);
      expect(find.text('Feed 4 of 4'), findsOneWidget);
      await app.finish();
    });

    testWidgets('are next to the error, and not on it', (tester) async {
      final app = await pumpPanel(tester, size: const Size(300, 750));
      app.player.show(const PlayerState(error: 'Failed'));
      await app.wait();
      expect(find.text('Try another feed'), findsOneWidget);
      expect(find.text('Retry').hitTestable(), findsOneWidget);
    });

    testWidgets('hide the question where there is no room for it',
        (tester) async {
      final app = await pumpPanel(tester);
      expect(find.text('Picture frozen?'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 750);
      await app.wait(100);
      expect(find.text('Picture frozen?'), findsNothing);
      expect(find.text('Try another feed'), findsOneWidget);
    });
  });

  group('previous channel', () {
    testWidgets('goes back and forth', (tester) async {
      final app = await pumpPanel(tester, current: _news);
      await app.tap(find.text('ESPN'));
      expect(app.currentId, _espn.id);
      app.container.read(currentChannelProvider.notifier).select(_news);
      await app.wait();
      expect(find.byTooltip('Back to ESPN'), findsOneWidget);
      await app.finish();
    });

    testWidgets('has the name of an event', (tester) async {
      final app = await pumpPanel(tester);
      await app.tap(find.text('Denver Broncos'));
      await app.tap(find.text('Portland Trail Blazers'));
      expect(find.byTooltip('Back to Broncos at Chiefs'), findsOneWidget);
      await app.tap(find.byTooltip('Back to Broncos at Chiefs'));
      expect(app.currentId, 200);
      expect(find.byTooltip('Back to Blazers at Wizards'), findsOneWidget);
      await app.finish();
    });

    testWidgets('is still the one before the event after trying its feeds',
        (tester) async {
      final app = await pumpPanel(tester);
      await app.tap(find.text('Try another feed'));
      await app.tap(find.text('Try another feed'));
      await app.tap(find.byTooltip('Back to ESPN'));
      expect(app.currentId, _espn.id);
      await app.finish();
    });

    testWidgets('has its name on the button if there is room for it',
        (tester) async {
      final app = await pumpPanel(tester);
      expect(find.text('ESPN'), findsOneWidget);
      tester.view.physicalSize = const Size(360, 750);
      await app.wait(100);
      expect(find.text('ESPN'), findsNothing);
      expect(find.byTooltip('Back to ESPN').hitTestable(), findsOneWidget);
    });

    testWidgets('is not there if there was none', (tester) async {
      await pumpPanel(tester, current: _espn);
      expect(find.byIcon(Icons.swap_horiz), findsNothing);
    });
  });

  group('also on now', () {
    testWidgets('has the other events, the same league first', (tester) async {
      await pumpPanel(tester);
      expect(alsoOnNow(tester), ['Broncos at Chiefs', 'Blazers at Wizards']);
    });

    testWidgets('has all events next to a regular channel', (tester) async {
      await pumpPanel(tester, current: _news);
      expect(alsoOnNow(tester), [
        'Blazers at Wizards',
        'Raiders at Titans',
        'Broncos at Chiefs',
      ]);
    });

    testWidgets('changes to the event that is pressed', (tester) async {
      final app = await pumpPanel(tester);
      await app.tap(find.text('Denver Broncos'));
      expect(app.currentId, 200);
      expect(app.opened, ['200.ts']);
      expect(alsoOnNow(tester), ['Raiders at Titans', 'Blazers at Wizards']);
      await app.finish();
    });

    testWidgets('a double click does not press the row that comes next',
        (tester) async {
      final app = await pumpPanel(tester, current: _news);
      final row = tester.getCenter(find.text('Portland Trail Blazers'));
      await tester.tapAt(row);
      await tester.pump(const Duration(milliseconds: 150));
      final next = tester.getRect(find.widgetWithText(
        EventTile,
        'Las Vegas Raiders',
      ));
      expect(next.contains(row), isTrue);
      await tester.tapAt(row);
      await app.wait();
      expect(app.currentId, _blazers.feeds.first.channel.id);
      await tester.tapAt(row);
      await app.wait();
      expect(app.currentId, _raiders.feeds.first.channel.id);
      await app.finish();
    });

    testWidgets('finds another feed if the TV channel shows something else',
        (tester) async {
      final app = await pumpPanel(
        tester,
        current: _espn,
        events: [_onEspn(_blazers), _onEspn(_raiders)],
      );
      expect(find.text('Raiders at Titans'), findsOneWidget);
      await app.tap(find.text('Portland Trail Blazers'));
      expect(app.currentId, _blazers.feeds.first.channel.id);
      await app.finish();
    });

    testWidgets('stays on the TV channel that will show an event',
        (tester) async {
      final packers = _onEspn(_packers);
      final app = await pumpPlayer(
        tester,
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => openEvent(ref, packers),
            child: const Text('Open'),
          ),
        ),
        size: const Size(410, 750),
        current: _espn,
        events: [_onEspn(_blazers), packers],
      );
      await app.tap(find.text('Open'));
      expect(app.currentId, _espn.id);

      app.container.read(currentChannelProvider.notifier).select(_news);
      await app.tap(find.text('Open'));
      expect(app.currentId, _espn.id);
      await app.finish();
    });

    testWidgets('is not there if nothing else is on', (tester) async {
      await pumpPanel(tester, events: [_raiders, _packers]);
      expect(find.text('Also on now'), findsNothing);
    });
  });

  group('pressing the channel that is on', () {
    Future<_App> pumpButton(WidgetTester tester, {bool isCasting = false}) =>
        pumpPlayer(
          tester,
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => openChannel(ref, _news),
              child: const Text('Open'),
            ),
          ),
          size: const Size(410, 750),
          current: _news,
          isCasting: isCasting,
        );
    final button = find.text('Open');

    testWidgets('does nothing while it loads or plays', (tester) async {
      final app = await pumpButton(tester);
      await app.tap(button);
      expect(app.opened, ['2.ts'], reason: 'nothing was open yet');
      final player = app.players.created.single;
      player.calls.clear();
      for (var i = 0; i < 4; i++) {
        await app.tap(button);
      }
      expect(player.calls, isEmpty);
      await app.finish();
    });

    testWidgets('goes on if it is paused', (tester) async {
      final app = await pumpButton(tester);
      await app.tap(button);
      await app.wait(1000);
      app.player.pause();
      await app.wait();
      final player = app.players.created.single;
      player.calls.clear();
      await app.tap(button);
      expect(player.calls, ['play']);
      await app.finish();
    });

    testWidgets('opens it again if it has failed', (tester) async {
      final app = await pumpButton(tester);
      (app.player.player as FakePlayer).alive.clear();
      await app.tap(button);
      await app.wait(6000);
      final state = app.container.read(playerControllerProvider);
      expect(state.error, isNotNull);
      await app.tap(button);
      expect(app.opened, ['2.ts', '2.ts']);
      await app.finish();
    });

    testWidgets('never opens it here while casting', (tester) async {
      final app = await pumpButton(tester, isCasting: true);
      await app.tap(button);
      expect(app.cast.titles, [_news.name]);
      await app.tap(button);
      expect(app.cast.titles, [_news.name], reason: 'it is on the TV');
      app.cast.fail(CastFailure.noConnection);
      await app.tap(button);
      expect(app.cast.titles, [_news.name, _news.name]);
      expect(app.opened, isEmpty);
    });

    testWidgets('leaves it to open by itself after a cast', (tester) async {
      final app = await pumpButton(tester, isCasting: true);
      app.container.read(watchControllerProvider).bringBack();
      await app.wait(300);
      await app.tap(button);
      await app.wait(1000);
      expect(app.opened, isEmpty,
          reason: 'the provider needs 2 s to notice that the TV is gone');
      (app.player.player as FakePlayer).alive.clear();
      await app.wait(300);
      expect(app.opened, ['2.ts']);

      // From then on it is a channel like any other.
      await app.wait(6000);
      await app.tap(button);
      expect(app.opened, ['2.ts', '2.ts']);
      await app.finish();
    });

    testWidgets('goes to a TV that has connected since', (tester) async {
      final app = await pumpButton(tester);
      await app.tap(button);
      app.player.pause();
      app.cast.start();
      final player = app.players.created.single;
      player.calls.clear();
      await app.tap(button);
      await app.wait(4000);
      expect(player.calls, ['stop']);
      expect(app.cast.titles, [_news.name]);
    });
  });

  group('while casting', () {
    testWidgets('only what works on the TV can be pressed', (tester) async {
      await pumpPanel(tester, isCasting: true);
      expect(find.text('Casting to Living Room TV'), findsOneWidget);
      for (final tooltip in [
        'Play',
        'Pause',
        'Mute',
        'Refresh Stream',
        'Fullscreen',
        'Quality & Settings',
      ]) {
        expect(find.byTooltip(tooltip), findsNothing, reason: tooltip);
      }
      expect(find.byType(Slider), findsNothing);
      expect(find.byTooltip('Close player'), findsOneWidget);
    });

    testWidgets('feeds, previous and other events go to the TV',
        (tester) async {
      final app = await pumpPanel(tester, isCasting: true);
      await app.tap(find.text('Try another feed'));
      await app.tap(find.text('ESPN'));
      await app.tap(find.text('Denver Broncos'));
      expect(app.cast.titles, [
        _raiders.feeds[1].channel.name,
        _espn.name,
        _broncos.feeds.first.channel.name,
      ]);
      expect(app.opened, isEmpty);
    });

    testWidgets('a line runs until the TV plays, and the button stays in place',
        (tester) async {
      final app = await pumpPanel(tester, isCasting: true);
      final line = find.byType(LinearProgressIndicator);
      Offset button() => tester.getTopLeft(find.text('Stop Casting'));
      expect(line, findsNothing);
      final place = button();

      app.cast.setPreparing(true);
      await app.wait();
      expect(find.text('Loading...'), findsOneWidget);
      expect(line, findsOneWidget);
      expect(button(), place);

      app.cast.setPreparing(false);
      app.cast.fail(CastFailure.notPlaying);
      await app.wait();
      expect(line, findsNothing);
    });

    testWidgets('a double tap does not go fullscreen', (tester) async {
      final app = await pumpPanel(tester, isCasting: true);
      final corner =
          tester.getTopLeft(find.byType(Video)) + const Offset(8, 8);
      await tester.tapAt(corner);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(corner);
      await app.wait();
      expect(app.player.fullscreenToggles, 0);
    });
  });

  group('controls', () {
    testWidgets('a double tap on the video goes fullscreen', (tester) async {
      final app = await pumpPanel(tester);
      final video = tester.getCenter(find.byType(Video));
      await tester.tapAt(video);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(video);
      await app.wait();
      expect(app.player.fullscreenToggles, 1);
    });

    testWidgets('never hide', (tester) async {
      final app = await pumpPanel(tester);
      app.player.playChannel(_raiders.feeds.first.channel);
      await app.wait(10000);
      expect(find.byTooltip('Pause').hitTestable(), findsOneWidget);
      await app.finish();
    });

    testWidgets('dragging the volume ends the mute', (tester) async {
      final app = await pumpPanel(tester, size: const Size(560, 750));
      await app.tap(find.byTooltip('Mute'));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0);
      await tester.drag(find.byType(Slider), const Offset(20, 0));
      await app.wait();
      expect(find.byTooltip('Mute'), findsOneWidget);
      final player = app.player.player as FakePlayer;
      expect(player.volume, inExclusiveRange(0, 100));
    });

    testWidgets('silence shows, and ends at the volume from before',
        (tester) async {
      final app = await pumpPanel(tester, size: const Size(560, 750));
      final slider = tester.getRect(find.byType(Slider));
      final player = app.player.player as FakePlayer;
      Slider shown() => tester.widget(find.byType(Slider));

      await tester.tapAt(slider.center);
      await app.wait(100);
      expect(player.volume, closeTo(50, 1));
      expect(shown().value, closeTo(0.5, 0.01));

      Future<void> drag() async {
        final finger = await tester.startGesture(slider.center);
        for (var i = 0; i < 12; i++) {
          await finger.moveBy(const Offset(-10, 0));
        }
        await finger.up();
      }

      Future<void> pressKeys() async {
        tester
            .widget<FocusableActionDetector>(find.descendant(
              of: find.byType(Slider),
              matching: find.byType(FocusableActionDetector),
            ))
            .focusNode!
            .requestFocus();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 200));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        }
      }

      for (final silence in [drag, pressKeys]) {
        await app.wait(1500);
        await silence();
        await app.wait(100);
        expect(player.volume, 0);
        expect(find.byIcon(Icons.volume_off), findsOneWidget);
        await app.tap(find.byTooltip('Unmute'));
        expect(player.volume, closeTo(50, 1));
        expect(shown().value, closeTo(0.5, 0.01));
        expect(find.byIcon(Icons.volume_off), findsNothing);
      }
    });

    for (final (name, theme) in [
      ('dark', AppTheme.darkTheme),
      ('light', AppTheme.lightTheme),
    ]) {
      testWidgets('the settings can be read in the $name theme',
          (tester) async {
        final app = await pumpPanel(tester, theme: theme);
        await app.tap(find.byTooltip('Quality & Settings'));
        expect(find.text('Picture-in-Picture'), findsOneWidget);
        expect(find.text('Open in VLC/External Player'), findsOneWidget);

        final menu = tester.widget<Material>(find
            .ancestor(
              of: find.text('ASPECT RATIO'),
              matching: find.byType(Material),
            )
            .first);
        for (final label in ['ASPECT RATIO', '16:9', 'Picture-in-Picture']) {
          final text = tester.renderObject<RenderParagraph>(find.text(label));
          expect(
            _contrast(text.text.style!.color!, menu.color!),
            greaterThan(4.5),
            reason: label,
          );
        }
      });
    }

    testWidgets('settings do what they say', (tester) async {
      final app = await pumpPanel(tester);
      await app.tap(find.byTooltip('Quality & Settings'));
      await app.tap(find.text('4:3'));
      expect(
        app.container.read(playerControllerProvider).aspectRatioMode,
        AspectRatioMode.ratio4x3,
      );
      final video = tester.getSize(find.byType(Video));
      expect(video.width / video.height, closeTo(4 / 3, 0.01));
    });

    testWidgets('the space bar presses the button that has the focus, and only '
        'that', (tester) async {
      var heard = 0;
      final app = await pumpPlayer(
        tester,
        KeyboardListener(
          focusNode: FocusNode(),
          autofocus: true,
          onKeyEvent: (event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.space) {
              heard++;
            }
          },
          child: const PlayerScreen(),
        ),
        size: const Size(410, 750),
        current: _news,
      );
      // Star, cast, close, play, previous.
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await app.wait();
      expect(app.currentId, _espn.id);
      expect(heard, 0);
      await app.finish();
    });
  });

  group('phone', () {
    const portrait = Size(390, 844);
    const landscape = Size(844, 390);

    Future<_App> pumpPhone(
      WidgetTester tester, {
      Size size = portrait,
      Channel? current,
      List<SportEvent>? events,
      double textScale = 1,
      bool isCasting = false,
    }) =>
        pumpPlayer(
          tester,
          Consumer(
            builder: (context, ref, _) {
              final channel = ref.watch(currentChannelProvider);
              return channel == null
                  ? const SizedBox()
                  : MobilePlayerScreen(channel: channel, onBack: () {});
            },
          ),
          size: size,
          current: current,
          events: events,
          textScale: textScale,
          isCasting: isCasting,
        );

    Future<void> swipe(_App app, double dy) async {
      await app.tester.flingFrom(
        app.tester.getCenter(find.byType(Video)),
        Offset(0, dy),
        1000,
      );
      await app.wait();
    }

    testWidgets('has a title and every button has a name', (tester) async {
      await pumpPhone(tester);
      expect(find.text('Raiders at Titans'), findsOneWidget);
      expect(find.text('Feed 1 of 4, NFL, started 7:00 PM'), findsOneWidget);
      expect(find.text('Try another feed'), findsOneWidget);
      for (final tooltip in [
        'Close player',
        'Add to Favorites',
        'Cast to device',
        'Play',
        'Refresh Stream',
        'Mute',
        'Back to ESPN',
        'Channel list',
      ]) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: tooltip);
        expect(
          tester.getSize(find.byTooltip(tooltip)).shortestSide,
          greaterThanOrEqualTo(48),
          reason: tooltip,
        );
      }
    });

    testWidgets('the title has room for the feed and the time', (tester) async {
      // The letters of the tests are twice as wide as real ones.
      await pumpPhone(tester, size: const Size(430, 844));
      final detail = tester.renderObject<RenderParagraph>(
          find.text('Feed 1 of 4, NFL, started 7:00 PM'));
      expect(detail.didExceedMaxLines, isFalse);
    });

    testWidgets('a button without a text has a name for screen readers',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPhone(tester);
      expect(
        tester.getSemantics(find.byIcon(Icons.format_list_bulleted)),
        isSemantics(
          tooltip: 'Channel list',
          isButton: true,
          hasTapAction: true,
          hasToggledState: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('everything can be seen over a white picture', (tester) async {
      final app = await pumpPhone(tester, isCasting: true);
      await app.tap(find.byTooltip('Add to Favorites'));
      final shade = Color.alphaBlend(overVideoShade, Colors.white);
      for (final tooltip in [
        'Remove from Favorites',
        'Connected to Living Room TV',
      ]) {
        final icon = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.byTooltip(tooltip),
          matching: find.byType(RichText),
        ));
        expect(
          _contrast(icon.text.style!.color!, shade),
          greaterThan(3),
          reason: tooltip,
        );
      }
      final outline = tester
          .widget<Material>(find
              .ancestor(
                of: find.text('Try another feed'),
                matching: find.byType(Material),
              )
              .first)
          .shape! as RoundedRectangleBorder;
      expect(
        _contrast(Color.alphaBlend(outline.side.color, shade), shade),
        greaterThan(3),
      );
    });

    testWidgets('the refresh button can be seen while the channel is loading',
        (tester) async {
      final app = await pumpPhone(tester);
      app.player.show(const PlayerState(isBuffering: true));
      await app.wait(100);
      final icon = tester.widget<Icon>(find.byIcon(Icons.refresh));
      expect(icon.color, Colors.white);
    });

    for (final size in [portrait, landscape]) {
      testWidgets('the buttons are at the edges at $size', (tester) async {
        final app = await pumpPhone(tester, size: size);
        expect(tester.getRect(find.byTooltip('Close player')).top, lessThan(20));
        for (final tooltip in ['Mute', 'Channel list']) {
          expect(
            tester.getRect(find.byTooltip(tooltip)).bottom,
            greaterThan(size.height - 20),
          );
        }
        // Between them is nothing but the video.
        await app.tap(find.byType(Video));
        expect(find.byTooltip('Mute').hitTestable(), findsNothing);
      });
    }

    testWidgets('swiping goes through the events that are on', (tester) async {
      final app = await pumpPhone(tester);
      await swipe(app, -200);
      expect(app.currentId, _broncos.feeds.first.channel.id);
      expect(find.text('Broncos at Chiefs'), findsOneWidget,
          reason: 'only the bar at the top says it');
      await swipe(app, -200);
      expect(app.currentId, _blazers.feeds.first.channel.id);
      await swipe(app, 200);
      expect(app.currentId, _broncos.feeds.first.channel.id);
      await app.finish();
    });

    testWidgets('swiping goes through the channels if only one event is on',
        (tester) async {
      final app = await pumpPhone(tester, events: [_raiders, _packers]);
      await swipe(app, 200);
      expect(app.currentId, _news.id);
      await app.finish();
    });

    testWidgets('swiping goes on from an event that takes longer than expected',
        (tester) async {
      final overtime = testEvent(
        'Arsenal',
        'Chelsea',
        league: League.soccer,
        start: testNow.subtract(const Duration(hours: 4)),
        feeds: 2,
        firstChannel: 500,
      );
      final app = await pumpPhone(
        tester,
        current: overtime.feeds.first.channel,
        events: [overtime, _blazers, _raiders],
      );
      await swipe(app, -200);
      expect(app.currentId, _blazers.feeds.first.channel.id);
      await swipe(app, 200);
      expect(app.currentId, overtime.feeds.first.channel.id);
      await swipe(app, 200);
      expect(app.currentId, _raiders.feeds.first.channel.id);
      await app.finish();
    });

    testWidgets('swiping works on a channel that is not in the chosen category',
        (tester) async {
      final app =
          await pumpPhone(tester, current: _espn, events: [_packers]);
      final group = app.container.read(selectedGroupProvider.notifier);
      group.select('News');
      await swipe(app, -200);
      expect(app.currentId, _news.id);
      // Now it is in the category, but on its own there.
      await swipe(app, 200);
      expect(app.currentId, _espn.id);
      await app.finish();
    });

    testWidgets('swiping skips channels that wait for an event',
        (tester) async {
      final idle = listedChannel(3, 'NFL 71: No Event Scheduled');
      final idleEvent = SportEvent(
        id: 'idle',
        league: League.nfl,
        title: 'Idle',
        // Only here to get its channel into the list.
        start: testNow.subtract(const Duration(days: 1)),
        end: testNow.subtract(const Duration(hours: 20)),
        feeds: [EventFeed(channel: idle, label: 'NFL 17')],
      );
      final app = await pumpPhone(
        tester,
        current: _news,
        events: [idleEvent, _packers],
      );
      await swipe(app, -200);
      expect(app.currentId, _packers.feeds.first.channel.id);
      await swipe(app, 200);
      expect(app.currentId, _news.id);
      await app.finish();
    });

    testWidgets('a tap hides the buttons and brings them back',
        (tester) async {
      final app = await pumpPhone(tester);
      app.player.playChannel(_raiders.feeds.first.channel);
      await app.wait(1500);
      expect(find.byTooltip('Mute').hitTestable(), findsOneWidget);
      await app.tap(find.byType(Video));
      expect(find.byTooltip('Mute').hitTestable(), findsNothing);
      await app.tap(find.byType(Video));
      expect(find.byTooltip('Mute').hitTestable(), findsOneWidget);
      await app.wait(3500);
      expect(find.byTooltip('Mute').hitTestable(), findsNothing);
      await app.finish();
    });

    for (final size in [portrait, landscape]) {
      testWidgets('makes room for the channel list at $size', (tester) async {
        final app = await pumpPhone(tester, size: size);
        final video = tester.element(find.byType(Video));
        await app.tap(find.byTooltip('Channel list'));
        expect(tester.element(find.byType(Video)), same(video));
        final list = tester.getRect(find.byType(ChannelPanel));
        expect(
          tester.getRect(find.byType(Video)).overlaps(list),
          isFalse,
        );

        await app.tap(find.descendant(
          of: find.byType(ChannelPanel),
          matching: find.text('Denver Broncos'),
        ));
        expect(app.currentId, 200);
        expect(find.byType(ChannelPanel), findsOneWidget);

        // Turning the phone keeps the list, and the tab that was picked.
        await app.tap(find.text('Recent'));
        tester.view.physicalSize = size.flipped;
        await app.wait();
        expect(tester.element(find.byType(Video)), same(video));
        expect(
          find.descendant(
            of: find.byType(ChannelPanel),
            matching: find.text('ESPN'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.descendant(
          of: find.byType(ChannelPanel),
          matching: find.byTooltip('Close the channel list'),
        ));
        await app.wait(100);
        expect(find.byType(ChannelPanel), findsNothing);
        expect(tester.element(find.byType(Video)), same(video));
        await app.finish();
      });
    }

    testWidgets('leaving closes the channel list', (tester) async {
      final app = await pumpPhone(tester);
      await app.tap(find.byTooltip('Channel list'));
      expect(app.container.read(channelPanelOpenProvider), isTrue);
      app.container.read(currentChannelProvider.notifier).select(null);
      await app.wait(100);
      expect(app.container.read(channelPanelOpenProvider), isFalse);
    });

    testWidgets('while casting only what works on the TV can be pressed',
        (tester) async {
      final app = await pumpPhone(tester, isCasting: true);
      for (final tooltip in ['Play', 'Pause', 'Mute', 'Refresh Stream']) {
        expect(find.byTooltip(tooltip), findsNothing, reason: tooltip);
      }
      await app.tap(find.text('Try another feed'));
      expect(app.cast.titles, [_raiders.feeds[1].channel.name]);
      expect(app.opened, isEmpty);
    });

    for (final size in [portrait, landscape]) {
      testWidgets('while casting a swipe changes nothing at $size',
          (tester) async {
        final app = await pumpPhone(tester, size: size, isCasting: true);
        // Above and below the texts, and between the bars.
        for (final y in [72.0, size.height - 130]) {
          for (final dy in [-60.0, 60.0]) {
            await tester.flingFrom(Offset(size.width - 20, y), Offset(0, dy), 1000);
            await app.wait();
          }
        }
        expect(app.currentId, _raiders.feeds.first.channel.id);
        expect(app.cast.titles, isEmpty);
        expect(app.opened, isEmpty);
      });
    }

    for (final size in const [Size(320, 568), Size(568, 320), landscape]) {
      testWidgets('has room for large texts at $size', (tester) async {
        final app = await pumpPhone(tester, size: size, textScale: 1.5);
        await app.tap(find.byTooltip('Channel list'));
        app.player.show(const PlayerState(error: 'Not available right now'));
        await app.wait();
        app.cast.start();
        await app.wait();
        app.cast.fail(CastFailure.noConnection);
        await app.wait();
      });
    }
  });
}

/// The contrast between two colors as defined by the WCAG.
double _contrast(Color a, Color b) {
  final lighter = a.computeLuminance() > b.computeLuminance() ? a : b;
  final darker = identical(lighter, a) ? b : a;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}
