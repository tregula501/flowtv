import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../data/datasources/local/database_service.dart';
import '../../domain/entities/guide.dart';
import '../../domain/entities/sport_event.dart';
import 'channel_provider.dart';
import 'epg_provider.dart';
import 'today_provider.dart';

/// Which stations have a program from now on, and until when the guide goes.
final _coverageProvider =
    FutureProvider<({Set<String> guideIds, DateTime? until})>((ref) async {
  final hour = ref.watch(nowProvider.select(_hourOf));
  ref.watch(guideChangesProvider);
  final db = DatabaseService.instance;
  final programs = db.epgPrograms;
  final until = programs.endTime.max();
  final rows = await (db.selectOnly(programs)
        ..addColumns([programs.channelId, until])
        ..where(programs.endTime.isBiggerThanValue(hour))
        ..groupBy([programs.channelId]))
      .get();
  DateTime? last;
  for (final row in rows) {
    final end = row.read(until);
    if (end != null && (last == null || end.isAfter(last))) last = end;
  }
  return (
    guideIds: {for (final row in rows) row.read(programs.channelId)!},
    until: last,
  );
});

DateTime _hourOf(DateTime time) =>
    DateTime(time.year, time.month, time.day, time.hour);

/// The stations of the active playlist that have something in the guide:
/// favorites first, then in the order of the playlist.
final guideStationsProvider = Provider<AsyncValue<List<GuideStation>>>((ref) {
  final stored = ref.watch(channelsProvider);
  final coverage = ref.watch(_coverageProvider);
  if (stored.hasError && !stored.hasValue) {
    return AsyncError(stored.error!, stored.stackTrace ?? StackTrace.empty);
  }
  if (coverage.hasError && !coverage.hasValue) {
    return AsyncError(coverage.error!, coverage.stackTrace ?? StackTrace.empty);
  }
  final channels = stored.value;
  final guideIds = coverage.value?.guideIds;
  if (channels == null || guideIds == null) return const AsyncLoading();

  final byGuideId = <String, List<Channel>>{};
  for (final channel in channels) {
    final guideId = channel.epgId;
    if (guideId == null || !guideIds.contains(guideId) || channel.isVod) {
      continue;
    }
    byGuideId.putIfAbsent(guideId, () => []).add(channel);
  }
  final stations = [
    for (final MapEntry(key: guideId, value: channels) in byGuideId.entries)
      GuideStation(guideId: guideId, channels: _bestFirst(channels)),
  ];
  mergeSort(stations, compare: (a, b) {
    int rank(GuideStation station) => station.isFavorite ? 0 : 1;
    return rank(a) - rank(b);
  });
  return AsyncData(stations);
});

/// The one with a star, then the one the user has watched last: that one works.
List<Channel> _bestFirst(List<Channel> channels) {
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

/// The category the guide is limited to: null for all, [favoritesFilterKey], or
/// the name of a category.
class GuideFilterNotifier extends Notifier<String?> {
  @override
  String? build() {
    // Nothing would be left on the screen after a refresh or a star.
    ref.listen(guideFiltersProvider, (_, filters) {
      if (state != null &&
          filters.isNotEmpty &&
          !filters.any((filter) => filter.key == state)) {
        state = null;
      }
    });
    return null;
  }

  void select(String? filter) => state = filter;
}

final guideFilterProvider =
    NotifierProvider<GuideFilterNotifier, String?>(GuideFilterNotifier.new);

/// A choice for [guideFilterProvider] and how many stations it leaves.
typedef GuideFilter = ({String? key, int count});

bool _matches(GuideStation station, String? filter) => switch (filter) {
      null => true,
      favoritesFilterKey => station.channels.any((c) => c.isFavorite),
      _ => station.channels.any((c) => c.group == filter),
    };

/// The filters that leave something, those with the most stations first after
/// "all" and the favorites.
final guideFiltersProvider = Provider<List<GuideFilter>>((ref) {
  final stations =
      ref.watch(guideStationsProvider).value ?? const <GuideStation>[];
  if (stations.isEmpty) return const [];
  final counts = <String, int>{};
  for (final station in stations) {
    for (final group in {for (final channel in station.channels) channel.group}) {
      if (group != null) counts[group] = (counts[group] ?? 0) + 1;
    }
  }
  final favorites =
      stations.where((station) => _matches(station, favoritesFilterKey)).length;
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
final visibleStationsProvider = Provider<List<GuideStation>>((ref) {
  final filter = ref.watch(guideFilterProvider);
  return [
    for (final station
        in ref.watch(guideStationsProvider).value ?? const <GuideStation>[])
      if (_matches(station, filter)) station,
  ];
});

/// From when to when the guide can be scrolled: from the half hour before now to
/// the last program, but no more than a week.
final guideSpanProvider = Provider<({DateTime from, DateTime to})>((ref) {
  final from = ref.watch(nowProvider.select((now) => DateTime(now.year,
          now.month, now.day, now.hour, now.minute < 30 ? 0 : 30)
      .subtract(const Duration(minutes: 30))));
  final until = ref.watch(_coverageProvider).value?.until;
  final least = from.add(const Duration(hours: 6));
  final most = from.add(const Duration(days: 7));
  var to = until ?? least;
  if (to.isBefore(least)) to = least;
  if (to.isAfter(most)) to = most;
  return (from: from, to: to);
});

/// The hour of the evening that people look for.
const _evening = 20;

/// The times one can go to with one press, from tonight on. "Now" comes on top
/// of these.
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

DateTime _pieceAt(DateTime time) {
  final length = _pieceLength.inMilliseconds;
  final start = time.millisecondsSinceEpoch ~/ length * length;
  return DateTime.fromMillisecondsSinceEpoch(start);
}

final _pieceProvider =
    FutureProvider.family<Map<String, List<EpgProgram>>, DateTime>(
        (ref, start) async {
  ref.watch(guideChangesProvider);
  try {
    return await ref
        .read(epgRepositoryProvider)
        .getProgramsForTimeRange(start, start.add(_pieceLength));
  } catch (e) {
    AppLogger.warning('Could not read the TV guide: $e');
    rethrow;
  }
});

/// The games each station shows, by guide id.
final _eventsByStationProvider =
    Provider<Map<String, List<SportEvent>>>((ref) {
  final byStation = <String, Set<SportEvent>>{};
  for (final events in ref.watch(eventsByChannelProvider).values) {
    for (final event in events) {
      for (final feed in event.feeds) {
        final guideId = feed.channel.epgId;
        if (feed.isNetwork && guideId != null) {
          byStation.putIfAbsent(guideId, () => {}).add(event);
        }
      }
    }
  }
  return {
    for (final MapEntry(key: guideId, value: events) in byStation.entries)
      guideId: events.toList(),
  };
});

/// A part of the guide. Use [guideWindow] to make one.
typedef GuideWindow = ({DateTime from, DateTime to});

/// The part that covers [from] to [to], widened to whole pieces so that it stays
/// the same while the user scrolls a little.
GuideWindow guideWindow(DateTime from, DateTime to) {
  final last = _pieceAt(to);
  return (
    from: _pieceAt(from),
    to: last.isBefore(to) ? last.add(_pieceLength) : last,
  );
}

/// What each station shows in a part of the guide, by guide id and sorted by
/// time. Has a value as soon as the first piece is there.
final guideProgramsProvider =
    Provider.family<AsyncValue<Map<String, List<GuideEntry>>>, GuideWindow>(
        (ref, window) {
  final pieces = <AsyncValue<Map<String, List<EpgProgram>>>>[
    for (var start = window.from;
        start.isBefore(window.to);
        start = start.add(_pieceLength))
      ref.watch(_pieceProvider(start)),
  ];
  if (pieces.every((piece) => !piece.hasValue)) {
    final failed = pieces.firstWhereOrNull((piece) => piece.hasError);
    return failed == null
        ? const AsyncLoading()
        : AsyncError(failed.error!, failed.stackTrace ?? StackTrace.empty);
  }

  final events = ref.watch(_eventsByStationProvider);
  final programs = <String, List<EpgProgram>>{};
  for (final piece in pieces) {
    for (final MapEntry(key: guideId, value: listed)
        in piece.value?.entries ?? const <Never>[]) {
      final known = programs.putIfAbsent(guideId, () => []);
      for (final program in listed) {
        // One that goes on from one piece into the next is in both.
        if (known.isEmpty || known.last.id != program.id) known.add(program);
      }
    }
  }
  return AsyncData({
    for (final MapEntry(key: guideId, value: listed) in programs.entries)
      guideId: guideEntries(listed, events[guideId] ?? const []),
  });
});

/// Put the [events] of a station on the [programs] that show them.
List<GuideEntry> guideEntries(
  List<EpgProgram> programs,
  List<SportEvent> events,
) {
  final shown = <int, SportEvent>{};
  for (final event in events) {
    // There may be a preview before the game, which is about it as well.
    EpgProgram? best;
    for (final program in programs) {
      final lead = event.start.difference(program.startTime);
      final isLongEnough = program.endTime.difference(event.start) >=
          const Duration(minutes: 45);
      if (!isLongEnough || lead < const Duration(hours: -1)) continue;
      final isCloser = best == null ||
          lead.abs() < event.start.difference(best.startTime).abs();
      if (isCloser) best = program;
    }
    if (best != null) shown[best.id] = event;
  }
  return [
    for (final program in programs)
      GuideEntry(program: program, event: shown[program.id]),
  ];
}
