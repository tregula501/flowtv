import 'package:flowtv/core/navigation/transitions.dart';
import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/screens/multiview/multiview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';

class _Cast extends CastControllerNotifier {
  @override
  CastState build() => const CastState();

  void appear() =>
      state = const CastState(sessionState: CastSessionState(isConnected: true));
}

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
  Future<void> pumpHome(WidgetTester tester, {bool isFilm = false}) async {
    final playing = isFilm ? testChannel(1, isVod: true) : main;
    players = FakePlayers()..alive.addAll([main.streamUrl, tile.streamUrl]);
    container = ProviderContainer(overrides: [
      ...players.overrides,
      castControllerProvider.overrideWith(_Cast.new),
    ]);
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
    container.read(currentChannelProvider.notifier).select(playing);
    mainController().playChannel(playing);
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

  void goTo(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  void leaveApp(WidgetTester tester) => goTo(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);

  void returnToApp(WidgetTester tester) => goTo(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);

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

  testWidgets('goes on with the main channel in the first tile',
      (tester) async {
    await pumpHome(tester);
    mainPlayer().stopDelay = const Duration(milliseconds: 500);
    await tester.tap(find.text('open'));
    await wait(tester, 400);
    expect(players.created, hasLength(1), reason: 'the old stream is open yet');

    await wait(tester, 1600);
    final slots = container.read(multiViewControllerProvider).slots;
    expect(slots.map((slot) => slot.channel?.id), [main.id, null, null, null]);
    expect(players.created, hasLength(2));
    expect(players.created.last.isAudible, isTrue);
    expect(players.gate.asked.last, (channel: '1', open: 0));

    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    expect(players.created.last.disposed, isTrue);
    expect(players.gate.asked.last, (channel: '1', open: 0));
    expect(mainPlayer().isAudible, isTrue);
    await finish(tester);
  });

  testWidgets('leaving while the main channel closes opens no tile',
      (tester) async {
    await pumpHome(tester);
    mainPlayer().stopDelay = const Duration(milliseconds: 500);
    await tester.tap(find.text('open'));
    await wait(tester, 300);
    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    expect(players.created, hasLength(1));
    await finish(tester);
  });

  testWidgets('leaving while the first tile waits does not open it',
      (tester) async {
    await pumpHome(tester);
    players.gate.isBusy = true;
    await tester.tap(find.text('open'));
    await wait(tester, 1000);
    await waysOut['ESC']!(tester);
    await wait(tester, 1000);
    players.gate.isBusy = false;
    await wait(tester, 1000);
    expect(players.created, hasLength(2));
    expect(players.created.last.disposed, isTrue);
    expect(players.created.last.opened, isEmpty);
    expect(mainPlayer().isAudible, isTrue);
    await finish(tester);
  });

  testWidgets('the first tile does not start in the background',
      (tester) async {
    await pumpHome(tester);
    players.gate.isBusy = true;
    await tester.tap(find.text('open'));
    await wait(tester, 1000);
    leaveApp(tester);
    players.gate.isBusy = false;
    await wait(tester, 1000);
    expect(players.created, hasLength(2));
    expect(players.created.last.opened, isEmpty);

    final asked = players.gate.asked.length;
    returnToApp(tester);
    await wait(tester, 1000);
    expect(players.gate.asked, hasLength(asked + 1),
        reason: 'somebody else may have taken the connection');
    expect(players.created.last.opened, ['1']);
    expect(players.created.last.isAudible, isTrue);
    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    await finish(tester);
  });

  for (final (what, isMuted, volume) in [
    ('muted', true, 0.0),
    ('turned down', false, 30.0),
  ]) {
    testWidgets('the first tile is as loud as a player that was $what',
        (tester) async {
      await pumpHome(tester);
      final player = mainController();
      if (isMuted) {
        player.toggleMute();
      } else {
        player.state = player.state.copyWith(volume: 0.3);
      }
      await tester.tap(find.text('open'));
      await wait(tester, 2000);
      final tilePlayer = players.created.last;
      expect(tilePlayer.opened, ['1']);
      expect(tilePlayer.volume, volume);

      container.read(multiViewControllerProvider.notifier).setActiveAudioSlot(0);
      expect(tilePlayer.volume, 100, reason: 'now it was asked for');
      await waysOut['ESC']!(tester);
      await wait(tester, 2000);
      await finish(tester);
    });
  }

  for (final what in ['a paused channel', 'a film', 'what a TV took over']) {
    testWidgets('$what does not start in the first tile', (tester) async {
      await pumpHome(tester, isFilm: what == 'a film');
      if (what == 'a paused channel') mainController().pause();
      if (what == 'what a TV took over') {
        (container.read(castControllerProvider.notifier) as _Cast).appear();
      }
      await tester.tap(find.text('open'));
      await wait(tester, 2000);
      expect(find.byType(MultiViewScreen), findsOneWidget);
      expect(players.created, hasLength(1));
      await waysOut['ESC']!(tester);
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
    expect(players.gate.asked.last, (channel: '1', open: 0),
        reason: 'the first tile goes on, after the old ones have closed');
    expect(players.created.last.isAudible, isTrue);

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
    leaveApp(tester);
    await wait(tester, 500);
    expect(tilePlayer.isAudible, isFalse);
    returnToApp(tester);
    await wait(tester, 500);
    expect(tilePlayer.isAudible, isTrue);
    await waysOut['ESC']!(tester);
    await wait(tester, 2000);
    await finish(tester);
  });
}
