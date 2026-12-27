import 'dart:async';
import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../core/utils/text_folding.dart';
import '../../data/datasources/local/database_service.dart';
import '../../data/repositories/epg_repository.dart' show EpgCoverage;
import '../../domain/entities/guide.dart';
import '../../domain/entities/sport_event.dart';
import '../../domain/services/team_names.dart';
import 'channel_provider.dart';
import 'epg_provider.dart';
import 'playlist_provider.dart';
import 'today_provider.dart';

// What is made from the channels and the guide is forgotten when the guide is
// closed (autoDispose). If it was kept, the first widget that asks for it again
// would bring it up to date. That changes one provider after the other in the
// middle of a build, which Riverpod does not allow.

/// Which stations have a program from now on, in all playlists. Reading it takes
/// a moment, so this one stays.
final _coverageProvider = FutureProvider<Content<EpgCoverage>>((ref) async {
  final hour = ref.watch(nowProvider.select(hourOf));
  ref.watch(guideChangesProvider);
  try {
    return Content(await ref.read(epgRepositoryProvider).getCoverage(hour));
  } catch (e) {
    AppLogger.warning('Could not read the TV guide: $e');
    rethrow;
  }
});

typedef _Failure = ({Object error, StackTrace stackTrace});

/// Why [state] has no value, also while it is tried again.
_Failure? _failureOf(AsyncValue<Object?> state) => switch (state) {
      AsyncValue(hasValue: false, :final error?, :final stackTrace) => (
          error: error,
          stackTrace: stackTrace ?? StackTrace.empty,
        ),
      _ => null,
    };

/// Null while the channels or the guide are loading.
final _stationsProvider =
    Provider.autoDispose<Content<List<GuideStation>>?>((ref) {
  // Until the playlists are there, it looks as if there were no channels.
  final isStarting = ref.watch(
      playlistsProvider.select((stored) => !stored.hasValue && !stored.hasError));
  final channels = ref.watch(channelsProvider.select(
      // Reloading means that they are those of another playlist.
      (stored) => stored.isReloading ? null : stored.value));
  final guide = ref.watch(_coverageProvider.select((coverage) {
    final stations = coverage.value;
    // After the first download, there is no guide until it has been read.
    final isUnknown = coverage.isLoading && (stations?.value.isEmpty ?? true);
    return isUnknown ? null : stations;
  }));
  if (isStarting || channels == null || guide == null) return null;

  final byGuideId = <String, List<Channel>>{};
  for (final channel in channels) {
    final guideId = channel.epgId;
    if (channel.isVod || !guide.value.containsKey(guideId)) continue;
    byGuideId.putIfAbsent(guideId!, () => []).add(channel);
  }

  // The same station can have two ids, because the provider has put its guide
  // together from several sources. Then the name and all times are the same.
  final byTimes = <Object, List<String>>{};
  for (final guideId in byGuideId.keys) {
    byTimes.putIfAbsent(guide.value[guideId]!, () => []).add(guideId);
  }
  for (final guideIds in byTimes.values) {
    if (guideIds.length == 1) continue;
    final byName = <String, String>{};
    for (final guideId in guideIds) {
      final channels = byGuideId[guideId]!;
      final name =
          foldText(GuideStation(guideId: guideId, channels: channels).name);
      final first = byName.putIfAbsent(name, () => guideId);
      if (first == guideId) continue;
      byGuideId[first]!.addAll(channels);
      byGuideId.remove(guideId);
    }
  }

  final favorites = <GuideStation>[];
  final others = <GuideStation>[];
  for (final MapEntry(key: guideId, value: channels) in byGuideId.entries) {
    final station =
        GuideStation(guideId: guideId, channels: _bestFirst(channels));
    (station.isFavorite ? favorites : others).add(station);
  }
  return Content([...favorites, ...others]);
});

/// The stations of the active playlist that have something in the guide:
/// favorites first, then in the order of the playlist.
///
/// To try again after an error, invalidate [channelsProvider] and call `reload`
/// of [guideChangesProvider].
final guideStationsProvider =
    Provider.autoDispose<AsyncValue<List<GuideStation>>>((ref) {
  final failed = ref.watch(channelsProvider.select(_failureOf)) ??
      ref.watch(_coverageProvider.select(_failureOf));
  if (failed != null) return AsyncError(failed.error, failed.stackTrace);
  final stations = ref.watch(_stationsProvider);
  return stations == null ? const AsyncLoading() : AsyncData(stations.value);
});

/// The one with a star, then the one the user has watched last: that one works.
List<Channel> _bestFirst(List<Channel> channels) {
  if (channels.length == 1) return channels;
  final sorted = [...channels];
  mergeSort(sorted, compare: (a, b) {
    if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
    final first = a.lastWatched;
    final second = b.lastWatched;
    if (first == null || second == null) {
      return first == second ? 0 : (first == null ? 1 : -1);
    }
    return second.compareTo(first);
  });
  return sorted;
}

/// What was chosen last, for when the guide is opened again.
class _ChosenFilter {
  String? key;
}

final _chosenFilterProvider = Provider((ref) => _ChosenFilter());

/// The category the guide is limited to: null for all, [favoritesFilterKey], or
/// the name of a category.
class GuideFilterNotifier extends Notifier<String?> {
  @override
  String? build() {
    final chosen = ref.watch(_chosenFilterProvider);
    final filters = ref.watch(guideFiltersProvider);
    // Nothing would be left on the screen after a refresh or a star.
    if (filters.isNotEmpty &&
        !filters.any((filter) => filter.key == chosen.key)) {
      chosen.key = null;
    }
    return chosen.key;
  }

  void select(String? filter) =>
      state = ref.read(_chosenFilterProvider).key = filter;
}

final guideFilterProvider =
    NotifierProvider.autoDispose<GuideFilterNotifier, String?>(
        GuideFilterNotifier.new);

/// A choice for [guideFilterProvider] and how many stations it leaves.
typedef GuideFilter = ({String? key, int count});

bool _matches(GuideStation station, String? filter) => switch (filter) {
      null => true,
      favoritesFilterKey => station.isFavorite,
      _ => station.channels.any((c) => c.group == filter),
    };

/// The filters that leave something, those with the most stations first after
/// "all" and the favorites.
final guideFiltersProvider = Provider.autoDispose<List<GuideFilter>>((ref) {
  final stations =
      ref.watch(guideStationsProvider).value ?? const <GuideStation>[];
  if (stations.isEmpty) return const [];
  final counts = <String, int>{};
  for (final station in stations) {
    for (final group in {for (final channel in station.channels) channel.group}) {
      if (group != null) counts[group] = (counts[group] ?? 0) + 1;
    }
  }
  final favorites = stations.where((station) => station.isFavorite).length;
  final groups = [
    for (final MapEntry(:key, value: count) in counts.entries)
      (key: key, count: count),
  ];
  mergeSort(groups, compare: (a, b) => b.count - a.count);
  return [
    (key: null, count: stations.length),
    if (favorites > 0) (key: favoritesFilterKey, count: favorites),
    ...groups,
  ];
});

/// The stations the guide shows.
final visibleStationsProvider =
    Provider.autoDispose<List<GuideStation>>((ref) {
  final filter = ref.watch(guideFilterProvider);
  final stations =
      ref.watch(guideStationsProvider).value ?? const <GuideStation>[];
  if (filter == null) return stations;
  return [
    for (final station in stations)
      if (_matches(station, filter)) station,
  ];
});

/// When the last program of all [guideStationsProvider] is over. Null if there is
/// none, and until that is known.
final guideEndProvider = Provider.autoDispose<DateTime?>((ref) {
  final stations =
      ref.watch(guideStationsProvider).value ?? const <GuideStation>[];
  final coverage = ref.watch(_coverageProvider.select((c) => c.value))?.value;
  return [
    for (final station in stations) ?coverage?[station.guideId]?.until,
  ].maxOrNull;
});

/// From when to when the guide can be scrolled: from the half hour before now to
/// the last program, but at least six hours and no more than a week.
final guideSpanProvider =
    Provider.autoDispose<({DateTime from, DateTime to})>((ref) {
  final from = ref.watch(nowProvider.select((now) {
    final hour = hourOf(now);
    return now.minute < 30
        ? hour.subtract(const Duration(minutes: 30))
        : hour;
  }));
  final until = ref.watch(guideEndProvider);
  final least = from.add(const Duration(hours: 6));
  final most = from.add(const Duration(days: 7));
  var to = until ?? least;
  if (to.isBefore(least)) to = least;
  if (to.isAfter(most)) to = most;
  return (from: from, to: to);
});

/// The hour of the evening that people look for.
const _evening = 20;

/// The times one can go to with one press, from tonight on, for a guide that ends
/// at [until]. "Now" comes on top of these.
List<DateTime> guideJumps(DateTime now, DateTime until) => [
      for (var day = 0; day < 7; day++)
        if (DateTime(now.year, now.month, now.day + day, _evening)
            case final evening
            when evening.difference(now) > const Duration(minutes: 30) &&
                evening.isBefore(until))
          evening,
    ];

/// The time the guide is set to: null to follow the clock.
class GuideTimeNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    ref.listen(nowProvider, (_, now) {
      if (state case final time? when !time.isAfter(now)) state = null;
    });
    return null;
  }

  void goTo(DateTime? time) => state = time;
}

final guideTimeProvider =
    NotifierProvider<GuideTimeNotifier, DateTime?>(GuideTimeNotifier.new);

/// Programs are read in pieces of this length: a long guide for many channels
/// has a hundred thousand of them.
const _pieceLength = Duration(hours: 6);

/// How long a piece stays in memory when it is out of sight. Long enough to
/// scroll back and forth, short enough not to keep a whole week.
const _keepPiece = Duration(seconds: 30);

DateTime _pieceAt(DateTime time) {
  final length = _pieceLength.inMilliseconds;
  final start = time.millisecondsSinceEpoch ~/ length * length;
  return DateTime.fromMillisecondsSinceEpoch(start);
}

/// How to let go of the pieces that stay while nobody looks at the guide, by
/// their start: the one that is on now and the one after it. With them, the
/// guide is complete when it is opened again.
final _keptPiecesProvider = Provider((ref) => <DateTime, void Function()>{});

final _pieceProvider = FutureProvider.autoDispose
    .family<Map<String, List<EpgProgram>>, DateTime>((ref, start) async {
  final link = ref.keepAlive();
  final kept = ref.read(_keptPiecesProvider);
  var now = ref.read(nowProvider);
  ref.listen(nowProvider, (_, time) => now = time);
  Timer? timer;
  void stopLeaving() {
    kept.remove(start);
    timer?.cancel();
  }

  ref
    ..onCancel(() {
      final current = _pieceAt(now);
      // Those from the last time the guide was open may be over.
      for (final old in [...kept.keys]) {
        if (old.isBefore(current)) kept.remove(old)!();
      }
      if (start == current || start == current.add(_pieceLength)) {
        kept[start] = link.close;
      } else {
        timer = Timer(_keepPiece, link.close);
      }
    })
    ..onResume(stopLeaving)
    ..onDispose(stopLeaving);

  ref.watch(guideChangesProvider);
  try {
    return await ref
        .read(epgRepositoryProvider)
        .getProgramsForTimeRange(start, start.add(_pieceLength));
  } catch (e) {
    AppLogger.warning('Could not read the TV guide: $e');
    // Whoever opens the guide again should not find the same error.
    link.close();
    rethrow;
  }
});

/// The games each station shows, by guide id.
final _eventsByStationProvider =
    Provider.autoDispose<Map<String, List<SportEvent>>>((ref) {
  final byStation = <String, List<SportEvent>>{};
  final events = ref.watch(sportEventsProvider).value ?? const <SportEvent>[];
  for (final event in events) {
    final guideIds = {
      for (final feed in event.feeds)
        if (feed.isNetwork) ?feed.channel.epgId,
    };
    for (final guideId in guideIds) {
      byStation.putIfAbsent(guideId, () => []).add(event);
    }
  }
  return byStation;
});

/// A part of the guide. Use [guideWindow] to make one.
typedef GuideWindow = ({DateTime from, DateTime to});

/// The part that covers [from] to [to], widened to whole pieces so that it stays
/// the same while the user scrolls a little.
GuideWindow guideWindow(DateTime from, DateTime to) {
  final first = _pieceAt(from);
  var last = _pieceAt(to);
  if (last.isBefore(to)) last = last.add(_pieceLength);
  return (
    from: first,
    // Exactly at the edge of a piece, there would be none between them.
    to: last.isAfter(first) ? last : first.add(_pieceLength),
  );
}

/// What each station shows in a part of the guide, by guide id and sorted by
/// time. Has a value as soon as the first piece is there.
final guideProgramsProvider = Provider.autoDispose
    .family<AsyncValue<Map<String, List<GuideEntry>>>, GuideWindow>(
        (ref, window) {
  final pieces = [
    for (var start = window.from;
        start.isBefore(window.to);
        start = start.add(_pieceLength))
      ref.watch(_pieceProvider(start).select(
          // The same while it is read again.
          (piece) => (programs: piece.value, failure: _failureOf(piece)))),
  ];
  final loaded = [for (final piece in pieces) ?piece.programs];
  if (loaded.isEmpty) {
    final failures = [for (final piece in pieces) ?piece.failure];
    // Another piece may still arrive.
    return failures.length < pieces.length
        ? const AsyncLoading()
        : AsyncError(failures.first.error, failures.first.stackTrace);
  }
  return AsyncData(
      _GuidePrograms(loaded, ref.watch(_eventsByStationProvider)));
});

/// Puts the programs of a station together when somebody asks for them: only a
/// few of thousands of stations are on the screen.
class _GuidePrograms extends UnmodifiableMapBase<String, List<GuideEntry>> {
  _GuidePrograms(this._pieces, this._events);

  final List<Map<String, List<EpgProgram>>> _pieces;
  final Map<String, List<SportEvent>> _events;
  final _entries = <String, List<GuideEntry>>{};

  @override
  late final Set<String> keys = {for (final piece in _pieces) ...piece.keys};

  @override
  List<GuideEntry>? operator [](Object? key) {
    if (key is! String) return null;
    if (_entries[key] case final known?) return known;
    final listed = [for (final piece in _pieces) ...?piece[key]];
    if (listed.isEmpty) return null;
    return _entries[key] = guideEntries(listed, _events[key] ?? const []);
  }
}

/// The [programs] of a station, sorted by time and one after the other, with the
/// [events] of the station on the programs that show them.
List<GuideEntry> guideEntries(
  List<EpgProgram> programs,
  List<SportEvent> events,
) {
  final byStart = <DateTime, EpgProgram>{
    for (final program in programs)
      if (program.endTime.isAfter(program.startTime) &&
          program.title.trim().isNotEmpty)
        // One that goes on from one piece into the next is in both. With another
        // id, if the guide was stored anew in between.
        program.startTime: program,
  };
  final listed = byStart.values.sortedBy((program) => program.startTime);
  final shown = _eventsOn(listed, events);
  return [
    for (final (i, program) in listed.indexed)
      GuideEntry(
        program: _until(
          program,
          i + 1 < listed.length ? listed[i + 1].startTime : null,
        ),
        event: shown[i],
      ),
  ];
}

/// Some guides overlap. The later start is the more likely one, as on the Today
/// screen.
EpgProgram _until(EpgProgram program, DateTime? next) =>
    next != null && program.endTime.isAfter(next)
        ? program.copyWith(endTime: next)
        : program;

/// Which of [events] each of [programs] shows, by position.
Map<int, SportEvent> _eventsOn(
  List<EpgProgram> programs,
  List<SportEvent> events,
) {
  final found = <int, ({List<SportEvent> events, int teams})>{};
  for (final event in events) {
    final names = [for (final team in event.teams) _TeamName(event.league, team)];
    ({int position, int teams, Duration apart})? best;
    for (final (i, program) in programs.indexed) {
      if (!_isAtTheTimeOf(event, program) || _recorded.hasMatch(program.title)) {
        continue;
      }
      final text = comparableWords('${program.title} ${program.description ?? ''}');
      final teams = names.where((name) => name.isIn(text)).length;
      final apart = event.start.difference(program.startTime).abs();
      // A show before the game is close to its start as well.
      final isBetter = best == null ||
          teams > best.teams ||
          teams == best.teams && apart < best.apart;
      if (teams > 0 && isBetter) best = (position: i, teams: teams, apart: apart);
    }
    if (best == null) continue;
    final known = found[best.position];
    if (known == null || best.teams > known.teams) {
      found[best.position] = (events: [event], teams: best.teams);
    } else if (best.teams == known.teams) {
      known.events.add(event);
    }
  }
  return {
    for (final MapEntry(key: position, value: match) in found.entries)
      // Several games in one program: a whole afternoon, or "Bills at Jets or
      // Browns at Ravens", depending on the region.
      if (match.events.every(
          (event) => const ListEquality<String>()
              .equals(event.teams, match.events.first.teams)))
        position: match.events.first,
  };
}

/// Whether [program] can be the broadcast of [event]. The same limits as in
/// `buildEvents`, which has found the event in one of the programs.
bool _isAtTheTimeOf(SportEvent event, EpgProgram program) {
  final before = event.start.difference(program.startTime);
  final left = program.endTime.difference(event.start);
  return before.abs() <= const Duration(hours: 1)
      ? left >= const Duration(minutes: 45)
      : !before.isNegative && left >= const Duration(minutes: 90);
}

/// Not the game itself, whatever teams they name.
final _recorded = RegExp(
  r'\b(highlights|hlts|replay|rewind|greatest|preview|re-?air)\b',
  caseSensitive: false,
);

/// The words by which the guide may name a team.
class _TeamName {
  _TeamName(League league, String name)
      : _nickname = switch (findProTeam(league, name)) {
          final team? => comparableWords(team.nickname),
          null => null,
        },
        _words = {...teamWords(league, name), ...comparableWords(name)}
          ..removeWhere((word) => word.length < 3);

  /// Of a team we know. Its city may have several.
  final List<String>? _nickname;
  final Set<String> _words;

  bool isIn(List<String> text) =>
      _nickname?.every(text.contains) ?? text.any(_words.contains);
}
