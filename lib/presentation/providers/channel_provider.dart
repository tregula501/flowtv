import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/text_folding.dart';
import '../../data/datasources/local/database_service.dart';
import '../../data/datasources/local/drift/app_database.dart';
import '../../domain/entities/sport_event.dart';
import '../../domain/services/event_names.dart';
import 'playlist_provider.dart';
import 'today_provider.dart';

/// Channels for active playlist
final channelsProvider = StreamProvider<List<Channel>>((ref) {
  // Only the id: anything else about the playlist can change without its
  // channels changing, and reloading would empty the list for a moment.
  final playlistId = ref.watch(activePlaylistProvider.select((p) => p?.id));

  if (playlistId == null) {
    return Stream.value([]);
  }

  final db = DatabaseService.instance;
  return (db.select(db.channels)
        ..where((t) => t.playlistId.equals(playlistId))
        ..orderBy([
          (t) => OrderingTerm.asc(t.sortOrder),
          (t) => OrderingTerm.asc(t.id),
        ]))
      .watch();
});

/// Special constant for favorites filter
const String favoritesFilterKey = '__FAVORITES__';

/// Selects the Today screen instead of a list of channels.
const String todayFilterKey = '__TODAY__';

/// Selects the TV guide instead of a list of channels.
const String guideFilterKey = '__GUIDE__';

/// Selected group notifier - migrated to Riverpod 3.x
class SelectedGroupNotifier extends Notifier<String?> {
  @override
  String? build() {
    // A category can disappear with a refresh, and another playlist has others.
    ref.listen(channelsProvider, (_, stored) {
      final isCategory = state != null &&
          state != todayFilterKey &&
          state != guideFilterKey &&
          state != favoritesFilterKey;
      // There are none as long as the playlist is loading.
      final channels = stored.value ?? const [];
      if (isCategory &&
          channels.isNotEmpty &&
          !channels.any((channel) => _groupOf(channel) == state)) {
        state = todayFilterKey;
      }
    });
    return todayFilterKey;
  }

  void select(String? group) {
    state = group;
  }
}

/// Currently selected group (null = all, or one of the constants above). The app
/// opens with Today.
final selectedGroupProvider = NotifierProvider<SelectedGroupNotifier, String?>(
  SelectedGroupNotifier.new,
);

String _groupOf(Channel channel) => channel.group ?? 'Uncategorized';

/// Filtered channels by selected group
final filteredChannelsProvider = Provider<List<Channel>>((ref) {
  final channelsAsync = ref.watch(channelsProvider);
  final selectedGroup = ref.watch(selectedGroupProvider);

  return channelsAsync.whenOrNull(
        data: (channels) {
          if (selectedGroup == null ||
              selectedGroup == todayFilterKey ||
              selectedGroup == guideFilterKey) {
            return channels;
          }
          if (selectedGroup == favoritesFilterKey) {
            return channels.where((c) => c.isFavorite).toList();
          }
          return channels.where((c) => _groupOf(c) == selectedGroup).toList();
        },
      ) ??
      [];
});

/// Favorite channels
final favoriteChannelsProvider = Provider<List<Channel>>((ref) {
  final channelsAsync = ref.watch(channelsProvider);

  return channelsAsync.whenOrNull(
        data: (channels) => channels.where((c) => c.isFavorite).toList(),
      ) ??
      [];
});

/// Current channel notifier - migrated to Riverpod 3.x
class CurrentChannelNotifier extends Notifier<Channel?> {
  @override
  Channel? build() {
    // A refresh can change the address of a channel. Opening it again has to
    // use the new one.
    ref.listen(channelsProvider, (_, channels) {
      final id = state?.id;
      if (id == null) return;
      final updated =
          channels.value?.where((channel) => channel.id == id).firstOrNull;
      if (updated != null && updated != state) state = updated;
    });
    return null;
  }

  void select(Channel? channel) {
    state = channel;
  }
}

/// Currently playing channel
final currentChannelProvider = NotifierProvider<CurrentChannelNotifier, Channel?>(
  CurrentChannelNotifier.new,
);

/// Every channel that was ever watched, most recent first
final watchedChannelsProvider = Provider<List<Channel>>((ref) {
  final channelsAsync = ref.watch(channelsProvider);

  return channelsAsync.whenOrNull(
        data: (channels) => channels
            .where((c) => c.lastWatched != null)
            .toList()
          ..sort((a, b) => b.lastWatched!.compareTo(a.lastWatched!)),
      ) ??
      [];
});

/// Recently watched channels (last 10, most recent first)
final recentlyWatchedChannelsProvider = Provider<List<Channel>>(
    (ref) => ref.watch(watchedChannelsProvider).take(10).toList());

/// Search query notifier with 300ms debounce
class ChannelSearchQueryNotifier extends Notifier<String> {
  Timer? _debounce;

  @override
  String build() {
    _debounce?.cancel();
    ref.onDispose(() => _debounce?.cancel());
    return '';
  }

  void setQuery(String query) {
    _debounce?.cancel();
    if (query.isEmpty) {
      // Clear immediately for responsiveness
      state = '';
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () {
      state = query;
    });
  }

  /// The user has finished typing.
  void submit(String query) {
    _debounce?.cancel();
    state = query;
  }

  void clear() {
    _debounce?.cancel();
    state = '';
  }
}

/// Search query
final channelSearchQueryProvider = NotifierProvider<ChannelSearchQueryNotifier, String>(
  ChannelSearchQueryNotifier.new,
);

/// The words of the search query, ready to compare.
final searchWordsProvider = Provider<List<String>>((ref) {
  final query = foldText(ref.watch(channelSearchQueryProvider));
  return query.isEmpty ? const [] : query.split(' ');
});

/// Whether the user is searching. Not while the query has no word in it, like a
/// single space.
final isSearchingProvider =
    Provider<bool>((ref) => ref.watch(searchWordsProvider).isNotEmpty);

/// The name and category of each channel, ready to compare. They stay the same
/// when a channel is watched or gets a star.
final _namesProvider = Provider<Map<int, String>>((ref) {
  final listed = ref.watch(channelsProvider
      .select((stored) => ListedChannels(stored.value ?? const [])));
  return {
    for (final channel in listed.channels)
      channel.id: foldText('${channel.name} ${channel.group ?? ''}'),
  };
});

/// The channels that wait for an event, see [isIdleSlot], or whose event is over.
/// Like the names, they stay the same when a channel is watched or gets a star.
final idleChannelIdsProvider = Provider<Set<int>>((ref) {
  final finished = ref.watch(finishedChannelIdsProvider);
  final listed = ref.watch(channelsProvider
      .select((stored) => ListedChannels(stored.value ?? const [])));
  return {
    for (final channel in listed.channels)
      if (finished.contains(channel.id) ||
          isIdleSlot(channel.name, guideId: channel.epgId))
        channel.id,
  };
});

/// The teams that play on each channel, except in games that are long over.
final _teamsOnChannelProvider = Provider<Map<int, String>>((ref) {
  ref.watch(nowProvider.select((now) => now.hour));
  final now = ref.read(nowProvider);
  return {
    for (final MapEntry(key: id, value: events)
        in ref.watch(eventsByChannelProvider).entries)
      id: foldText([
        for (final event in events)
          if (event.end.isAfter(now)) ...event.teams,
      ].join(' ')),
  };
});

/// What the guide says is on now, by guide id.
final _titlesOnNowProvider = Provider<Map<String, String>>((ref) => {
      for (final MapEntry(key: guideId, value: program)
          in ref.watch(programsOnNowProvider).entries)
        guideId: foldText(program.title),
    });

/// The channels to list: those of the selected group or, while the user is
/// searching, every channel that matches all words. It can be found by its name
/// and category, the teams that play on it, and what is on. Channels that wait
/// for an event come last.
final searchedChannelsProvider = Provider<List<Channel>>((ref) {
  final words = ref.watch(searchWordsProvider);
  if (words.isEmpty) return ref.watch(filteredChannelsProvider);

  final channels = ref.watch(channelsProvider).value ?? const <Channel>[];
  final names = ref.watch(_namesProvider);
  final teams = ref.watch(_teamsOnChannelProvider);
  final titles = ref.watch(_titlesOnNowProvider);
  bool matches(Channel channel) => words.every((word) =>
      (names[channel.id]?.contains(word) ?? false) ||
      (teams[channel.id]?.contains(word) ?? false) ||
      (titles[channel.epgId]?.contains(word) ?? false));
  final idle = ref.watch(idleChannelIdsProvider);
  final found = channels.where(matches).toList();
  return [
    for (final channel in found)
      if (!idle.contains(channel.id)) channel,
    for (final channel in found)
      if (idle.contains(channel.id)) channel,
  ];
});

/// The events that match all words the user is searching for, those that are on
/// first.
final searchedEventsProvider = Provider<List<SportEvent>>((ref) {
  final words = ref.watch(searchWordsProvider);
  if (words.isEmpty) return const [];

  final events = ref.watch(todayScheduleProvider).value?.all ?? const [];
  return [
    for (final event in events)
      if (_matches(event, words)) event,
  ];
});

bool _matches(SportEvent event, List<String> words) {
  final text = foldText([
    event.league.name,
    event.title,
    ...event.teams,
    for (final feed in event.feeds) feed.label,
  ].join(' '));
  return words.every(text.contains);
}

/// Channel operations
final channelManagerProvider = Provider<ChannelManager>((ref) {
  return ChannelManager();
});

class ChannelManager {
  AppDatabase get _db => DatabaseService.instance;

  /// Toggle favorite status
  Future<void> toggleFavorite(int channelId) async {
    final channel = await (_db.select(_db.channels)..where((t) => t.id.equals(channelId))).getSingleOrNull();
    if (channel != null) {
      await (_db.update(_db.channels)..where((t) => t.id.equals(channelId)))
          .write(ChannelsCompanion(isFavorite: Value(!channel.isFavorite)));
    }
  }

  /// Update last watched
  Future<void> markAsWatched(int channelId) async {
    await (_db.update(_db.channels)..where((t) => t.id.equals(channelId)))
        .write(ChannelsCompanion(lastWatched: Value(DateTime.now())));
  }

  /// Toggle channel lock
  Future<void> toggleLock(int channelId) async {
    final channel = await (_db.select(_db.channels)..where((t) => t.id.equals(channelId))).getSingleOrNull();
    if (channel != null) {
      await (_db.update(_db.channels)..where((t) => t.id.equals(channelId)))
          .write(ChannelsCompanion(isLocked: Value(!channel.isLocked)));
    }
  }
}
