import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Undoes the schema changes, newest first, to get back to an old version.
  const downgrades = {
    6: ['ALTER TABLE playlists DROP COLUMN epg_updated_at'],
    5: ['ALTER TABLE app_settings DROP COLUMN refresh_playlists_on_launch'],
  };

  for (final version in downgrades.keys) {
    test('a database that a v$version app has opened since still opens',
        () async {
      final dir = await Directory.systemTemp.createTemp('flowtv_migration');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/flowtv.db');
      AppDatabase open() =>
          AppDatabase.fromConnection(DatabaseConnection(NativeDatabase(file)));

      // An older app sets the version back but leaves the columns.
      var db = open();
      await db.customStatement('PRAGMA user_version = $version');
      await db.close();

      for (var start = 0; start < 2; start++) {
        db = open();
        expect(await db.select(db.playlists).get(), isEmpty);
        expect((await db.select(db.appSettingsTable).get()), hasLength(1));
        await db.close();
      }
    });

    test('a v$version database opens with its data', () async {
      final dir = await Directory.systemTemp.createTemp('flowtv_migration');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/flowtv.db');
      AppDatabase open() =>
          AppDatabase.fromConnection(DatabaseConnection(NativeDatabase(file)));

      var db = open();
      final playlistId =
          await db.into(db.playlists).insert(PlaylistsCompanion.insert(
                name: 'Mine',
                url: 'http://example.test/list',
                type: PlaylistType.m3u,
                createdAt: DateTime(2026),
              ));
      await db.into(db.channels).insert(ChannelsCompanion.insert(
          playlistId: playlistId,
          name: 'ESPN',
          streamUrl: 'http://example.test/1',
          isFavorite: const Value(true)));
      await db.update(db.appSettingsTable).write(
          const AppSettingsTableCompanion(epgRefreshHours: Value(12)));
      for (final MapEntry(key: v, value: statements) in downgrades.entries) {
        if (v < version) continue;
        for (final sql in statements) {
          await db.customStatement(sql);
        }
      }
      await db.customStatement('PRAGMA user_version = $version');
      await db.close();

      db = open();
      addTearDown(db.close);
      final playlist = await db.select(db.playlists).getSingle();
      expect(playlist.name, 'Mine');
      expect(playlist.epgUpdatedAt, isNull);
      expect((await db.select(db.channels).getSingle()).isFavorite, isTrue);
      final settings = await db.select(db.appSettingsTable).getSingle();
      expect(settings.epgRefreshHours, 12);
      expect(settings.refreshPlaylistsOnLaunch, isTrue);
    });
  }
}
