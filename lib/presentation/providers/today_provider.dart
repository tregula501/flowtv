import 'dart:async';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../../domain/entities/sport_event.dart';
import '../../domain/services/event_names.dart';
import '../../domain/services/event_schedule.dart';
import 'channel_provider.dart';
import 'epg_provider.dart';
import 'playlist_provider.dart';

/// The time the Today screen goes by. Moves on twice a minute.
class NowNotifier extends Notifier<DateTime> {
  @override
  DateTime build() {
    final timer = Timer.periodic(const Duration(seconds: 30), (_) => update());
    ref.onDispose(timer.cancel);
    return clock.now();
  }

  /// Also called when the app returns to the front: timers stand still while
  /// a device sleeps.
  void update() => state = clock.now();
}

final nowProvider = NotifierProvider<NowNotifier, DateTime>(NowNotifier.new);

DateTime _hourOf(DateTime time) =>
    DateTime(time.year, time.month, time.day, time.hour);

/// The TV guide around now, for the channels of all playlists.
final _guideProvider = StreamProvider<List<EpgProgram>>((ref) {
  final hour = ref.watch(nowProvider.select(_hourOf));
  return ref.watch(epgRepositoryProvider).watchPrograms(
        hour.subtract(const Duration(hours: 6)),
        hour.add(const Duration(hours: 48)),
      );
});

/// What the guide says is on right now, by the guide id of the channel.
final programsOnNowProvider = Provider<Map<String, EpgProgram>>((ref) {
  final now = ref.watch(nowProvider);
  final programs = ref.watch(_guideProvider).value ?? const [];
  final onNow = <String, EpgProgram>{};
  for (final program in programs) {
    if (program.startTime.isAfter(now) || !program.endTime.isAfter(now)) {
      continue;
    }
    // Some guides overlap. The later start is the more likely one.
    final other = onNow[program.channelId];
    if (other == null || program.startTime.isAfter(other.startTime)) {
      onNow[program.channelId] = program;
    }
  }
  return onNow;
});

/// Channels, equal as long as nothing changes that an event is read from. The
/// list is stored again each time a channel is watched or gets a star.
class _Listed {
  _Listed(this.channels);

  final List<Channel> channels;

  @override
  bool operator ==(Object other) {
    if (other is! _Listed) return false;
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

typedef _Input = ({
  List<Channel> channels,
  List<EpgProgram> programs,
  DateTime now,
  DateTime? listedAt,
});

/// Off the main thread: it takes a second for a long list on a tablet.
Future<List<SportEvent>> _build(_Input input) => Isolate.run(
      () => buildEvents(
        channels: input.channels,
        programs: input.programs,
        now: input.now,
        listedAt: input.listedAt,
      ),
    );

final _builtEventsProvider = FutureProvider<List<SportEvent>>((ref) async {
  final listed = ref.watch(channelsProvider
      .select((channels) => channels.whenData(_Listed.new)));
  final programs = ref.watch(_guideProvider);
  final hour = ref.watch(nowProvider.select(_hourOf));
  final listedAt =
      ref.watch(activePlaylistProvider.select((p) => p?.lastRefresh));

  if (listed.hasError && !listed.hasValue) {
    Error.throwWithStackTrace(listed.error!, listed.stackTrace!);
  }
  final channels = listed.value?.channels;
  // Without the guide there are still the names of the channels.
  if (channels == null || programs.isLoading && !programs.hasValue) {
    return Completer<List<SportEvent>>().future;
  }
  if (channels.isEmpty) return const [];
  return _build((
    channels: channels,
    programs: programs.value ?? const [],
    now: hour,
    listedAt: listedAt,
  ));
});

/// Every event around now that a channel of the active playlist mentions,
/// sorted by start time. Keeps the last list while a new one is made.
final sportEventsProvider = Provider<AsyncValue<List<SportEvent>>>((ref) {
  final events = ref.watch(_builtEventsProvider);
  final channels = {
    for (final channel in ref.watch(channelsProvider).value ?? const <Channel>[])
      channel.id: channel,
  };
  return events.whenData((events) => [
        for (final event in events) ?_withCurrent(event, channels),
      ]);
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

/// The event the user is watching, or null if it is a regular channel.
final currentEventProvider = Provider<SportEvent?>((ref) => eventOn(
      ref.watch(currentChannelProvider),
      ref.watch(eventsByChannelProvider),
      ref.watch(nowProvider),
    ));

/// Whether a channel is only used for single events, by channel id. Their names
/// change every day, so a star or a visit says nothing about tomorrow.
final _eventChannelsProvider = Provider<Set<int>>((ref) {
  final eventsByChannel = ref.watch(eventsByChannelProvider);
  final now = ref.watch(nowProvider.select(_hourOf));
  bool isForEvents(Channel channel) {
    if (isIdleSlot(channel.name)) return true;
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

/// The channel that was on before the current one, for switching back.
final previousChannelProvider = Provider<Channel?>((ref) {
  final currentId = ref.watch(currentChannelProvider)?.id;
  return ref
      .watch(recentlyWatchedChannelsProvider)
      .firstWhereOrNull((channel) => channel.id != currentId);
});
