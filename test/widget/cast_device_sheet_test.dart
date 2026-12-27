import 'dart:async';

import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/widgets/cast_device_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';

class _Cast extends CastControllerNotifier {
  _Cast(this.devices);

  final List<CastDeviceInfo> devices;

  /// The TVs it was told to connect to.
  final List<String> asked = [];

  /// Whether the last one could be reached.
  late Completer<bool> answer;

  @override
  CastState build() => CastState(isSupported: true, devices: devices);

  void find(CastDeviceInfo device) => state = state.copyWith(devices: [device]);

  @override
  Future<bool> connect(CastDeviceInfo device) {
    asked.add(device.name);
    // The plugin names the TV before it is connected.
    state = state.copyWith(
      sessionState: CastSessionState(connectedDevice: device),
    );
    return (answer = Completer()).future;
  }
}

void main() {
  final den = CastDeviceInfo(id: '1', name: 'Den', modelName: 'Chromecast');
  final attic = CastDeviceInfo(id: '2', name: 'Attic', modelName: 'Chromecast');

  const connecting = 'Connecting...';
  const failed = 'Could not connect. Tap to try again.';

  /// Not pumpAndSettle: a sign that turns never settles.
  Future<void> wait(WidgetTester tester, [int ms = 500]) async {
    await tester.pump();
    await tester.pump(Duration(milliseconds: ms));
  }

  Future<_Cast> openSheet(
    WidgetTester tester,
    List<CastDeviceInfo> devices,
  ) async {
    final container = ProviderContainer(
      overrides: [castControllerProvider.overrideWith(() => _Cast(devices))],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showCastSheet(context, ref, testChannel(1)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await wait(tester);
    return container.read(castControllerProvider.notifier) as _Cast;
  }

  Finder inRow(CastDeviceInfo device, Finder what) => find.descendant(
    of: find.widgetWithText(ListTile, device.name),
    matching: what,
  );

  testWidgets('shows which TV it connects to and leaves the others alone', (
    tester,
  ) async {
    final cast = await openSheet(tester, [den, attic]);
    await tester.tap(find.text('Den'));
    await wait(tester);
    expect(inRow(den, find.text(connecting)), findsOneWidget);
    expect(inRow(den, find.byType(CircularProgressIndicator)), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.text('Attic'));
    await tester.tap(find.text('Den'));
    await wait(tester);
    expect(cast.asked, ['Den']);

    cast.answer.complete(true);
    await wait(tester);
    expect(find.byType(CastDeviceSheet), findsNothing);
  });

  testWidgets('says in the row that it has failed, and tries again', (
    tester,
  ) async {
    final cast = await openSheet(tester, [den, attic]);
    await tester.tap(find.text('Den'));
    await wait(tester);
    cast.answer.complete(false);
    await wait(tester);
    expect(inRow(den, find.text(failed)), findsOneWidget);
    expect(find.text(connecting), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('Den'));
    await wait(tester);
    expect(cast.asked, ['Den', 'Den']);
    expect(find.text(failed), findsNothing);
    cast.answer.complete(true);
    await wait(tester);
    expect(find.byType(CastDeviceSheet), findsNothing);
  });

  testWidgets('can be closed, and the page then says that it has failed', (
    tester,
  ) async {
    final cast = await openSheet(tester, [den]);
    await tester.tap(find.text('Den'));
    await wait(tester);
    await tester.tap(find.byIcon(Icons.close));
    await wait(tester);
    expect(find.byType(CastDeviceSheet), findsNothing);

    cast.answer.complete(false);
    await wait(tester);
    expect(find.text('Failed to connect to Den'), findsOneWidget);
  });

  testWidgets('says that there is no TV only after searching', (tester) async {
    final none = find.textContaining('No Cast devices found');
    final cast = await openSheet(tester, []);
    await wait(tester, 4000);
    expect(none, findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await wait(tester, 1000);
    expect(none, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    cast.find(den);
    await wait(tester);
    expect(none, findsNothing);
    expect(find.text('Den'), findsOneWidget);
  });

  testWidgets('searches no longer than it is open', (tester) async {
    final cast = await openSheet(tester, []);
    cast.find(den);
    await wait(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byIcon(Icons.close));
    await wait(tester);
    // A timer that is still running would fail the test.
    expect(cast.state.isDiscovering, isFalse);
  });
}
