import 'package:flowtv/app.dart';
import 'package:flowtv/core/errors/playlist_problem.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/presentation/providers/connectivity_provider.dart';
import 'package:flowtv/presentation/providers/playlist_problem_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/widgets/edit_playlist_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';
import '../helpers/test_database.dart';
import '../helpers/today_fixtures.dart';

class _Offline extends ConnectivityNotifier {
  @override
  Stream<bool> build() => Stream.value(false);
}

void main() {
  testWidgets('the app says that a playlist could not be loaded',
      (tester) async {
    mockWakelock();
    useTestDatabase();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('window_manager'), (_) async => null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The app replaces it.
    final errorWidget = ErrorWidget.builder;

    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ...FakePlayers().overrides,
        ...todayOverrides(events: const [], channels: const []),
        connectivityProvider.overrideWith(_Offline.new),
        playlistsProvider.overrideWith((ref) => Stream.value([
              Playlist(
                id: 1,
                name: 'Sports',
                url: 'http://tv.example/list.m3u',
                type: PlaylistType.m3u,
                channelCount: 1,
                isActive: true,
                createdAt: testNow,
                sortOrder: 0,
              ),
            ])),
      ],
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const FlowTVApp(),
    ));
    // What it does after the start waits for a moment.
    await tester.pump(const Duration(seconds: 3));

    container.read(playlistNoticeProvider.notifier).show(
        PlaylistNotice(1, PlaylistProblem.noList, isAsked: false));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('“Sports” could not be loaded.'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(EditPlaylistDialog), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    ErrorWidget.builder = errorWidget;
  });
}
