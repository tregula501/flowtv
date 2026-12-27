import 'package:flowtv/core/navigation/transitions.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/screens/multiview/multiview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';

void main() {
  setUp(mockWakelock);

  final main = testChannel(1);
  final tile = testChannel(2);

  late FakePlayers players;
  late ProviderContainer container;

  FakePlayer mainPlayer() => players.created.first;
  PlayerControllerNotifier mainController() =>
      container.read(playerControllerProvider.notifier);

  Future<void> wait(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The home screen with the main channel playing.
  Future<void> pumpHome(WidgetTester tester) async {
    players = FakePlayers()..alive.addAll([main.streamUrl, tile.streamUrl]);
    container = ProviderContainer(overrides: [players.override]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
                context, fadeThroughRoute(const MultiViewScreen())),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    container.read(currentChannelProvider.notifier).select(main);
    mainController().playChannel(main);
    await wait(tester, 2000);
    expect(mainPlayer().isAudible, isTrue);
  }

  Future<void> openMultiView(WidgetTester tester, {int tiles = 2}) async {
    await tester.tap(find.text('open'));
    await wait(tester, 1000);
    final multiView = container.read(multiViewControllerProvider.notifier);
    for (var i = 0; i < tiles; i++) {
      multiView.setChannelInSlot(i, tile);
    }
    await wait(tester, 1000);
  }

  Future<void> finish(WidgetTester tester) async {
    mainController().stop();
    await wait(tester, 6000);
  }

  final waysOut = <String, Future<void> Function(WidgetTester)>{
    'ESC': (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
    'system back': (t) async => t.binding.handlePopRoute(),
    'the arrow': (t) => t.tap(find.byIcon(Icons.arrow_back)),
  };

  for (final MapEntry(key: name, value: leave) in waysOut.entries) {
    testWidgets('$name closes every stream and resumes the main channel',
        (tester) async {
      await pumpHome(tester);
      await openMultiView(tester);
      expect(players.created, hasLength(3));
      expect(mainPlayer().current, isNull,
          reason: 'the main channel must not sound underneath');

      await leave(tester);
      await wait(tester, 2000);

      expect(find.text('open'), findsOneWidget);
      expect(players.created.skip(1).every((p) => p.disposed), isTrue);
      expect(mainPlayer().isAudible, isTrue);
      await finish(tester);
    });
  }

  testWidgets('a channel that was paused is still paused afterwards',
      (tester) async {
    await pumpHome(tester);
    mainController().pause();
    await openMultiView(tester);
    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    expect(mainPlayer().isAudible, isFalse);

    mainController().playPause();
    await wait(tester, 2000);
    expect(mainPlayer().isAudible, isTrue);
    await finish(tester);
  });

  testWidgets('coming straight back does not start the main channel',
      (tester) async {
    await pumpHome(tester);
    players.disposeDelay = const Duration(milliseconds: 300);
    await openMultiView(tester, tiles: 4);
    await waysOut['ESC']!(tester);
    await wait(tester, 500);
    await tester.tap(find.text('open'));
    await wait(tester, 4000);
    expect(find.byType(MultiViewScreen), findsOneWidget);
    expect(mainPlayer().current, isNull);

    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    expect(mainPlayer().isAudible, isTrue);
    await finish(tester);
  });

  testWidgets('closing the player while leaving keeps it closed',
      (tester) async {
    await pumpHome(tester);
    players.disposeDelay = const Duration(milliseconds: 300);
    await openMultiView(tester, tiles: 4);
    await waysOut['system back']!(tester);
    await wait(tester, 200);
    container.read(currentChannelProvider.notifier).select(null);
    mainController().stop();
    await wait(tester, 4000);
    expect(mainPlayer().current, isNull);
    await finish(tester);
  });

  testWidgets('tiles play on after the app was in the background',
      (tester) async {
    await pumpHome(tester);
    await openMultiView(tester, tiles: 1);
    final tilePlayer = players.created.last;
    expect(tilePlayer.isAudible, isTrue);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await wait(tester, 500);
    expect(tilePlayer.isAudible, isFalse);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await wait(tester, 500);
    expect(tilePlayer.isAudible, isTrue);
    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    await finish(tester);
  });
}
