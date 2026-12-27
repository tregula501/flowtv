import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/screens/player/fullscreen_player_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../helpers/fake_player.dart';

void main() {
  setUp(mockWakelock);

  final channel = testChannel(1, name: 'Test Channel');
  const screen = Size(800, 600);

  Future<PlayerControllerNotifier> pumpFullscreen(WidgetTester tester) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final players = FakePlayers()..alive.add(channel.streamUrl);
    final container = ProviderContainer(overrides: [players.override]);
    addTearDown(container.dispose);
    container.read(currentChannelProvider.notifier).select(channel);
    final controller = container.read(playerControllerProvider.notifier);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: FullscreenPlayerScreen(),
      ),
    ));
    return controller;
  }

  /// Where the title is: on screen, or slid out above the top edge.
  bool controlsShown(WidgetTester tester) =>
      tester.getRect(find.text('Test Channel')).top >= 0;

  testWidgets('the video fills the screen when nothing is overlaid',
      (tester) async {
    await pumpFullscreen(tester);
    expect(tester.getSize(find.byType(Video)), screen);
    expect(controlsShown(tester), isTrue);
  });

  testWidgets('controls hide during playback and return on mouse movement',
      (tester) async {
    final controller = await pumpFullscreen(tester);
    controller.playChannel(channel);
    await tester.pump(const Duration(seconds: 1));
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
    controller.stop();
    await tester.pump(const Duration(seconds: 5));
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
    controller.playChannel(channel);
    await tester.pump(const Duration(seconds: 1));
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
    controller.stop();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('controls stay up while paused', (tester) async {
    final controller = await pumpFullscreen(tester);
    controller.playChannel(channel);
    await tester.pump(const Duration(seconds: 1));
    controller.pause();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controlsShown(tester), isTrue);
    controller.stop();
    await tester.pump(const Duration(seconds: 5));
  });
}
