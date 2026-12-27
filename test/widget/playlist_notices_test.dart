import 'dart:async';

import 'package:flowtv/core/errors/exceptions.dart';
import 'package:flowtv/core/errors/playlist_problem.dart';
import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/playlist_problem_provider.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/screens/settings/settings_screen.dart';
import 'package:flowtv/presentation/widgets/add_playlist_dialog.dart';
import 'package:flowtv/presentation/widgets/edit_playlist_dialog.dart';
import 'package:flowtv/presentation/widgets/playlist_notices.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_player.dart';
import '../helpers/test_database.dart';

Playlist _playlist(
  int id,
  String name, {
  bool isActive = false,
  PlaylistType type = PlaylistType.m3u,
}) =>
    Playlist(
      id: id,
      name: name,
      url: 'http://tv.example/$id/secret/list',
      type: type,
      channelCount: 1944,
      isActive: isActive,
      createdAt: DateTime(2026),
      sortOrder: 0,
    );

/// Notes what it is asked for. Activating works, downloads do nothing.
class _Manager extends Fake implements PlaylistManager {
  final calls = <String>[];
  Object? error;

  /// While set, adding a playlist does not finish.
  Completer<void>? hold;
  final playlists = StreamController<List<Playlist>>.broadcast();
  late List<Playlist> stored;

  void store(List<Playlist> list) => playlists.add(stored = list);

  @override
  Future<void> setActivePlaylist(int playlistId) async {
    calls.add('activate $playlistId');
    store([
      for (final p in stored) p.copyWith(isActive: p.id == playlistId),
    ]);
  }

  @override
  Future<bool> refreshPlaylistNow(int playlistId) async {
    calls.add('refresh $playlistId');
    return false;
  }

  @override
  Future<void> updatePlaylist({
    required int playlistId,
    String? name,
    String? url,
    String? epgUrl,
  }) async =>
      calls.add('update $playlistId');

  @override
  Future<Playlist> addM3uPlaylist({
    required String name,
    required String url,
    String? epgUrl,
    PlaylistProgressCallback? onProgress,
  }) async {
    await hold?.future;
    throw error!;
  }
}

void main() {
  late _Manager manager;
  late ProviderContainer container;

  setUp(() {
    mockWakelock();
    useTestDatabase();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => switch (call.method) {
        'getBounds' => {'x': 0.0, 'y': 0.0, 'width': 1280.0, 'height': 800.0},
        'isAlwaysOnTop' => false,
        _ => null,
      },
    );
  });

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    List<Playlist>? playlists,
    Size size = const Size(1280, 800),
    TargetPlatform platform = TargetPlatform.windows,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    manager = _Manager()
      ..stored = playlists ??
          [_playlist(1, 'Old', isActive: true), _playlist(2, 'New')];
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ...FakePlayers().overrides,
        playlistManagerProvider.overrideWithValue(manager),
        playlistsProvider.overrideWith((ref) async* {
          yield manager.stored;
          yield* manager.playlists.stream;
        }),
      ],
    );
    addTearDown(container.dispose);
    // As the home screen does.
    container.listen(playlistsProvider, (_, _) {});
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.darkTheme.copyWith(platform: platform),
        navigatorKey: navigatorKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) =>
            PlaylistNotices(navigatorKey: navigatorKey, child: child!),
        home: home,
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  Future<void> fail(
    WidgetTester tester,
    int id,
    PlaylistProblem problem, {
    bool isAsked = false,
  }) async {
    container.read(playlistProblemsProvider.notifier).set(id, problem);
    container
        .read(playlistNoticeProvider.notifier)
        .show(PlaylistNotice(id, problem, isAsked: isAsked));
    await tester.pumpAndSettle();
  }

  group('the notice', () {
    const page = Scaffold(body: Text('Page'));

    testWidgets('names the playlist and the reason, without the address',
        (tester) async {
      await pump(tester, page);
      for (final problem in PlaylistProblem.values) {
        await fail(tester, 1, problem);
        expect(find.byType(SnackBar), findsOneWidget, reason: '$problem');
        expect(
          find.textContaining('“Old” could not be loaded.'),
          findsOneWidget,
        );
        expect(find.textContaining('secret'), findsNothing);
      }
    });

    testWidgets('leads to the address if that is wrong', (tester) async {
      await pump(tester, page);
      await fail(tester, 1, PlaylistProblem.noList);
      expect(
        find.textContaining('There is no playlist at this address.'),
        findsOneWidget,
      );
      // Changed since the notice has appeared.
      manager.store([_playlist(1, 'Renamed', isActive: true)]);
      await tester.pump();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.byType(EditPlaylistDialog), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Renamed'), findsOneWidget);
    });

    testWidgets('offers to try again if the server is the problem',
        (tester) async {
      await pump(tester, page);
      await fail(tester, 1, PlaylistProblem.noAnswer);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(manager.calls, ['refresh 1']);
    });

    testWidgets('does not send an Xtream user to a dialog without the login',
        (tester) async {
      await pump(tester, page, playlists: [
        _playlist(1, 'Old', isActive: true, type: PlaylistType.xtream),
      ]);
      await fail(tester, 1, PlaylistProblem.noList);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('goes by itself, at once when the playlist is loaded',
        (tester) async {
      await pump(tester, page);
      await fail(tester, 1, PlaylistProblem.noAnswer);
      await tester.pump(const Duration(seconds: 10));
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      await fail(tester, 1, PlaylistProblem.noAnswer);
      expect(find.byType(SnackBar), findsOneWidget);
      container.read(playlistProblemsProvider.notifier).clear(1);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('leaves the message of something else alone', (tester) async {
      await pump(tester, page);
      await fail(tester, 1, PlaylistProblem.noAnswer);
      ScaffoldMessenger.of(tester.element(find.text('Page')))
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Something else')));
      await tester.pumpAndSettle();
      container.read(playlistProblemsProvider.notifier).clear(1);
      await tester.pumpAndSettle();
      expect(find.text('Something else'), findsOneWidget);
    });

    for (final (what, isPhone, open) in <(String, bool, void Function())>[
      (
        'fills the screen',
        false,
        () => container
            .read(playerControllerProvider.notifier)
            .setFullscreen(true),
      ),
      (
        'plays in a small window',
        false,
        () => container.read(playerControllerProvider.notifier).setPiPMode(true),
      ),
      (
        'is one of several',
        false,
        () => container.read(multiViewControllerProvider.notifier).enter(),
      ),
      (
        'plays on a phone',
        true,
        () =>
            container.read(currentChannelProvider.notifier).select(testChannel(1)),
      ),
    ]) {
      testWidgets('is not in the way of a video that $what', (tester) async {
        await pump(
          tester,
          page,
          size: isPhone ? const Size(390, 844) : const Size(1280, 800),
          platform: isPhone ? TargetPlatform.android : TargetPlatform.windows,
        );
        // It goes when the video comes.
        await fail(tester, 1, PlaylistProblem.noAnswer);
        expect(find.byType(SnackBar), findsOneWidget);
        open();
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);

        await fail(tester, 1, PlaylistProblem.noAnswer);
        expect(find.byType(SnackBar), findsNothing);
        // Unless the user waits for it.
        await fail(tester, 1, PlaylistProblem.noAnswer, isAsked: true);
        expect(find.byType(SnackBar), findsOneWidget);
      });
    }

    testWidgets('stays next to the player of a tablet', (tester) async {
      await pump(tester, page, platform: TargetPlatform.android);
      container.read(currentChannelProvider.notifier).select(testChannel(1));
      await fail(tester, 1, PlaylistProblem.noAnswer);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('does not wait behind other messages', (tester) async {
      await pump(tester, page);
      final messenger =
          ScaffoldMessenger.of(tester.element(find.text('Page')));
      await fail(tester, 1, PlaylistProblem.noAnswer);
      messenger
        ..showSnackBar(const SnackBar(content: Text('One')))
        ..showSnackBar(const SnackBar(content: Text('Two')));
      await fail(tester, 1, PlaylistProblem.server, isAsked: true);
      expect(find.textContaining('The server reported'), findsOneWidget);
      container.read(playlistProblemsProvider.notifier).clear(1);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('offers nothing that cannot help', (tester) async {
      await pump(tester, page);
      await fail(tester, 1, PlaylistProblem.noLogin);
      expect(find.byType(SnackBarAction), findsNothing);
    });

    testWidgets('leaves the settings in the sidebar free', (tester) async {
      for (final (width, bar) in [
        (1280.0, (320.0, 960.0)),
        (1100.0, (230.0, 870.0)),
        (800.0, (0.0, 800.0)),
      ]) {
        await pump(tester, page, size: Size(width, 800));
        await fail(tester, 1, PlaylistProblem.noList);
        // The bar itself, not the space around it.
        final rect = tester.getRect(find
            .descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Material),
            )
            .first);
        expect((rect.left, rect.right), bar, reason: '$width');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('fits on a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await pump(tester, page, size: const Size(360, 640));
      await fail(tester, 1, PlaylistProblem.noList);
      expect(tester.takeException(), isNull);
      expect(find.text('Edit').hitTestable(), findsOneWidget);
    });
  });

  group('in the settings', () {
    Finder circle(String name, IconData icon) => find.descendant(
          of: find.widgetWithText(ListTile, name),
          matching: find.byIcon(icon),
        );

    testWidgets('a click on the circle or the name makes it the active one',
        (tester) async {
      await pump(tester, const SettingsScreen());
      expect(circle('Old', Icons.check_circle), findsOneWidget);

      await tester.tap(circle('New', Icons.circle_outlined));
      await tester.pumpAndSettle();
      expect(manager.calls, ['activate 2']);
      expect(circle('New', Icons.check_circle), findsOneWidget);
      expect(circle('Old', Icons.circle_outlined), findsOneWidget);

      await tester.tap(find.text('Old'));
      await tester.pumpAndSettle();
      expect(manager.calls, ['activate 2', 'activate 1']);
      expect(circle('Old', Icons.check_circle), findsOneWidget);

      // It already is.
      await tester.tap(find.text('Old'));
      await tester.pumpAndSettle();
      expect(manager.calls, hasLength(2));
    });

    testWidgets('the menu still opens, and does not change the active one',
        (tester) async {
      await pump(tester, const SettingsScreen());
      await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, 'New'),
        matching: find.byIcon(Icons.more_vert),
      ));
      await tester.pumpAndSettle();
      expect(manager.calls, isEmpty);
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(manager.calls, ['refresh 2']);
    });

    testWidgets('a playlist says what is wrong with it', (tester) async {
      await pump(tester, const SettingsScreen());
      container
          .read(playlistProblemsProvider.notifier)
          .set(2, PlaylistProblem.login);
      await tester.pump();
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'New'),
          matching: find.textContaining(
              'Update failed. The provider did not accept the login.'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Update failed'), findsOneWidget);
      container
          .read(playlistProblemsProvider.notifier)
          .set(2, PlaylistProblem.other);
      await tester.pump();
      expect(find.textContaining('Update failed.'), findsOneWidget);
    });
  });

  group('the dialog', () {
    Future<void> save(WidgetTester tester, {String? address}) async {
      await pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    EditPlaylistDialog(playlist: _playlist(1, 'Old')),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (address != null) {
        await tester.enterText(find.byType(TextField).at(1), address);
      }
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.byType(EditPlaylistDialog), findsNothing);
    }

    testWidgets('loads the channels of a new address', (tester) async {
      await save(tester, address: 'http://tv.example/new');
      expect(manager.calls, ['update 1', 'refresh 1']);
    });

    testWidgets('loads nothing for a new name', (tester) async {
      await save(tester);
      expect(manager.calls, ['update 1']);
    });

    testWidgets('says why a playlist cannot be added', (tester) async {
      await pump(tester, const Scaffold(body: AddPlaylistDialog()));
      manager.error = const PlaylistParseException(
          'Invalid M3U file: Missing #EXTM3U header');
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Sports');
      await tester.enterText(fields.at(1), 'http://tv.example/list.m3u');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Playlist'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('There is no playlist at this address.'),
        findsOneWidget,
      );
      expect(find.textContaining('EXTM3U'), findsNothing);
    });

    testWidgets('says so even if it was closed before', (tester) async {
      await pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AddPlaylistDialog(),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      manager
        ..hold = Completer<void>()
        ..error = const NetworkException('No');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Sports');
      await tester.enterText(fields.at(1), 'http://tv.example/list.m3u');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Playlist'));
      await tester.pump();
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AddPlaylistDialog), findsNothing);

      manager.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('“Sports” could not be loaded.'), findsOneWidget);
    });
  });
}
