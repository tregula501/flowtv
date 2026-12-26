import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/data/repositories/channel_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

ProviderChannel item(
  String name,
  String url, {
  String? group = 'Sports',
  String? epgId,
}) =>
    (
      name: name,
      streamUrl: url,
      logoUrl: null,
      epgId: epgId,
      group: group,
      channelNumber: null,
    );

void main() {
  late AppDatabase db;
  late ChannelRepository repository;
  late int playlistId;

  Future<List<Channel>> stored() => (db.select(db.channels)
        ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
      .get();

  /// Star a channel and mark it as watched, as the app does.
  Future<int> starAndWatch(String name) async {
    final row = (await stored()).firstWhere((c) => c.name == name);
    await (db.update(db.channels)..where((t) => t.id.equals(row.id))).write(
      ChannelsCompanion(
        isFavorite: const Value(true),
        lastWatched: Value(DateTime(2026, 12, 1)),
      ),
    );
    return row.id;
  }

  void expectKept(Channel channel, int id) {
    expect(channel.id, id);
    expect(channel.isFavorite, isTrue);
    expect(channel.lastWatched, DateTime(2026, 12, 1));
  }

  setUp(() async {
    db = useTestDatabase();
    repository = ChannelRepository(db);
    playlistId = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          name: 'P',
          url: 'http://example.test/list',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026),
        ));
    await repository.syncChannels(playlistId, [
      item('ESPN', 'http://h/u/tok1/101.ts'),
      item('FS1', 'http://h/u/tok1/102.ts'),
      item('NBA 01: Lakers @ Celtics', 'http://h/u/tok1/103.ts'),
    ]);
  });

  test('an unchanged list keeps stars, history and ids', () async {
    final id = await starAndWatch('ESPN');
    await repository.syncChannels(playlistId, [
      item('ESPN', 'http://h/u/tok1/101.ts'),
      item('FS1', 'http://h/u/tok1/102.ts'),
      item('NBA 01: Lakers @ Celtics', 'http://h/u/tok1/103.ts'),
    ]);
    expectKept((await stored()).first, id);
  });

  test('a star survives a new access token in every address', () async {
    final id = await starAndWatch('FS1');
    await repository.syncChannels(playlistId, [
      item('ESPN', 'http://h/u/tok2/101.ts'),
      item('FS1', 'http://h/u/tok2/102.ts'),
      item('NBA 01: Lakers @ Celtics', 'http://h/u/tok2/103.ts'),
    ]);
    final fs1 = (await stored())[1];
    expectKept(fs1, id);
    expect(fs1.streamUrl, 'http://h/u/tok2/102.ts');
  });

  test('an event channel keeps its star when it is renamed', () async {
    final id = await starAndWatch('NBA 01: Lakers @ Celtics');
    await repository.syncChannels(playlistId, [
      item('NBA 01: No event today', 'http://h/u/tok1/103.ts'),
    ]);
    final channel = (await stored()).single;
    expectKept(channel, id);
    expect(channel.name, 'NBA 01: No event today');
  });

  test('a star never moves to a different channel', () async {
    await starAndWatch('ESPN');
    await repository.syncChannels(playlistId, [
      item('Cartoons', 'http://other/x/y/101.ts'),
      item('FS1', 'http://h/u/tok1/102.ts'),
    ]);
    expect((await stored()).where((c) => c.isFavorite), isEmpty);
  });

  test('channels listed twice are not mixed up', () async {
    await repository.syncChannels(playlistId, [
      item('ESPN', 'http://h/u/tok1/101.ts', group: 'A'),
      item('ESPN', 'http://h/u/tok1/101.ts', group: 'B'),
    ]);
    final b = (await stored())[1];
    await (db.update(db.channels)..where((t) => t.id.equals(b.id)))
        .write(const ChannelsCompanion(isFavorite: Value(true)));

    // Same two entries, other way round.
    await repository.syncChannels(playlistId, [
      item('ESPN', 'http://h/u/tok1/101.ts', group: 'B'),
      item('ESPN', 'http://h/u/tok1/101.ts', group: 'A'),
    ]);
    final rows = await stored();
    expect(rows.map((c) => (c.group, c.isFavorite)), [('B', true), ('A', false)]);
  });

  test('new channels are added, missing ones deleted, order follows the list',
      () async {
    await repository.syncChannels(playlistId, [
      item('New', 'http://h/u/tok1/999.ts'),
      item('FS1', 'http://h/u/tok1/102.ts'),
      item('ESPN', 'http://h/u/tok1/101.ts'),
    ]);
    expect((await stored()).map((c) => c.name), ['New', 'FS1', 'ESPN']);
  });

  test('deleting a channel removes what refers to it', () async {
    final id = await starAndWatch('ESPN');
    await db.into(db.favorites).insert(FavoritesCompanion.insert(
        channelId: id, playlistId: playlistId, addedAt: DateTime(2026)));
    await repository.syncChannels(
        playlistId, [item('FS1', 'http://h/u/tok1/102.ts')]);
    expect(await db.select(db.favorites).get(), isEmpty);
    expect(await stored(), hasLength(1));
  });

  test('other playlists are left alone', () async {
    final other = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          name: 'Q',
          url: 'http://example.test/2',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026),
        ));
    await repository.syncChannels(other, [item('X', 'http://q/1')]);
    await repository.syncChannels(playlistId, [item('Y', 'http://p/1')]);
    expect((await stored()).map((c) => c.name).toSet(), {'X', 'Y'});
  });

  test('handles more channels than SQLite allows variables', () async {
    final many = [
      for (var i = 0; i < 33000; i++) item('C$i', 'http://h/u/t/$i.ts'),
    ];
    await repository.syncChannels(playlistId, many);
    expect(await db.channels.count().getSingle(), 33000);
    final id = await starAndWatch('C32999');

    await repository.syncChannels(playlistId, [many.last]);
    expectKept((await stored()).single, id);
  });
}
