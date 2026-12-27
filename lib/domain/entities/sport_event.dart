import 'package:flutter/foundation.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;

/// What kind of event it is, in the order the filters are shown.
enum League { nfl, ncaaf, nba, ncaab, wnba, nhl, mlb, soccer, fights, other }

/// One channel that shows an event.
@immutable
class EventFeed {
  const EventFeed({
    required this.channel,
    required this.label,
    this.isNetwork = false,
  });

  final Channel channel;

  /// What tells it apart from the other feeds: "ESPN", "Wizards feed",
  /// "Home", "NBA 01".
  final String label;

  /// A regular TV channel that shows the event according to the guide, as
  /// opposed to one the provider has set up for it.
  final bool isNetwork;

  @override
  bool operator ==(Object other) =>
      other is EventFeed &&
      other.channel == channel &&
      other.label == label &&
      other.isNetwork == isNetwork;

  @override
  int get hashCode => Object.hash(channel, label, isNetwork);
}

/// A game, fight or show with a start time, and every channel that has it.
@immutable
class SportEvent {
  const SportEvent({
    required this.id,
    required this.league,
    required this.title,
    required this.start,
    required this.end,
    required this.feeds,
    this.teams = const [],
  });

  /// Stays the same while the event is listed, whatever happens to its feeds.
  final String id;

  final League league;

  /// Two names, the visiting team first if that is known. Empty for events
  /// without teams.
  final List<String> teams;

  /// In one line: "Raiders vs Titans", "Titans at Raiders", or the name of the
  /// show.
  final String title;

  /// In the time zone of the device.
  final DateTime start;

  /// When it is probably over. Channel names do not say, so this is an estimate
  /// and must not be shown.
  final DateTime end;

  /// Never empty. The first one is the one to open.
  final List<EventFeed> feeds;

  bool isOnAt(DateTime now) => !now.isBefore(start) && now.isBefore(end);

  /// The position of [channelId] among the feeds, or -1.
  int feedIndexOf(int? channelId) =>
      feeds.indexWhere((feed) => feed.channel.id == channelId);

  @override
  bool operator ==(Object other) =>
      other is SportEvent &&
      other.id == id &&
      other.league == league &&
      other.title == title &&
      other.start == start &&
      other.end == end &&
      listEquals(other.teams, teams) &&
      listEquals(other.feeds, feeds);

  @override
  int get hashCode => Object.hash(
      id, league, title, start, end, Object.hashAll(teams), feeds.length);
}

/// The events of the Today screen, each part sorted by start time.
@immutable
class TodaySchedule {
  const TodaySchedule({
    this.onNow = const [],
    this.laterToday = const [],
    this.tomorrow = const [],
  });

  final List<SportEvent> onNow;

  /// Until four in the morning: a game at half past midnight is still tonight.
  final List<SportEvent> laterToday;
  final List<SportEvent> tomorrow;

  Iterable<SportEvent> get all =>
      onNow.followedBy(laterToday).followedBy(tomorrow);

  bool get isEmpty => onNow.isEmpty && laterToday.isEmpty && tomorrow.isEmpty;

  /// How many events each league has, in the order of [League.values].
  Map<League, int> get counts {
    final found = <League, int>{};
    for (final event in all) {
      found[event.league] = (found[event.league] ?? 0) + 1;
    }
    return {
      for (final league in League.values) league: ?found[league],
    };
  }

  /// Only the events of [league], or everything if it is null.
  TodaySchedule only(League? league) {
    if (league == null) return this;
    List<SportEvent> pick(List<SportEvent> events) =>
        [for (final event in events) if (event.league == league) event];
    return TodaySchedule(
      onNow: pick(onNow),
      laterToday: pick(laterToday),
      tomorrow: pick(tomorrow),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TodaySchedule &&
      listEquals(other.onNow, onNow) &&
      listEquals(other.laterToday, laterToday) &&
      listEquals(other.tomorrow, tomorrow);

  @override
  int get hashCode => Object.hash(Object.hashAll(onNow),
      Object.hashAll(laterToday), Object.hashAll(tomorrow));
}
