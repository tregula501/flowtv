import 'package:flowtv/core/navigation/transitions.dart';
import 'package:flowtv/l10n/app_localizations.dart';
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

  final waysOut = <String, Future<void> Function(WidgetTester)>{
    'ESC': (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
    'system back': (t) async => t.binding.handlePopRoute(),
    'the arrow': (t) => t.tap(find.byIcon(Icons.arrow_back)),
  };

  for (final MapEntry(key: name, value: leave) in waysOut.entries) {
    testWidgets('$name closes every stream and resumes the main channel',
        (tester) async {
      final players = FakePlayers()
        ..alive.addAll([main.streamUrl, tile.streamUrl]);
      final container = ProviderContainer(overrides: [players.override]);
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

      container.read(playerControllerProvider.notifier).playChannel(main);
      await tester.pump(const Duration(seconds: 2));
      final mainPlayer = players.created.single;
      expect(mainPlayer.isAudible, isTrue);

      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(mainPlayer.current, isNull,
          reason: 'the main channel must not sound underneath');

      final multiView = container.read(multiViewControllerProvider.notifier);
      multiView.setChannelInSlot(0, tile);
      multiView.setChannelInSlot(1, tile);
      await tester.pump(const Duration(seconds: 2));
      expect(players.created, hasLength(3));

      await leave(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(find.text('open'), findsOneWidget);
      expect(players.created.skip(1).every((p) => p.disposed), isTrue);
      expect(mainPlayer.current, main.streamUrl);

      container.read(playerControllerProvider.notifier).stop();
      await tester.pump(const Duration(seconds: 6));
    });
  }
}
