import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';

import '../datasources/local/database_service.dart';
import '../datasources/local/drift/app_database.dart';
import '../datasources/remote/xmltv_parser.dart';
import '../../core/utils/logger.dart';

/// Progress callback for tracking import progress
/// [current] is the number of items processed so far
/// [total] is the total number of items to process
/// [phase] describes what phase we're in (e.g., "Downloading", "Parsing", "Storing")
typedef ProgressCallback = void Function(int current, int total, String phase);

/// What a guide download has stored: how many programs, and for which channels.
typedef EpgImport = ({int programs, Set<String> epgIds});

/// The channels that have something in the guide, by guide id, and until when it
/// goes. The number is the same for two channels if the times of all their
/// programs are.
typedef EpgCoverage = ({Map<String, int> stations, DateTime? until});

/// Repository for EPG data operations
class EpgRepository {
  AppDatabase get _db => DatabaseService.instance;

  /// Fetch and store EPG from URL with optional progress callback.
  ///
  /// The whole pipeline (download, XMLTV parse, batch upsert) runs in a
  /// worker isolate via [computeWithDatabase] — building companions and batch
  /// payloads for 100k+ programs on the main isolate janks the UI for the
  /// entire store phase, even though statement execution is already
  /// backgrounded. Stream queries on the main connection still get update
  /// notifications, so open guide views refresh as usual.
  Future<EpgImport> fetchAndStoreEpg(
    String url, {
    ProgressCallback? onProgress,
  }) async {
    // Plugins cannot be reached from the worker, so look this up here.
    final tempDir = (await getTemporaryDirectory()).path;
    final progressPort = ReceivePort();
    final subscription = progressPort.listen((message) {
      if (message is List && message.length == 3) {
        onProgress?.call(
            message[0] as int, message[1] as int, message[2] as String);
      }
    });

    try {
      return await _db.computeWithDatabase(
        connect: AppDatabase.fromConnection,
        computation: _makeComputation(url, tempDir, progressPort.sendPort),
      );
    } finally {
      await subscription.cancel();
      progressPort.close();
    }
  }

  /// Builds the isolate computation in a scope that holds ONLY sendable
  /// values. Creating this closure inline in [fetchAndStoreEpg] drags the
  /// whole enclosing context across the isolate boundary — including the
  /// caller's [onProgress] callback and everything it captures (timers,
  /// providers) — which fails with "object is unsendable".
  static Future<EpgImport> Function(AppDatabase) _makeComputation(
    String url,
    String tempDir,
    SendPort progress,
  ) {
    return (db) => _downloadParseAndStore(db, url, tempDir, progress);
  }

  /// Runs inside the worker isolate — must not touch main-isolate state.
  static Future<EpgImport> _downloadParseAndStore(
    AppDatabase db,
    String url,
    String tempDir,
    SendPort progress,
  ) async {
    // Statics are per-isolate — without this the worker's logs are dropped.
    AppLogger.init();
    progress.send([0, 100, 'Downloading EPG...']);

    final parser = XmltvParser();
    final List<XmltvProgram> parsed;
    var epgIds = <String>{};
    try {
      final result = await parser.parseFromUrl(
        url,
        tempDir: Directory(tempDir),
        keep: () async {
          final wanted = await _wantedPrograms(db);
          epgIds = wanted.channelIds;
          return wanted;
        },
      );
      parsed = result.programs;
    } finally {
      parser.close();
    }
    // Some guides have programs that end before they start.
    final programs = [
      for (final program in parsed)
        if (program.endTime.isAfter(program.startTime)) program,
    ];
    final total = programs.length;

    AppLogger.info('Parsed $total EPG programs, starting differential upsert...');
    progress.send([0, total, 'Updating programs...']);

    // Differential upsert — INSERT OR REPLACE keyed on (channel_id, start_time).
    // Unchanged rows get replaced in-place; new rows are inserted; stale rows cleaned up after.
    const batchSize = 1000;
    int processed = 0;

    for (int i = 0; i < programs.length; i += batchSize) {
      final end = (i + batchSize > programs.length) ? programs.length : i + batchSize;
      final chunk = programs.sublist(i, end);

      await db.batch((batch) {
        for (final program in chunk) {
          final companion = EpgProgramsCompanion.insert(
              channelId: program.channelId,
              title: program.title,
              startTime: program.startTime,
              endTime: program.endTime,
              description: Value(program.description),
              category: Value(program.category),
              episode: Value(program.episode),
              iconUrl: Value(program.iconUrl),
          );
          batch.insert(
            db.epgPrograms,
            companion,
            onConflict: DoUpdate(
              (old) => EpgProgramsCompanion.custom(
                title: Variable(program.title),
                endTime: Variable(program.endTime),
                description: Variable(program.description),
                category: Variable(program.category),
                episode: Variable(program.episode),
                iconUrl: Variable(program.iconUrl),
              ),
              target: [db.epgPrograms.channelId, db.epgPrograms.startTime],
            ),
          );
        }
      });

      processed = end;
      progress.send([processed, total, 'Updating programs...']);
    }

    // Clean up programs that are over, belong to no channel any more, or have
    // been moved to another time
    final deleted = await _deleteUnneeded(db) + await _deleteReplaced(db, programs);
    if (deleted > 0) {
      AppLogger.info('EPG: Cleaned up $deleted stale programs');
      await _reclaimSpace(db);
    }

    AppLogger.info('EPG: Upserted $total programs');
    return (programs: total, epgIds: epgIds);
  }

  /// In portions. All queries of the app share one connection, and the first
  /// cleanup of an old, unfiltered guide removes hundreds of thousands of rows.
  static Future<int> _deleteUnneeded(AppDatabase db) async {
    const portion = 5000;
    final programs = db.epgPrograms;
    var deleted = 0;
    while (true) {
      final unneeded = db.selectOnly(programs)
        ..addColumns([programs.id])
        ..where(
          programs.endTime
                  .isSmallerThanValue(DateTime.now().subtract(_keepEnded)) |
              programs.channelId.isNotInQuery(_listedEpgIds(db)),
        )
        ..limit(portion);
      final count = await (db.delete(programs)
            ..where((t) => t.id.isInQuery(unneeded)))
          .go();
      deleted += count;
      if (count < portion) return deleted;
    }
  }

  /// Remove what an earlier download has stored for the same time as [programs],
  /// and is not a part of them any more.
  ///
  /// A program is replaced by one with the same start. If a game begins ten
  /// minutes later than planned, both would be on at the same time.
  static Future<int> _deleteReplaced(
    AppDatabase db,
    List<XmltvProgram> programs,
  ) async {
    int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

    final listed = <String, ({Set<int> starts, int from, int to})>{};
    for (final program in programs) {
      final start = seconds(program.startTime);
      final end = seconds(program.endTime);
      final known = listed[program.channelId];
      listed[program.channelId] = known == null
          ? (starts: {start}, from: start, to: end)
          : (
              starts: known.starts..add(start),
              from: min(known.from, start),
              to: max(known.to, end),
            );
    }

    final stored = db.epgPrograms;
    final rows = await (db.selectOnly(stored)
          ..addColumns(
              [stored.id, stored.channelId, stored.startTime, stored.endTime]))
        .get();
    final replaced = <int>[];
    for (final row in rows) {
      final guide = listed[row.read(stored.channelId)];
      if (guide == null) continue;
      final start = seconds(row.read(stored.startTime)!);
      final isAtThatTime =
          start < guide.to && seconds(row.read(stored.endTime)!) > guide.from;
      if (isAtThatTime && !guide.starts.contains(start)) {
        replaced.add(row.read(stored.id)!);
      }
    }
    for (final ids in replaced.slices(5000)) {
      await (db.delete(stored)..where((t) => t.id.isIn(ids))).go();
    }
    return replaced.length;
  }

  /// How long programs stay in the guide after they ended.
  static const _keepEnded = Duration(hours: 6);

  /// The guide ids of all channels in all playlists.
  Future<Set<String>> getListedEpgIds() async =>
      (await _wantedPrograms(_db)).channelIds;

  /// The guide ids of all channels in all playlists.
  static JoinedSelectStatement _listedEpgIds(AppDatabase db) =>
      db.selectOnly(db.channels, distinct: true)
        ..addColumns([db.channels.epgId])
        ..where(db.channels.epgId.isNotNull());

  /// Guides cover every channel the provider has, usually hundreds of times
  /// more than a playlist contains.
  static Future<XmltvFilter> _wantedPrograms(AppDatabase db) async {
    final ids = await _listedEpgIds(db)
        .map((row) => row.read(db.channels.epgId)!)
        .get();
    return (
      channelIds: ids.toSet(),
      endsAfter: DateTime.now().subtract(_keepEnded),
    );
  }

  /// SQLite never shrinks its file on its own. Rebuild it when most of it is
  /// empty, as it is after the first cleanup of an old, unfiltered guide.
  static Future<void> _reclaimSpace(AppDatabase db) async {
    Future<int> read(String pragma) async =>
        (await db.customSelect('PRAGMA $pragma').getSingle())
            .data
            .values
            .first as int;

    final pages = await read('page_count');
    final free = await read('freelist_count');
    if (free < 5000 || free < pages ~/ 2) return;

    try {
      await db.customStatement('VACUUM');
      await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
      AppLogger.info('EPG: Database shrunk from $pages to '
          '${await read('page_count')} pages');
    } catch (e) {
      AppLogger.warning('EPG: Could not shrink the database: $e');
    }
  }

  /// The programs between two times by the guide id of their channel, sorted by
  /// start time. Includes those that go on beyond [from] or [to], but none
  /// shorter than [atLeast].
  ///
  /// Read in a worker isolate: there can be tens of thousands, and turning them
  /// into objects would stop the app for a moment, in the middle of scrolling.
  Future<Map<String, List<EpgProgram>>> getProgramsForTimeRange(
    DateTime from,
    DateTime to, {
    Duration atLeast = const Duration(seconds: 1),
  }) =>
      _db.computeWithDatabase(
        connect: AppDatabase.fromConnection,
        computation: _makeProgramQuery(from, to, atLeast),
      );

  /// In a scope of its own, see [_makeComputation].
  static Future<Map<String, List<EpgProgram>>> Function(AppDatabase)
      _makeProgramQuery(DateTime from, DateTime to, Duration atLeast) {
    return (db) async {
      final programs = await (db.select(db.epgPrograms)
            ..where((t) =>
                t.startTime.isSmallerThanValue(to) &
                t.endTime.isBiggerThanValue(from) &
                (t.endTime.unixepoch - t.startTime.unixepoch)
                    .isBiggerOrEqualValue(atLeast.inSeconds))
            ..orderBy([
              (t) => OrderingTerm.asc(t.channelId),
              (t) => OrderingTerm.asc(t.startTime),
            ]))
          .get();

      final grouped = <String, List<EpgProgram>>{};
      for (final program in programs) {
        grouped.putIfAbsent(program.channelId, () => []).add(program);
      }
      return grouped;
    };
  }

  /// Which channels have a program that ends after [time], and when the last one
  /// of all is over.
  Future<EpgCoverage> getCoverage(DateTime time) => _db.computeWithDatabase(
        connect: AppDatabase.fromConnection,
        computation: _makeCoverageQuery(time),
      );

  /// In a scope of its own, see [_makeComputation].
  static Future<EpgCoverage> Function(AppDatabase) _makeCoverageQuery(
    DateTime time,
  ) {
    return (db) async {
      final programs = db.epgPrograms;
      final until = programs.endTime.max();
      final times = (programs.startTime.unixepoch * const Constant(31) +
              programs.endTime.unixepoch)
          .sum();
      final rows = await (db.selectOnly(programs)
            ..addColumns([programs.channelId, until, times])
            ..where(programs.endTime.isBiggerThanValue(time) &
                programs.endTime.isBiggerThan(programs.startTime) &
                programs.title.trim().equals('').not())
            ..groupBy([programs.channelId]))
          .get();

      final stations = <String, int>{};
      DateTime? last;
      for (final row in rows) {
        stations[row.read(programs.channelId)!] = row.read(times)!;
        final end = row.read(until)!;
        if (last == null || end.isAfter(last)) last = end;
      }
      return (stations: stations, until: last);
    };
  }
}
