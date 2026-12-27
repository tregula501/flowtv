import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flowtv/presentation/screens/multiview/multiview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';

void main() {
  setUp(mockWakelock);

  final channel = testChannel(1);
  final plus = find.byIcon(Icons.add_circle_outline);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final players = FakePlayers()..alive.add(channel.streamUrl);
    final container = ProviderContainer(overrides: [
      ...players.overrides,
      channelsProvider.overrideWith((ref) => Stream.value([channel])),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const MultiViewScreen(),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    return container;
  }

  for (final (size, textScale) in const [
    (Size(1280, 800), 1.0),
    (Size(568, 320), 1.0),
    (Size(568, 320), 2.0),
    (Size(320, 568), 2.0),
  ]) {
    testWidgets('nothing covers anything in empty tiles, $size x$textScale',
        (tester) async {
      await pump(tester, size: size, textScale: textScale);
      final words = find.text('Add Channel');
      expect(plus, findsNWidgets(4));
      expect(words, findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        final sign = tester.getRect(plus.at(i));
        final text = tester.getRect(words.at(i));
        expect(sign.overlaps(text), isFalse);
        final number = tester.getRect(find.text('${i + 1}'));
        expect(number.overlaps(sign) || number.overlaps(text), isFalse);
      }
      expect(find.byIcon(Icons.tv_off), findsNothing);
    });
  }

  testWidgets('all of an empty tile opens the list of channels',
      (tester) async {
    await pump(tester);
    // Far from the plus sign, in the corner of the second tile.
    await tester.tapAt(const Offset(1260, 400));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('so does the keyboard', (tester) async {
    await pump(tester);
    Focus.of(tester.element(plus.at(1))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('a screen reader hears which tile it is, and can press it',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(
      tester.getSemantics(find.text('Add Channel').at(2)),
      matchesSemantics(
        label: 'Slot 3\nAdd Channel',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a tile that is loading its channel does not ask for one',
      (tester) async {
    final container = await pump(tester);
    container
        .read(multiViewControllerProvider.notifier)
        .setChannelInSlot(0, channel);
    await tester.pump();
    expect(find.text('Add Channel'), findsNWidgets(3));
    expect(find.text(channel.name), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Add Channel'), findsNWidgets(3));
    container.read(multiViewControllerProvider.notifier).clearSlot(0);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Add Channel'), findsNWidgets(4));
  });
}
