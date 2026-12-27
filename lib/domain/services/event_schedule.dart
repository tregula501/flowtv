import 'package:collection/collection.dart';

import '../../core/utils/text_folding.dart';
import '../../core/utils/time_zones.dart';
import '../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../entities/sport_event.dart';
import 'event_names.dart';
import 'team_names.dart';

/// How far apart two channels may put the start of the same game. Some give the
/// kickoff, others the start of the broadcast.
const _sameStart = Duration(minutes: 45);

/// Roughly how long an event takes, on the long side: a game that is still
/// running must not disappear from the screen.
Duration _lengthOf(League league) => switch (league) {
      League.nfl => const Duration(hours: 3, minutes: 45),
      League.ncaaf => const Duration(hours: 4),
      League.nba || League.nhl => const Duration(hours: 3),
      League.ncaab || League.wnba => const Duration(hours: 2, minutes: 45),
      League.mlb => const Duration(hours: 3, minutes: 45),
      League.soccer => const Duration(hours: 2, minutes: 15),
      League.fights => const Duration(hours: 5),
      League.other => const Duration(hours: 3),
    };

/// Collect the events that the names of [channels] mention, from half a day ago
/// to two days ahead, sorted by start time.
///
/// The same game is usually listed several times, in different words. It becomes
/// one event with several feeds. [programs] is the TV guide: a regular channel
/// that shows the game according to its description becomes a feed as well.
///
/// [listedAt] is when the names were downloaded. Names without a date are about
/// that day.
List<SportEvent> buildEvents({
  required List<Channel> channels,
  required DateTime now,
  List<EpgProgram> programs = const [],
  DateTime? listedAt,
  ListedEvent? Function(Channel channel)? read,
}) {
  read ??= (channel) =>
      parseEventName(channel.name, group: channel.group, now: now);
  final earliest = now.subtract(const Duration(hours: 12));
  final latest = now.add(const Duration(hours: 48));

  final groups = <_Group>[];
  final undated = <_Listing>[];
  for (final channel in channels) {
    if (channel.isVod) continue;
    final event = read(channel);
    if (event == null) continue;
    final listing = _Listing(channel, event);
    final start = event.start;
    if (start == null) {
      undated.add(listing);
    } else if (start.isAfter(earliest) && start.isBefore(latest)) {
      _addTo(groups, listing, start);
    }
  }

  // Second, when all dated games are known: "1pm Browns at Ravens" may be about
  // any day, but another channel often says which.
  final today = EventZone.eastern.clockAt(now);
  final isListOfToday = listedAt == null ||
      _isSameDay(EventZone.eastern.clockAt(listedAt), today);
  for (final listing in undated) {
    final clock = listing.event.clock!;
    final known = groups.firstWhereOrNull((group) =>
        group.isSameEvent(listing) &&
        (_easternClock(group.start) - clock).abs() <= _sameStart.inMinutes);
    if (known != null) {
      known.listings.add(listing);
    } else if (isListOfToday && _playsDaily(listing.event.league)) {
      _addTo(
        groups,
        listing,
        EventZone.eastern
            .at(today.year, today.month, today.day, clock ~/ 60, clock % 60),
      );
    }
  }

  final networks = <String, List<Channel>>{};
  for (final channel in channels) {
    final guideId = channel.epgId;
    if (guideId == null || guideId.isEmpty || channel.isVod) continue;
    if (read(channel) != null || isIdleSlot(channel.name)) continue;
    networks.putIfAbsent(guideId, () => []).add(channel);
  }
  final broadcasts = [
    for (final program in programs)
      if (program.endTime.isAfter(earliest) && program.startTime.isBefore(latest))
        if (networks[program.channelId] case final channels?)
          _Broadcast(program, channels),
  ];

  final ids = <String, int>{};
  return [
    for (final group in groups)
      group.toEvent(
        broadcasts.where((broadcast) => broadcast.shows(group)),
        (id) => ids[id] = (ids[id] ?? 0) + 1,
      ),
  ]..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      final byLeague = a.league.index.compareTo(b.league.index);
      return byLeague != 0 ? byLeague : a.title.compareTo(b.title);
    });
}

/// Sort [events] into what is on at [now], what is still to come tonight, and
/// tomorrow.
TodaySchedule scheduleAt(List<SportEvent> events, DateTime now) {
  // The night belongs to the day before.
  final nightEnds =
      DateTime(now.year, now.month, now.day + (now.hour < 4 ? 0 : 1), 4);
  final tomorrowEnds =
      DateTime(nightEnds.year, nightEnds.month, nightEnds.day + 1, 4);

  final onNow = <SportEvent>[];
  final laterToday = <SportEvent>[];
  final tomorrow = <SportEvent>[];
  for (final event in events) {
    if (event.isOnAt(now)) {
      onNow.add(event);
    } else if (!event.start.isAfter(now)) {
      continue; // over
    } else if (event.start.isBefore(nightEnds)) {
      laterToday.add(event);
    } else if (event.start.isBefore(tomorrowEnds)) {
      tomorrow.add(event);
    }
  }
  return TodaySchedule(
    onNow: onNow,
    laterToday: laterToday,
    tomorrow: tomorrow,
  );
}

/// These have games on most days, and lists of them are about one day.
bool _playsDaily(League league) => switch (league) {
      League.nba || League.wnba || League.nhl || League.mlb => true,
      _ => false,
    };

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

int _easternClock(DateTime moment) {
  final clock = EventZone.eastern.clockAt(moment);
  return clock.hour * 60 + clock.minute;
}

void _addTo(List<_Group> groups, _Listing listing, DateTime start) {
  final group = groups.firstWhereOrNull((group) =>
      group.start.difference(start).abs() <= _sameStart &&
      group.isSameEvent(listing));
  if (group == null) {
    groups.add(_Group(listing, start));
  } else {
    group.listings.add(listing);
    group.starts.add(start);
  }
}

/// One channel and what its name says.
class _Listing {
  _Listing(this.channel, this.event)
      : teams = [for (final team in event.teams) _Team(event.league, team)];

  final Channel channel;
  final ListedEvent event;
  final List<_Team> teams;
}

/// A team under the name one channel gives it.
class _Team {
  _Team(League league, this.written) : pro = findProTeam(league, written);

  final String written;
  final ProTeam? pro;

  late final List<String> words = [
    for (final word in foldText(written).split(' '))
      if (!clubWords.contains(word)) _spelledOut[word] ?? word,
  ];

  static const _spelledOut = {'utd': 'united', 'st': 'state', 'so': 'southern'};

  /// Whether both mean the same team. Only good enough together with the other
  /// team and the time: "Miami" is also the start of "Miami Ohio".
  bool isSameAs(_Team other) {
    if (pro != null && other.pro != null) return pro == other.pro;
    final shorter = words.length <= other.words.length ? words : other.words;
    final longer = [...identical(shorter, words) ? other.words : words];
    if (shorter.isEmpty) return false;

    var hasFullWord = false;
    for (final word in shorter) {
      // "C Michigan" and "Central Michigan", "Pitt" and "Pittsburgh"
      final at = longer.indexWhere((other) =>
          other == word ||
          other.startsWith(word) ||
          (word == 'state' && other == 'saint'));
      if (at == -1) return false;
      if (word.length >= 3) hasFullWord = true;
      longer.removeAt(at);
    }
    return hasFullWord;
  }
}

/// All channels that list the same event.
class _Group {
  _Group(_Listing first, DateTime start)
      : listings = [first],
        starts = [start];

  final List<_Listing> listings;
  final List<DateTime> starts;

  /// What most channels say. If they disagree, the latest: a broadcast starts
  /// before the game, never after it.
  DateTime get start {
    final votes = <DateTime, int>{};
    for (final start in starts) {
      votes[start] = (votes[start] ?? 0) + 1;
    }
    return votes.entries.reduce((best, entry) {
      if (entry.value != best.value) {
        return entry.value > best.value ? entry : best;
      }
      return entry.key.isAfter(best.key) ? entry : best;
    }).key;
  }

  League get league =>
      listings
          .map((listing) => listing.event.league)
          .firstWhereOrNull((league) => league != League.other) ??
      League.other;

  bool isSameEvent(_Listing listing) {
    final mine = listings.first.event.league;
    final its = listing.event.league;
    if (mine != its && mine != League.other && its != League.other) {
      return false;
    }
    return listings.any((known) {
      if (known.teams.isEmpty || listing.teams.isEmpty) {
        return known.teams.isEmpty &&
            listing.teams.isEmpty &&
            foldText(known.event.title) == foldText(listing.event.title);
      }
      final [first, second] = known.teams;
      final [itsFirst, itsSecond] = listing.teams;
      return first.isSameAs(itsFirst) && second.isSameAs(itsSecond) ||
          first.isSameAs(itsSecond) && second.isSameAs(itsFirst);
    });
  }

  /// Every name the channels use for one of the two teams.
  Iterable<_Team> _namesOf(_Team team) => listings
      .expand((listing) => listing.teams)
      .where((other) => other.isSameAs(team));

  /// The two teams, the visitors first if any channel says who that is.
  List<_Team> get _teams {
    final listing =
        listings.firstWhereOrNull((listing) => listing.event.isHomeKnown) ??
            listings.first;
    return listing.teams;
  }

  bool get _isHomeKnown =>
      listings.any((listing) => listing.event.isHomeKnown);

  SportEvent toEvent(
    Iterable<_Broadcast> broadcasts,
    int Function(String id) count,
  ) {
    final teams = _teams;
    final names = [for (final team in teams) _displayName(team)];
    final shortNames = [
      for (final (i, team) in teams.indexed) team.pro?.nickname ?? names[i],
    ];
    final title = teams.isEmpty
        ? listings.first.event.title
        : shortNames.join(_isHomeKnown ? ' at ' : ' vs ');

    final start = this.start;
    var end = start.add(_lengthOf(league));
    for (final listing in listings) {
      final listed = listing.event.end;
      if (listed != null && listed.isAfter(end)) end = listed;
    }
    for (final broadcast in broadcasts) {
      final ends = broadcast.program.endTime;
      if (ends.isAfter(end)) end = ends;
    }

    // Without the time of day, which may be corrected while the list is open.
    final day = EventZone.eastern.clockAt(start);
    final key = [
      league.name,
      if (names.isEmpty) foldText(title) else ...names.map(foldText).sorted(),
      '${day.month}-${day.day}',
    ].join('|');
    final repeats = count(key);

    return SportEvent(
      id: repeats == 1 ? key : '$key|$repeats',
      league: league,
      teams: names,
      title: title,
      start: start.toLocal(),
      end: end.toLocal(),
      feeds: _feeds(broadcasts),
    );
  }

  /// The full name for teams we know, or the longest one that is not cut short.
  String _displayName(_Team team) {
    if (team.pro case final pro?) return pro.fullName;
    final names = [for (final other in _namesOf(team)) other.written];
    final longest = names.fold(
        team.written, (best, name) => name.length > best.length ? name : best);
    return longest.replaceFirst(RegExp(r' A?FC$'), '');
  }

  List<EventFeed> _feeds(Iterable<_Broadcast> broadcasts) {
    final seen = <int>{};
    final networks = [
      for (final broadcast in broadcasts)
        for (final channel in broadcast.channels)
          if (seen.add(channel.id)) channel,
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final feeds = [
      for (final channel in networks)
        EventFeed(
          channel: channel,
          label: channelLabel(channel.name),
          isNetwork: true,
        ),
    ];

    final own = [
      for (final listing in listings)
        if (seen.add(listing.channel.id)) (listing, _broadcaster(listing)),
    ];
    final labels = <String, int>{};
    for (final (_, name) in own) {
      if (name != null) labels[name] = (labels[name] ?? 0) + 1;
    }
    final used = <String, int>{};
    for (final (listing, name) in own) {
      final slot = listing.event.slot;
      final fallback = slot.isEmpty ? channelLabel(listing.channel.name) : slot;
      var label = name == null
          ? fallback
          : labels[name]! > 1 && slot.isNotEmpty
              ? '$name ($slot)'
              : name;
      final repeats = used[label] = (used[label] ?? 0) + 1;
      if (repeats > 1) label = '$label #$repeats';
      feeds.add(EventFeed(channel: listing.channel, label: label));
    }
    return feeds;
  }

  /// Whose broadcast it is: the home team's, the visitors', or nobody's.
  String? _broadcaster(_Listing listing) {
    final feed = listing.event.feed;
    if (feed == null) return null;
    final isHome = foldText(feed) == 'home';
    if (!isHome && foldText(feed) != 'away') {
      return foldText(feed) == 'national' ? null : feed;
    }
    if (listing.teams.isEmpty || !listing.event.isHomeKnown) return null;
    final team = isHome ? listing.teams.last : listing.teams.first;
    return team.pro?.nickname ?? _displayName(team);
  }
}

/// A program of the TV guide, and the channels that show it.
class _Broadcast {
  _Broadcast(this.program, this.channels);

  final EpgProgram program;
  final List<Channel> channels;

  late final String _text =
      ' ${foldText('${program.title} ${program.description ?? ''}')} ';

  bool shows(_Group group) {
    final start = group.start;
    final isAtThatTime =
        program.startTime.difference(start).abs() <= const Duration(hours: 1) ||
            program.startTime.isBefore(start) &&
                program.endTime.difference(start) >= const Duration(minutes: 90);
    if (!isAtThatTime) return false;
    final teams = group._teams;
    return teams.isNotEmpty && teams.every((team) => _mentions(group, team));
  }

  bool _mentions(_Group group, _Team team) {
    if (team.pro case final pro?) {
      return _text.contains(' ${foldText(pro.nickname)} ');
    }
    return group._namesOf(team).any((other) {
      final name = other.words.join(' ');
      return name.length >= 3 && _text.contains(' $name ');
    });
  }
}

/// The name of a channel without the country and picture quality some lists put
/// in front: "US: ESPN" is "ESPN", "UKFHD | Sky Sports F1" is "Sky Sports F1".
String channelLabel(String name) {
  final label = name
      .replaceFirst(_labelPrefix, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return label.isEmpty ? name.trim() : label;
}

final _labelPrefix = RegExp(
  r'^\s*((\((USA?|UK|CA|NZ|S)\)|(USA?|UK|CA|NZ)?(FHD|UHD|HD|4K)|USA?|UK|CA|NZ)'
  r'\s*(:|\||\s)\s*)+',
  caseSensitive: false,
);
