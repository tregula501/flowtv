import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// A Saturday evening.
final testNow = DateTime(2026, 12, 26, 20);

class _FixedNow extends NowNotifier {
  _FixedNow(this.now);

  final DateTime now;

  // Without the timer, which would outlive a widget test.
  @override
  DateTime build() => now;

  @override
  void update() {}
}

/// Plays whatever is selected, without a native player.
class OnAirPlayer extends PlayerControllerNotifier {
  @override
  PlayerState build() => const PlayerState(isPlaying: true);

  @override
  Channel? get currentChannel => ref.read(currentChannelProvider);

  @override
  bool get isPlaybackWanted => state.isPlaying;

  void show(PlayerState state) => this.state = state;
}

Channel listedChannel(
  int id,
  String name, {
  String? group,
  String? epgId,
  String? logoUrl,
  bool isFavorite = false,
  DateTime? lastWatched,
}) =>
    Channel(
      id: id,
      playlistId: 1,
      name: name,
      streamUrl: 'http://example.com/$id.ts',
      logoUrl: logoUrl,
      group: group,
      epgId: epgId,
      isFavorite: isFavorite,
      isLocked: false,
      lastWatched: lastWatched,
      sortOrder: id,
      isVod: false,
    );

EpgProgram testProgram(
  String epgId,
  String title, {
  required DateTime start,
  required DateTime end,
  String? description,
}) =>
    EpgProgram(
      id: Object.hash(epgId, start) & 0xFFFFFF,
      channelId: epgId,
      title: title,
      description: description,
      startTime: start,
      endTime: end,
    );

/// An event with [feeds] feeds, on channels numbered from [firstChannel].
SportEvent testEvent(
  String away,
  String home, {
  League league = League.nfl,
  DateTime? start,
  Duration length = const Duration(hours: 3),
  int feeds = 1,
  required int firstChannel,
}) {
  final from = start ?? testNow.subtract(const Duration(hours: 1));
  return SportEvent(
    id: '${league.name}|$away|$home',
    league: league,
    teams: [away, home],
    title: '${away.split(' ').last} at ${home.split(' ').last}',
    start: from,
    end: from.add(length),
    feeds: [
      for (var i = 0; i < feeds; i++)
        EventFeed(
          channel: listedChannel(
              firstChannel + i, '${league.name.toUpperCase()} 0$i: $away @ $home',
              group: league.name.toUpperCase()),
          label: '${league.name.toUpperCase()} 0$i',
        ),
    ],
  );
}

/// What the Today screen reads, without a database, timers or isolates.
///
/// The schedule is made from [events] by the real code. The channels of the
/// events are added to [channels].
List<Override> todayOverrides({
  List<SportEvent> events = const [],
  List<Channel> channels = const [],
  List<EpgProgram> programs = const [],
  Set<int> finished = const {},
  DateTime? now,
}) =>
    [
      finishedChannelIdsProvider.overrideWithValue(finished),
      nowProvider.overrideWith(() => _FixedNow(now ?? testNow)),
      channelsProvider.overrideWith((ref) => Stream.value([
            ...channels,
            for (final event in events)
              for (final feed in event.feeds)
                if (!channels.any((c) => c.id == feed.channel.id)) feed.channel,
          ])),
      eventSourceProvider
          .overrideWith((ref) => switch (ref.watch(channelsProvider).value) {
                final channels? => (
                    playlistId: 1,
                    channels: ListedChannels(channels),
                    day: DateTime.utc(2026, 12, 26),
                  ),
                _ => null,
              }),
      sportEventsProvider.overrideWithValue(AsyncData(events)),
      programsOnNowProvider.overrideWithValue({
        for (final program in programs) program.channelId: program,
      }),
    ];
