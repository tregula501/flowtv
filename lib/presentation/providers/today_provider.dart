import 'dart:async';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../data/datasources/local/database_service.dart';
import '../../domain/entities/sport_event.dart';
import '../../domain/services/event_names.dart';
import '../../domain/services/event_schedule.dart';
import 'channel_provider.dart';
import 'epg_provider.dart';
import 'playlist_provider.dart';

/// The time the Today screen goes by. Moves on at every full and half minute of
/// the clock.
class NowNotifier extends Notifier<DateTime> {
  Timer? _timer;

  @override
  DateTime build() {
    ref.onDispose(() => _timer?.cancel());
    return _tick();
  }

  /// Also called when the app returns to the front: timers stand still while
  /// a device sleeps.
  void update() => state = _tick();

  DateTime _tick() {
    final now = clock.now();
    final passed = Duration(
      seconds: now.second % 30,
      milliseconds: now.millisecond,
    );
    _timer?.cancel();
    // A bit after the half minute. A moment before it, a game that starts then
    // would have to wait for the next one.
    _timer = Timer(
      const Duration(seconds: 30, milliseconds: 20) - passed,
      update,
    );
    return now;
  }
}

final nowProvider = NotifierProvider<NowNotifier, DateTime>(NowNotifier.new);

/// The start of the hour. Counted back from [time], because one hour comes twice
/// on the day the clocks are set back.
DateTime hourOf(DateTime time) => time.subtract(Duration(
      minutes: time.minute,
      seconds: time.second,
      milliseconds: time.millisecond,
      microseconds: time.microsecond,
    ));

/// Goes up when the TV guide has changed. A download stores it in many portions
/// one after the other, so this waits for the last one.
class GuideChangesNotifier extends Notifier<int> {
  static const _quiet = Duration(seconds: 2);

  Timer? _timer;

  @override
  int build() {
    final db = DatabaseService.instance;
    final updates = db
        .tableUpdates(TableUpdateQuery.onTable(db.epgPrograms))
        .listen((_) {
      _timer?.cancel();
      _timer = Timer(_quiet, reload);
    });
    ref.onDispose(() {
      _timer?.cancel();
      updates.cancel();
    });
    return 0;
  }

  /// Read the guide again right now: a download is complete, or the user wants
  /// to try again after an error.
  void reload() {
    _timer?.cancel();
    state++;
  }
}

final guideChangesProvider =
    NotifierProvider<GuideChangesNotifier, int>(GuideChangesNotifier.new);

/// Read something from the TV guide for the current hour, again each time the
/// guide changes. The app works without a guide as well, so this gives [empty]
/// instead of an error.
Future<({DateTime hour, T programs})> _readGuide<T>(
  Ref ref,
  Future<T> Function(DateTime hour) read, {
  required T empty,
}) async {
  final hour = ref.watch(nowProvider.select(hourOf));
  try {
    ref.watch(guideChangesProvider);
    return (hour: hour, programs: await read(hour));
  } catch (e) {
    AppLogger.warning('Could not read the TV guide: $e');
    return (hour: hour, programs: empty);
  }
}

/// The programs around now by the guide id of their channel, for the channels
/// of all playlists.
final _programsAroundNowProvider = FutureProvider((ref) => _readGuide(
      ref,
      // Longer than an hour, because the next one takes a moment to load.
      (hour) => ref
          .read(epgRepositoryProvider)
          .getProgramsForTimeRange(hour, hour.add(const Duration(hours: 2))),
      empty: const <String, List<EpgProgram>>{},
    ));

/// The programs that may be a game. A game takes longer than an hour, most other
/// programs do not.
final _broadcastsProvider = FutureProvider((ref) => _readGuide(
      ref,
      (hour) async {
        final programs = await ref
            .read(epgRepositoryProvider)
            .getProgramsForTimeRange(
              hour.subtract(const Duration(hours: 6)),
              hour.add(const Duration(hours: 48)),
              atLeast: const Duration(minutes: 75),
            );
        return [for (final listed in programs.values) ...listed];
      },
      empty: const <EpgProgram>[],
    ));

/// Carries a [value] that is the same as another one if the content is, so that
/// nobody has to rebuild for a new copy.
class Content<T> {
  const Content(this.value);

  final T value;

  // Not DeepCollectionEquality: it reads every text of every program to compare
  // two maps, which is too much for something that happens twice a minute.
  @override
  bool operator ==(Object other) =>
      other is Content<T> &&
      switch ((value, other.value)) {
        (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
          mapEquals(a, b),
        (final Set<Object?> a, final Set<Object?> b) => setEquals(a, b),
        (final List<Object?> a, final List<Object?> b) => listEquals(a, b),
        (final a, final b) => a == b,
      };

  @override
  int get hashCode => switch (value) {
        final Map<Object?, Object?> map => map.length,
        final Iterable<Object?> items => items.length,
        final other => other.hashCode,
      };
}

final _onNowProvider = Provider<Content<Map<String, EpgProgram>>>((ref) {
  final now = ref.watch(nowProvider);
  final programs = ref.watch(_programsAroundNowProvider).value?.programs;
  return Content({
    for (final MapEntry(key: guideId, value: listed)
        in programs?.entries ?? const <Never>[])
      // Some guides overlap. The later start is the more likely one.
      guideId: ?listed.lastWhereOrNull((program) =>
          !program.startTime.isAfter(now) && program.endTime.isAfter(now)),
  });
});

/// What the guide says is on right now, by the guide id of the channel.
final programsOnNowProvider = Provider<Map<String, EpgProgram>>(
    (ref) => ref.watch(_onNowProvider).value);

/// Channels, equal as long as nothing changes that an event or a search goes
/// by. The list is stored again each time a channel is watched or gets a star.
class ListedChannels {
  const ListedChannels(this.channels);

  final List<Channel> channels;

  @override
  bool operator ==(Object other) {
    if (other is! ListedChannels) return false;
    if (identical(channels, other.channels)) return true;
    if (channels.length != other.channels.length) return false;
    for (var i = 0; i < channels.length; i++) {
      final a = channels[i];
      final b = other.channels[i];
      if (a.id != b.id ||
          a.name != b.name ||
          a.group != b.group ||
          a.epgId != b.epgId ||
          a.isVod != b.isVod) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => channels.length;
}

/// What events were found in. The channels change with a download, the day at
/// 4 AM.
typedef EventSource = ({int? playlistId, ListedChannels channels, DateTime day});

/// The events that were found in the channels of a playlist, and the channels
/// whose event is over.
typedef _Built = ({
  EventSource source,
  List<SportEvent> events,
  Set<int> finished,
});

/// Off the main thread: it takes a second for a long list on a tablet.
///
/// Null while the channels or the guide are still loading.
final _builtEventsProvider = FutureProvider<_Built?>((ref) async {
  final playlist = ref.watch(activePlaylistProvider
      .select((p) => (id: p?.id, listedAt: p?.lastRefresh)));
  final isStarting = ref.watch(
      playlistsProvider.select((stored) => !stored.hasValue && !stored.hasError));
  final listed = ref.watch(channelsProvider.select((stored) =>
      switch (stored.value) {
        // Reloading means that they are those of another playlist.
        final channels? when !stored.isReloading => ListedChannels(channels),
        _ => null,
      }));
  final guide = ref.watch(_broadcastsProvider.select((guide) => guide.value));
  if (isStarting || listed == null || guide == null) return null;
  final source = (
    playlistId: playlist.id,
    channels: listed,
    day: listDayAt(guide.hour),
  );
  if (listed.channels.isEmpty) {
    return (
      source: source,
      events: const <SportEvent>[],
      finished: const <int>{},
    );
  }

  // A new list arrives in pieces: the channels, the time, the guide for them.
  var isOutdated = false;
  ref.onDispose(() => isOutdated = true);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  if (isOutdated) return null;

  final (:events, :finished) = await _build((
    channels: listed.channels,
    programs: guide.programs,
    now: guide.hour,
    listedAt: playlist.listedAt,
  ));
  return (source: source, events: events, finished: finished);
}, name: 'builtEvents');

typedef _Input = ({
  List<Channel> channels,
  List<EpgProgram> programs,
  DateTime now,
  DateTime? listedAt,
});

/// A function of its own, so that nothing but [input] goes to the isolate.
Future<({List<SportEvent> events, Set<int> finished})> _build(_Input input) =>
    Isolate.run(() => (
          events: buildEvents(
            channels: input.channels,
            programs: input.programs,
            now: input.now,
            listedAt: input.listedAt,
          ),
          finished: finishedChannels(input.channels, input.now),
        ));

/// Null as long as nobody has looked for events in this playlist. Changes when
/// the events of a new list are there, and not before.
final eventSourceProvider = Provider<EventSource?>((ref) {
  final source =
      ref.watch(_builtEventsProvider.select((built) => built.value?.source));
  final playlistId = ref.watch(activePlaylistProvider.select((p) => p?.id));
  return source?.playlistId == playlistId ? source : null;
});

/// The channels whose name still mentions an event that is over, by id. Looked
/// up once an hour.
final finishedChannelIdsProvider = Provider<Set<int>>((ref) =>
    ref.watch(_builtEventsProvider.select((built) => built.value?.finished)) ??
    const {});

/// The events with their channels as they are stored now, or null if there is no
/// list for this playlist yet. Keeps the last one while a new one is made.
final _currentEventsProvider = Provider<Content<List<SportEvent>?>>((ref) {
  final built = ref.watch(_builtEventsProvider.select((built) => built.value));
  final playlistId = ref.watch(activePlaylistProvider.select((p) => p?.id));
  if (built == null || built.source.playlistId != playlistId) {
    return const Content(null);
  }
  final used = {
    for (final event in built.events)
      for (final feed in event.feeds) feed.channel.id,
  };
  final channels = {
    for (final channel in ref.watch(channelsProvider).value ?? const <Channel>[])
      if (used.contains(channel.id)) channel.id: channel,
  };
  return Content([
    for (final event in built.events) ?_withCurrent(event, channels),
  ]);
});

/// Every event around now that a channel of the active playlist mentions,
/// sorted by start time. Only loading as long as there is nothing to show.
final sportEventsProvider = Provider<AsyncValue<List<SportEvent>>>((ref) {
  final events = ref.watch(_currentEventsProvider).value;
  if (events != null) return AsyncData(events);

  // Also while it is tried again: that can take a minute.
  ({Object error, StackTrace stackTrace})? failure(AsyncValue<Object?> state) =>
      switch (state) {
        AsyncValue(hasValue: false, :final error?, :final stackTrace?) => (
            error: error,
            stackTrace: stackTrace
          ),
        _ => null,
      };
  final failed = ref.watch(channelsProvider.select(failure)) ??
      ref.watch(_builtEventsProvider.select(failure));
  return failed == null
      ? const AsyncLoading()
      : AsyncError(failed.error, failed.stackTrace);
});

/// [event] with its channels as they are stored now, favorites first.
SportEvent? _withCurrent(SportEvent event, Map<int, Channel> channels) {
  final feeds = [
    for (final feed in event.feeds)
      if (channels[feed.channel.id] case final channel?)
        EventFeed(
          channel: channel,
          label: feed.label,
          isNetwork: feed.isNetwork,
        ),
  ];
  if (feeds.isEmpty) return null;
  mergeSort(feeds, compare: (a, b) {
    int rank(EventFeed feed) => feed.channel.isFavorite ? 0 : 1;
    return rank(a) - rank(b);
  });
  return SportEvent(
    id: event.id,
    league: event.league,
    teams: event.teams,
    title: event.title,
    start: event.start,
    end: event.end,
    feeds: feeds,
  );
}

/// What the Today screen shows, before the league filter.
final todayScheduleProvider = Provider<AsyncValue<TodaySchedule>>((ref) {
  final now = ref.watch(nowProvider);
  return ref
      .watch(sportEventsProvider)
      .whenData((events) => scheduleAt(events, now));
});

/// The league the user has picked on the Today screen, or null for all.
class LeagueFilterNotifier extends Notifier<League?> {
  @override
  League? build() {
    // Nothing would be left on the screen, and no button to get back.
    ref.listen(todayScheduleProvider, (_, schedule) {
      final counts = schedule.value?.counts;
      if (counts != null && state != null && !counts.containsKey(state)) {
        state = null;
      }
    });
    return null;
  }

  void select(League? league) => state = league;
}

final leagueFilterProvider =
    NotifierProvider<LeagueFilterNotifier, League?>(LeagueFilterNotifier.new);

/// The events each channel shows, by channel id.
final eventsByChannelProvider = Provider<Map<int, List<SportEvent>>>((ref) {
  final byChannel = <int, List<SportEvent>>{};
  for (final event in ref.watch(sportEventsProvider).value ?? const []) {
    for (final feed in event.feeds) {
      byChannel.putIfAbsent(feed.channel.id, () => []).add(event);
    }
  }
  return byChannel;
});

/// What [channel] shows at [now]: the event that is on or, for a channel that
/// is only used for events, the one it is waiting for.
SportEvent? eventOn(
  Channel? channel,
  Map<int, List<SportEvent>> eventsByChannel,
  DateTime now,
) {
  if (channel == null) return null;
  final events = eventsByChannel[channel.id] ?? const [];
  final onNow = events.lastWhereOrNull((event) => event.isOnAt(now));
  if (onNow != null) return onNow;
  return events.firstWhereOrNull((event) =>
      event.start.isAfter(now) &&
      !event.feeds[event.feedIndexOf(channel.id)].isNetwork);
}

/// Like [eventOn], but also after the event should be over.
///
/// The end is only an estimate, and a game can go into overtime. So a channel
/// that is only used for events keeps the last one until the next one starts. A
/// TV channel goes on with something else.
SportEvent? eventWatchedOn(
  Channel? channel,
  Map<int, List<SportEvent>> eventsByChannel,
  DateTime now,
) {
  final event = eventOn(channel, eventsByChannel, now);
  if (channel == null || event != null && event.isOnAt(now)) return event;
  final last = eventsByChannel[channel.id]?.lastWhereOrNull((event) =>
      !event.start.isAfter(now) &&
      !event.feeds[event.feedIndexOf(channel.id)].isNetwork);
  return last ?? event;
}

/// The event the user is watching, or null if it is a regular channel.
final currentEventProvider = Provider<SportEvent?>((ref) => eventWatchedOn(
      ref.watch(currentChannelProvider),
      ref.watch(eventsByChannelProvider),
      ref.watch(nowProvider),
    ));

/// Whether a channel is only used for single events, by channel id. Their names
/// change every day, so a star or a visit says nothing about tomorrow.
final _eventChannelsProvider = Provider<Set<int>>((ref) {
  final eventsByChannel = ref.watch(eventsByChannelProvider);
  final now = ref.watch(nowProvider.select(hourOf));
  bool isForEvents(Channel channel) {
    if (isEventChannel(channel.name, guideId: channel.epgId)) return true;
    final events = eventsByChannel[channel.id];
    if (events != null) {
      final event = events.first;
      return !event.feeds[event.feedIndexOf(channel.id)].isNetwork;
    }
    return parseEventName(channel.name, group: channel.group, now: now) != null;
  }

  return {
    for (final channel in {
      ...ref.watch(favoriteChannelsProvider),
      ...ref.watch(recentlyWatchedChannelsProvider),
    })
      if (isForEvents(channel)) channel.id,
  };
});

/// The regular channels of the user: favorites, then recently watched ones.
final yourChannelsProvider = Provider<List<Channel>>((ref) {
  final forEvents = ref.watch(_eventChannelsProvider);
  final seen = <int>{};
  return [
    for (final channel in [
      ...ref.watch(favoriteChannelsProvider),
      ...ref.watch(recentlyWatchedChannelsProvider),
    ])
      if (!forEvents.contains(channel.id) && seen.add(channel.id)) channel,
  ].take(12).toList();
});

/// The channel that was on before the current one, for switching back. Neither
/// another feed of the same event nor one that has no event any more, or another
/// one than on the day it was watched.
final previousChannelProvider = Provider<Channel?>((ref) {
  final currentId = ref.watch(currentChannelProvider)?.id;
  final event = ref.watch(currentEventProvider);
  final today =
      ref.watch(nowProvider.select(hourOf)).subtract(const Duration(hours: 12));
  return ref.watch(watchedChannelsProvider).firstWhereOrNull((channel) =>
      channel.id != currentId &&
      (event == null || event.feedIndexOf(channel.id) == -1) &&
      !isIdleSlot(channel.name, guideId: channel.epgId) &&
      !(isEventChannel(channel.name, guideId: channel.epgId) &&
          channel.lastWatched!.isBefore(today)));
});
