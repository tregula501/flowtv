import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/playlist_provider.dart';
import 'package:flowtv/presentation/widgets/add_playlist_dialog.dart';
import 'package:flowtv/presentation/widgets/edit_playlist_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fails the way the network does: with the address in the text.
class _Manager implements PlaylistManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<Playlist>.error(
      Exception('Connection refused, uri=http://tv.example/get.php'
          '?username=somebody&password=secret&type=m3u'));
}

void main() {
  Future<void> pump(WidgetTester tester, Widget dialog) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [playlistManagerProvider.overrideWithValue(_Manager())],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: dialog),
      ),
    ));
    await tester.pumpAndSettle();
  }

  void expectNoLogin() {
    expect(find.textContaining('Connection refused'), findsOneWidget);
    expect(find.textContaining('tv.example'), findsWidgets);
    expect(find.textContaining('somebody'), findsNothing);
    expect(find.textContaining('secret'), findsNothing);
  }

  testWidgets('a playlist that cannot be added', (tester) async {
    await pump(tester, const AddPlaylistDialog());
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Sports');
    await tester.enterText(fields.at(1), 'http://tv.example/list.m3u');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add Playlist'));
    await tester.pumpAndSettle();
    expectNoLogin();
  });

  testWidgets('a playlist that cannot be changed', (tester) async {
    await pump(
      tester,
      EditPlaylistDialog(
        playlist: Playlist(
          id: 1,
          name: 'Sports',
          url: 'http://tv.example/list.m3u',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026),
          sortOrder: 0,
          isActive: true,
          channelCount: 1,
        ),
      ),
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();
    expectNoLogin();
  });
}
