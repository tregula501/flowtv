import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel;
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_panel_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/screens/player/fullscreen_player_screen.dart';
import 'package:flowtv/presentation/screens/player/player_screen.dart';
import 'package:flowtv/presentation/widgets/today/channel_panel.dart';
import 'package:flowtv/presentation/widgets/today/event_tile.dart';
import 'package:flowtv/presentation/widgets/video_player_controls.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../helpers/fake_player.dart';
import '../helpers/today_fixtures.dart';

class _Manager extends ChannelManager {
  @override
  Future<void> markAsWatched(int channelId) async {}
}

void main() {
  setUp(() {
    mockWakelock();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('window_manager'), (_) async => null);
  });

  final channel = testChannel(1, name: 'Test Channel');
  const screen = Size(1280, 800);

  final espn = listedChannel(
    2,
    'US: ESPN',
    epgId: 'espn',
    isFavorite: true,
    lastWatched: testNow.subtract(const Duration(hours: 1)),
  );
  final news = listedChannel(
    3,
    'City News',
    group: 'News',
    lastWatched: testNow.subtract(const Duration(hours: 2)),
  );
  final raiders = testEvent(
    'Las Vegas Raiders',
    'Tennessee Titans',
    feeds: 3,
    firstChannel: 100,
  );
  final broncos =
      testEvent('Denver Broncos', 'Kansas City Chiefs', firstChannel: 200);

  late ProviderContainer container;

  /// [host] is what the home screen does with the keyboard.
  Future<PlayerControllerNotifier> pumpFullscreen(
    WidgetTester tester, {
    Size size = screen,
    Channel? current,
    double textScale = 1,
    Widget Function(Widget child)? host,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    final players = FakePlayers()
      ..alive.addAll([
        for (final playing in [
          channel,
          espn,
          news,
          for (final feed in [...raiders.feeds, ...broncos.feeds]) feed.channel,
        ])
          playing.streamUrl,
      ]);
    container = ProviderContainer(overrides: [
      ...players.overrides,
      ...todayOverrides(
        events: [raiders, broncos],
        channels: [espn, news],
        programs: [
          testProgram(
            'espn',
            'College Football',
            start: testNow.subtract(const Duration(hours: 1)),
            end: testNow.add(const Duration(hours: 1)),
          ),
        ],
      ),
      channelManagerProvider.overrideWithValue(_Manager()),
    ]);
    addTearDown(container.dispose);
    container.read(currentChannelProvider.notifier).select(current ?? channel);
    final controller = container.read(playerControllerProvider.notifier);

    const player = FullscreenPlayerScreen();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: host?.call(player) ?? player,
      ),
    ));
    await tester.pump();
    return controller;
  }

  /// Where the title is: on screen, or slid out above the top edge.
  bool controlsShown(WidgetTester tester) {
    final title = tester.getRect(find.text('Test Channel'));
    final mute = tester.getRect(find.byTooltip('Mute'));
    final height = tester.view.physicalSize.height;
    expect(title.top >= 0, mute.top < height, reason: 'both bars go together');
    return title.top >= 0;
  }

  Future<void> wait(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 100) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> play(WidgetTester tester, PlayerControllerNotifier player) async {
    player.playChannel(channel);
    await wait(tester, 1000);
  }

  Future<void> finish(WidgetTester tester, PlayerControllerNotifier player) async {
    player.stop();
    await tester.pump(const Duration(seconds: 6));
  }

  Finder inPanel(Finder finder) =>
      find.descendant(of: find.byType(ChannelPanel), matching: finder);

  testWidgets('the video fills the screen when nothing is overlaid',
      (tester) async {
    await pumpFullscreen(tester);
    expect(tester.getSize(find.byType(Video)), screen);
    expect(controlsShown(tester), isTrue);
  });

  testWidgets('has every button', (tester) async {
    await pumpFullscreen(tester);
    for (final tooltip in [
      'Add to Favorites',
      'Play',
      'Back to ESPN',
      'Refresh Stream',
      'Mute',
      'Channel list',
      'Quality & Settings',
      'Exit fullscreen',
    ]) {
      expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget,
          reason: tooltip);
    }
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('ESC to exit fullscreen'), findsOneWidget);
  });

  group('try another feed', () {
    final button = find.byTooltip('Try another feed');

    testWidgets('goes on to the next feed of the event', (tester) async {
      final controller =
          await pumpFullscreen(tester, current: raiders.feeds.first.channel);
      for (final id in [101, 102, 100]) {
        await tester.tap(button);
        await wait(tester, 500);
        expect(container.read(currentChannelProvider)?.id, id);
      }
      await finish(tester, controller);
    });

    testWidgets('is on the message when the feed does not play',
        (tester) async {
      final controller =
          await pumpFullscreen(tester, current: raiders.feeds.first.channel);
      final onMessage = find.descendant(
        of: find.byType(PlayerStatus),
        matching: find.text('Try another feed'),
      );
      (controller.player as FakePlayer).alive.clear();
      controller.playChannel(raiders.feeds.first.channel);
      await wait(tester, 6000);
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      // A double click goes on by one feed only, also while the message fades.
      final place = tester.getCenter(onMessage);
      await tester.tapAt(place);
      await wait(tester, 100);
      expect(onMessage.hitTestable(), findsOneWidget);
      await tester.tapAt(place);
      await wait(tester, 500);
      expect(container.read(currentChannelProvider)?.id, 101);
      expect((controller.player as FakePlayer).opened, ['100.ts', '101.ts']);

      container.read(currentChannelProvider.notifier).select(channel);
      controller.playChannel(channel);
      await wait(tester, 6000);
      expect(find.text('Retry').hitTestable(), findsOneWidget);
      expect(onMessage, findsNothing);
      await finish(tester, controller);
    });

    testWidgets('is only there if there is one', (tester) async {
      await pumpFullscreen(tester, current: broncos.feeds.first.channel);
      expect(button, findsNothing);
      container.read(currentChannelProvider.notifier).select(espn);
      await tester.pump();
      expect(button, findsNothing);
    });

    for (final (size, scale, hasList, hasLabel) in const [
      (Size(1280, 752), 1.0, false, true),
      (Size(1280, 752), 1.0, true, true),
      (Size(1280, 752), 1.5, true, true),
      (Size(960, 600), 1.0, false, true),
      (Size(960, 600), 1.0, true, true),
      (Size(960, 600), 1.5, false, true),
      (Size(960, 600), 1.5, true, false),
      (Size(800, 1232), 1.5, true, true),
    ]) {
      testWidgets(
          'leaves room for the others at $size x $scale'
          '${hasList ? ' next to the list' : ''}', (tester) async {
        await pumpFullscreen(
          tester,
          size: size,
          textScale: scale,
          current: raiders.feeds.first.channel,
        );
        if (hasList) {
          container.read(channelPanelOpenProvider.notifier).toggle();
          await tester.pump();
        }
        var end = 0.0;
        for (final tooltip in [
          'Play',
          'Back to ESPN',
          'Try another feed',
          'Refresh Stream',
          'Mute',
          hasList ? 'Close the channel list' : 'Channel list',
          'Quality & Settings',
          'Exit fullscreen',
        ]) {
          final found = find.descendant(
            of: find.byType(VideoPlayerControls),
            matching: find.byTooltip(tooltip),
          );
          expect(found.hitTestable(), findsOneWidget, reason: tooltip);
          final rect = tester.getRect(found);
          expect(rect.shortestSide, greaterThanOrEqualTo(48), reason: tooltip);
          expect(rect.left, greaterThanOrEqualTo(end), reason: tooltip);
          end = rect.right;
        }
        expect(end, lessThanOrEqualTo(tester.getRect(find.byType(Video)).right));
        expect(
          find.text('Try another feed'),
          hasLabel ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  testWidgets('reloading shows at once that it loads, with nothing over the '
      'buttons', (tester) async {
    final controller = await pumpFullscreen(tester);
    await play(tester, controller);
    await wait(tester, 500);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('Refresh Stream'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await wait(tester, 500);
    expect((controller.player as FakePlayer).opened, ['1', '1']);
    expect(find.byType(SnackBar), findsNothing);
    await finish(tester, controller);
  });

  testWidgets('the hint about the ESC key can be read, and is only there while '
      'it is right', (tester) async {
    await pumpFullscreen(tester);
    final hint = find.text('ESC to exit fullscreen');
    final fill = tester.widget<Container>(
      find.ancestor(of: hint, matching: find.byType(Container)).first,
    );
    // Over a white picture.
    final background = Color.alphaBlend(
      (fill.decoration! as BoxDecoration).color!,
      Color.alphaBlend(overVideoShade, Colors.white),
    );
    // White on it has a contrast of 4.5.
    expect(background.computeLuminance(), lessThan(0.183));

    // Now the key closes the list.
    container.read(channelPanelOpenProvider.notifier).toggle();
    await tester.pump();
    expect(hint, findsNothing);
  });

  testWidgets('a tap on the video hides the controls and brings them back',
      (tester) async {
    await pumpFullscreen(tester);
    for (final isShown in [false, true]) {
      await tester.tapAt(const Offset(640, 200));
      await wait(tester, 800);
      expect(controlsShown(tester), isShown);
    }
  });

  testWidgets('a tap anywhere shows the controls, and another one hides them',
      (tester) async {
    final controller = await pumpFullscreen(tester);
    await play(tester, controller);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isFalse);

    Future<void> tap(Offset place) async {
      // A finger that comes down in another place than before is first reported
      // as moving there.
      await tester.sendEventToBinding(PointerHoverEvent(position: place));
      await tester.tapAt(place);
      await tester.pump(kDoubleTapTimeout);
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tap(const Offset(300, 250));
    expect(controlsShown(tester), isTrue);
    await tap(const Offset(500, 350));
    expect(controlsShown(tester), isFalse);
    await finish(tester, controller);
  });

  /// Playing for so long that the controls are gone.
  Future<PlayerControllerNotifier> pumpWatching(WidgetTester tester) async {
    final controller = await pumpFullscreen(tester);
    await controller.setFullscreen(true);
    await play(tester, controller);
    await wait(tester, 4000);
    expect(controlsShown(tester), isFalse);
    return controller;
  }

  testWidgets('the controls move in the frame after a tap', (tester) async {
    final controller = await pumpWatching(tester);
    final hidden = tester.getTopLeft(find.text('Test Channel')).dy;
    await tester.tapAt(const Offset(640, 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getTopLeft(find.text('Test Channel')).dy,
        greaterThan(hidden));
    await finish(tester, controller);
  });

  for (final (taps, gap, held) in const [
    (2, 200, 0),
    (3, 100, 0),
    (2, 240, 80),
  ]) {
    testWidgets('$taps taps leave fullscreen, also where a button comes up: '
        '$gap ms apart, held for $held ms', (tester) async {
      final controller = await pumpWatching(tester);
      // Where the button will be, and not yet is.
      final hidden = tester.getCenter(find.byTooltip('Mute'));
      final place = Offset(hidden.dx, 760);
      for (var i = 0; i < taps; i++) {
        final finger = await tester.startGesture(place);
        await tester.pump(Duration(milliseconds: held));
        await finger.up();
        for (var ms = 0; ms < gap; ms += 20) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }
      expect(tester.getRect(find.byTooltip('Mute')).contains(place), isTrue);
      final state = container.read(playerControllerProvider);
      expect(state.isFullscreen, isFalse);
      expect(state.isMuted, isFalse);

      // Later it is a button like any other.
      await wait(tester, 300);
      await tester.tapAt(place);
      expect(container.read(playerControllerProvider).isMuted, isTrue);
      await finish(tester, controller);
    });
  }

  testWidgets('the controls stay up until there is a picture', (tester) async {
    final controller = await pumpWatching(tester);
    final player = controller.player as FakePlayer;

    // A stall in the middle of a game is no reason to cover it.
    player.freeze();
    await wait(tester, 1000);
    expect(container.read(playerControllerProvider).isBuffering, isTrue);
    expect(controlsShown(tester), isFalse);

    player.startDelay = const Duration(milliseconds: 3500);
    controller.playChannel(channel);
    await wait(tester, 300);
    expect(controlsShown(tester), isTrue);
    await tester.tapAt(const Offset(640, 200));
    await wait(tester, 3400);
    expect(controlsShown(tester), isTrue, reason: 'still loading');
    await wait(tester, 3000);
    expect(controlsShown(tester), isTrue, reason: 'time to look at them');
    await wait(tester, 1000);
    expect(controlsShown(tester), isFalse);

    // The connection drops, and nothing comes back.
    player.alive.clear();
    player.drop();
    await wait(tester, 5000);
    expect(container.read(playerControllerProvider).isReconnecting, isTrue);
    expect(controlsShown(tester), isTrue);
    controller.playChannel(channel);
    await wait(tester, 10000);
    expect(container.read(playerControllerProvider).error, isNotNull);
    expect(controlsShown(tester), isTrue);
    await finish(tester, controller);
  });

  testWidgets('the title says which feed is on', (tester) async {
    final controller =
        await pumpFullscreen(tester, current: raiders.feeds.first.channel);
    expect(find.text('Feed 1 of 3, NFL, started 7:00 PM'), findsOneWidget);
    await tester.tap(find.byTooltip('Try another feed'));
    await tester.pump();
    expect(find.text('Feed 2 of 3, NFL, started 7:00 PM'), findsOneWidget);
    await finish(tester, controller);

    container
        .read(currentChannelProvider.notifier)
        .select(broncos.feeds.first.channel);
    await tester.pump();
    expect(find.text('NFL, started 7:00 PM'), findsOneWidget);
  });

  testWidgets('controls hide during playback and return on mouse movement',
      (tester) async {
    final controller = await pumpFullscreen(tester);
    await play(tester, controller);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isFalse);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    await mouse.moveTo(const Offset(420, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isTrue);

    await mouse.removePointer();
    await finish(tester, controller);
  });

  testWidgets('pressing a control twice quickly presses it twice',
      (tester) async {
    final controller = await pumpFullscreen(tester);
    final mute = find.byIcon(Icons.volume_up);
    final player = controller.player as FakePlayer;
    await tester.tap(mute);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byIcon(Icons.volume_off));
    await tester.pump(const Duration(seconds: 1));
    expect(player.calls, ['volume 0', 'volume 100']);
  });

  testWidgets('controls stay up while one of them is being dragged',
      (tester) async {
    final controller = await pumpFullscreen(tester);
    await play(tester, controller);
    final drag = await tester.startGesture(tester.getCenter(find.byType(Slider)));
    for (var i = 0; i < 50; i++) {
      await drag.moveBy(Offset(i.isEven ? 2 : -2, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controlsShown(tester), isTrue);
    await drag.up();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isFalse);
    await finish(tester, controller);
  });

  testWidgets('controls stay up while paused', (tester) async {
    final controller = await pumpFullscreen(tester);
    await play(tester, controller);
    controller.pause();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isTrue);
    await finish(tester, controller);
  });

  group('channel list', () {
    Future<void> openList(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Channel list'));
      await tester.pump();
    }

    testWidgets('makes the video narrower at once, without building it anew',
        (tester) async {
      await pumpFullscreen(tester);
      final video = tester.element(find.byType(Video));
      await openList(tester);
      expect(tester.getRect(find.byType(Video)),
          const Rect.fromLTWH(0, 0, 920, 800));
      expect(tester.getRect(find.byType(ChannelPanel)),
          const Rect.fromLTWH(920, 0, 360, 800));
      expect(tester.element(find.byType(Video)), same(video));

      for (final size in const [Size(1000, 700), Size(600, 800), screen]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(tester.element(find.byType(Video)), same(video));
      }

      await tester.tap(find.byTooltip('Close the channel list').first);
      await tester.pump();
      expect(find.byType(ChannelPanel), findsNothing);
      expect(tester.getSize(find.byType(Video)), screen);
      expect(tester.element(find.byType(Video)), same(video));
    });

    testWidgets('comes up from the bottom on an upright screen',
        (tester) async {
      await pumpFullscreen(tester, size: const Size(800, 1200));
      final video = tester.element(find.byType(Video));
      await openList(tester);
      expect(tester.getRect(find.byType(Video)),
          rectMoreOrLessEquals(const Rect.fromLTWH(0, 0, 800, 540)));
      expect(tester.getRect(find.byType(ChannelPanel)),
          rectMoreOrLessEquals(const Rect.fromLTWH(0, 540, 800, 660)));
      expect(tester.element(find.byType(Video)), same(video));
    });

    testWidgets('stays open when something is played from it', (tester) async {
      final controller =
          await pumpFullscreen(tester, current: raiders.feeds[1].channel);
      await openList(tester);
      expect(
        tester
            .widgetList<EventTile>(inPanel(find.byType(EventTile)))
            .map((tile) => (tile.event.title, tile.isPlaying)),
        [('Raiders at Titans', true), ('Broncos at Chiefs', false)],
      );

      // Another feed than the first one is on. It stays.
      await tester.tap(inPanel(find.text('Las Vegas Raiders')));
      await wait(tester, 500);
      expect(container.read(currentChannelProvider)?.id, 101);

      await tester.tap(inPanel(find.text('Denver Broncos')));
      await wait(tester, 500);
      expect(container.read(currentChannelProvider)?.id, 200);
      expect(find.byType(ChannelPanel), findsOneWidget);
      await finish(tester, controller);
    });

    testWidgets('has favorites and recent channels with what is on',
        (tester) async {
      final controller = await pumpFullscreen(tester);
      await openList(tester);
      expect(inPanel(find.text('2')), findsOneWidget);
      expect(inPanel(find.text('1')), findsOneWidget);

      await tester.tap(inPanel(find.text('Favorites')));
      await tester.pump();
      expect(inPanel(find.text('ESPN')), findsOneWidget);
      expect(inPanel(find.text('College Football, until 9:00 PM')),
          findsOneWidget);
      expect(inPanel(find.text('City News')), findsNothing);

      await tester.tap(inPanel(find.text('Recent')));
      await tester.pump();
      expect(inPanel(find.text('ESPN')), findsOneWidget);
      await tester.tap(inPanel(find.text('City News')));
      await wait(tester, 500);
      expect(container.read(currentChannelProvider)?.id, news.id);
      expect(inPanel(find.text('Playing')), findsOneWidget);
      await finish(tester, controller);
    });

    testWidgets('does not open again what is on, unless it has failed',
        (tester) async {
      final controller = await pumpFullscreen(tester);
      final player = controller.player as FakePlayer..alive.clear();
      await openList(tester);
      await tester.tap(inPanel(find.text('Recent')));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.tap(inPanel(find.text('City News')));
        await wait(tester, 400);
      }
      expect(player.opened, ['3.ts']);
      await wait(tester, 5000);
      expect(container.read(playerControllerProvider).error, isNotNull);
      await tester.tap(inPanel(find.text('City News')));
      await wait(tester, 400);
      expect(player.opened, ['3.ts', '3.ts']);
      await finish(tester, controller);
    });

    testWidgets('controls hide without it, but not while it is used',
        (tester) async {
      final controller = await pumpFullscreen(tester);
      await play(tester, controller);
      await openList(tester);

      final finger = await tester.startGesture(
        tester.getCenter(find.byType(ChannelPanel)),
      );
      for (var i = 0; i < 50; i++) {
        await finger.moveBy(Offset(0, i.isEven ? 30 : -30));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controlsShown(tester), isTrue);
      await finger.up();

      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(controlsShown(tester), isFalse);
      expect(find.byType(ChannelPanel), findsOneWidget);
      await finish(tester, controller);
    });

    testWidgets('is closed when fullscreen is left', (tester) async {
      await pumpFullscreen(tester);
      await openList(tester);
      expect(container.read(channelPanelOpenProvider), isTrue);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const SizedBox(),
      ));
      expect(container.read(channelPanelOpenProvider), isFalse);
    });

    for (final size in const [Size(700, 500), Size(600, 800), screen]) {
      testWidgets('has room for large texts at $size', (tester) async {
        await pumpFullscreen(tester, size: size, textScale: 1.5);
        await openList(tester);
        await tester.tap(inPanel(find.text('Favorites')));
        await tester.pump();
        expect(find.byTooltip('Exit fullscreen').hitTestable(), findsOneWidget);
      });
    }
  });

  group('keyboard', () {
    late List<LogicalKeyboardKey> heard;

    /// Like the home screen: hears every key that nothing else has used.
    Widget host(Widget child) => KeyboardListener(
          focusNode: FocusNode(),
          autofocus: true,
          onKeyEvent: (event) {
            if (event is KeyDownEvent) heard.add(event.logicalKey);
          },
          child: child,
        );

    setUp(() => heard = []);

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    /// Press Tab until the widget found by [target] has the focus.
    Future<void> tabTo(WidgetTester tester, Finder target) async {
      bool hasFocus() => find
          .descendant(
            of: target,
            matching: find.byWidgetPredicate(
              (widget) => widget is Focus && widget.focusNode == primaryFocus,
            ),
          )
          .evaluate()
          .isNotEmpty;
      bool isFocused() {
        final focused = primaryFocus?.context;
        if (focused == null) return false;
        final wanted = target.evaluate().toSet();
        var found = hasFocus();
        focused.visitAncestorElements((element) {
          if (wanted.contains(element)) found = true;
          return !found;
        });
        return found;
      }

      for (var i = 0; i < 30 && !isFocused(); i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(isFocused(), isTrue);
    }

    testWidgets('opens the list, plays from it and closes it', (tester) async {
      final controller = await pumpFullscreen(tester, host: host);
      await tabTo(tester, find.byTooltip('Channel list'));
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.byType(ChannelPanel), findsOneWidget);

      await tabTo(tester, inPanel(find.widgetWithText(EventTile, 'Denver Broncos')));
      await press(tester, LogicalKeyboardKey.space);
      await wait(tester, 500);
      expect(container.read(currentChannelProvider)?.id, 200);
      expect(heard, isNot(contains(LogicalKeyboardKey.space)));

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(ChannelPanel), findsNothing);
      expect(heard, isNot(contains(LogicalKeyboardKey.escape)));
      // Now it leaves fullscreen, which is up to the home screen.
      await press(tester, LogicalKeyboardKey.escape);
      expect(heard, contains(LogicalKeyboardKey.escape));
      await finish(tester, controller);
    });

    testWidgets('does not press buttons that are hidden', (tester) async {
      final controller = await pumpFullscreen(tester, host: host);
      await play(tester, controller);
      await tabTo(tester, find.byTooltip('Mute'));
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(controlsShown(tester), isFalse);

      await press(tester, LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 500));
      expect(container.read(playerControllerProvider).isMuted, isFalse);
      expect(controlsShown(tester), isTrue);

      heard.clear();
      await press(tester, LogicalKeyboardKey.space);
      expect(heard, [LogicalKeyboardKey.space],
          reason: 'the home screen pauses with it');
      await finish(tester, controller);
    });

    testWidgets('shows the controls when M mutes', (tester) async {
      final controller = await pumpFullscreen(tester, host: host);
      await play(tester, controller);
      await wait(tester, 4000);
      expect(controlsShown(tester), isFalse);
      await press(tester, LogicalKeyboardKey.keyM);
      await wait(tester, 300);
      expect(heard, contains(LogicalKeyboardKey.keyM));
      expect(controlsShown(tester), isTrue);
      await finish(tester, controller);
    });
  });
}
