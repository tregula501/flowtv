import 'package:drift/drift.dart';

import '../datasources/local/drift/app_database.dart';

/// A channel as the provider currently lists it.
typedef ProviderChannel = ({
  String name,
  String streamUrl,
  String? logoUrl,
  String? epgId,
  String? group,
  int? channelNumber,
});

/// Stores the channels of a playlist.
class ChannelRepository {
  ChannelRepository(this._db);

  static const _batchSize = 500;

  final AppDatabase _db;

  /// Make the stored channels of [playlistId] match [incoming].
  ///
  /// Channels that are still listed keep their row, and with it their id,
  /// favorite star and watch history. Only channels that are gone are deleted.
  ///
  /// Returns whether a channel now refers to guide data that none did before.
  Future<bool> syncChannels(
    int playlistId,
    List<ProviderChannel> incoming, {
    void Function(int processed)? onProgress,
  }) async {
    return _db.transaction(() async {
      final stored = await (_db.select(_db.channels)
            ..where((t) => t.playlistId.equals(playlistId)))
          .get();
      final matches = matchChannels(stored, incoming);

      for (var start = 0; start < incoming.length; start += _batchSize) {
        final end = (start + _batchSize).clamp(0, incoming.length);
        await _db.batch((batch) {
          for (var i = start; i < end; i++) {
            final match = matches[i];
            if (match == null) {
              batch.insert(_db.channels, _toRow(playlistId, incoming[i], i));
            } else if (_differs(match, incoming[i], i)) {
              batch.update(
                _db.channels,
                _toRow(playlistId, incoming[i], i),
                where: (t) => t.id.equals(match.id),
              );
            }
          }
        });
        onProgress?.call(end);
      }

      final kept = {for (final match in matches) ?match?.id};
      await _deleteChannels(
        [for (final c in stored) if (!kept.contains(c.id)) c.id],
      );

      final knownEpgIds = {for (final c in stored) c.epgId};
      return incoming
          .any((c) => c.epgId != null && !knownEpgIds.contains(c.epgId));
    });
  }

  Future<void> _deleteChannels(List<int> ids) async {
    // In chunks: SQLite allows 32,766 variables per statement.
    for (var start = 0; start < ids.length; start += _batchSize) {
      final chunk =
          ids.sublist(start, (start + _batchSize).clamp(0, ids.length));
      await (_db.delete(_db.favorites)..where((t) => t.channelId.isIn(chunk)))
          .go();
      await (_db.delete(_db.recordings)..where((t) => t.channelId.isIn(chunk)))
          .go();
      await (_db.delete(_db.channels)..where((t) => t.id.isIn(chunk))).go();
    }
  }

  static ChannelsCompanion _toRow(
    int playlistId,
    ProviderChannel channel,
    int position,
  ) =>
      ChannelsCompanion.insert(
        playlistId: playlistId,
        name: channel.name,
        streamUrl: channel.streamUrl,
        logoUrl: Value(channel.logoUrl),
        epgId: Value(channel.epgId),
        group: Value(channel.group),
        channelNumber: Value(channel.channelNumber),
        sortOrder: Value(position),
      );

  static bool _differs(Channel stored, ProviderChannel incoming, int position) =>
      stored.name != incoming.name ||
      stored.streamUrl != incoming.streamUrl ||
      stored.logoUrl != incoming.logoUrl ||
      stored.epgId != incoming.epgId ||
      stored.group != incoming.group ||
      stored.channelNumber != incoming.channelNumber ||
      stored.sortOrder != position;
}

/// Find the stored row of every incoming channel, or null if it is new.
///
/// Neither the name nor the address identifies a channel on its own: event
/// channels are renamed every day, and addresses contain a token or a number
/// that some providers change. So this goes from the strictest comparison to the
/// loosest, and each stored row is used at most once.
List<Channel?> matchChannels(
  List<Channel> stored,
  List<ProviderChannel> incoming,
) {
  final matches = List<Channel?>.filled(incoming.length, null);
  final unusedRows = {for (final channel in stored) channel.id: channel};

  void pass(
    Object? Function(String name, String url, String? group) keyOf, {
    bool onlyIfUnique = false,
  }) {
    if (unusedRows.isEmpty) return;

    final rowsByKey = <Object, List<Channel>>{};
    for (final row in unusedRows.values) {
      final key = keyOf(row.name, row.streamUrl, row.group);
      if (key != null) rowsByKey.putIfAbsent(key, () => []).add(row);
    }

    final incomingByKey = <Object, List<int>>{};
    for (var i = 0; i < incoming.length; i++) {
      if (matches[i] != null) continue;
      final channel = incoming[i];
      final key = keyOf(channel.name, channel.streamUrl, channel.group);
      if (key != null) incomingByKey.putIfAbsent(key, () => []).add(i);
    }

    for (final MapEntry(:key, value: positions) in incomingByKey.entries) {
      final rows = rowsByKey[key];
      if (rows == null) continue;
      if (onlyIfUnique && (rows.length > 1 || positions.length > 1)) continue;
      for (var i = 0; i < positions.length && i < rows.length; i++) {
        matches[positions[i]] = rows[i];
        unusedRows.remove(rows[i].id);
      }
    }
  }

  pass((name, url, group) => (url, name, group));
  pass((name, url, group) => (url, name));
  // The address changed.
  pass((name, url, group) {
    final streamId = _streamIdPattern.firstMatch(url)?.group(1);
    return streamId == null ? null : (streamId, name);
  });
  pass((name, url, group) => (name, group), onlyIfUnique: true);
  pass((name, url, group) => name, onlyIfUnique: true);
  // Only now the address alone, for channels whose name is gone. A provider that
  // numbers its channels gives the address of one to another when it adds some.
  pass((name, url, group) => url);

  return matches;
}

/// The numeric stream id Xtream-style addresses end in: `.../12345.ts`.
final _streamIdPattern = RegExp(r'/(\d+)(?:\.\w+)?(?:\?.*)?$');
