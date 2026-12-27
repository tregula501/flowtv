import 'package:collection/collection.dart';

import '../../core/utils/logger.dart';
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

/// The same if there is no doubt about the teams. They do not play twice in this
/// time, not even on a day with two games.
const _sameStartForSure = Duration(hours: 2);

/// Until this hour, the night belongs to the day before.
const _nightEnds = 4;

/// Roughly how long an event takes, on the long side: a game that is still
/// running must not disappear from the screen.
Duration _lengthOf(League league) => switch (league) {
      League.nfl => const Duration(hours: 3, minutes: 45),
      League.ncaaf => const Duration(hours: 4),
      League.nba || League.nhl => const Duration(hours: 3),
      League.ncaab || League.wnba => const Duration(hours: 2, minutes: 45),
      League.mlb => const Duration(hours: 3, minutes: 45),
      // With extra time and penalties.
      League.soccer => const Duration(hours: 3),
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
  final earliest = now.subtract(const Duration(hours: 12));
  final latest = now.add(const Duration(hours: 48));
  bool isInTime(DateTime start) =>
      start.isAfter(earliest) && start.isBefore(latest);
  // Games of other days are not shown, but they explain names without a date.
  bool isAround(DateTime start) =>
      start.isAfter(now.subtract(const Duration(days: 3))) &&
      start.isBefore(now.add(const Duration(days: 7)));

  final groups = _Groups();
  final undated = <_Listing>[];
  final networks = <String, List<Channel>>{};
  for (final channel in channels) {
    if (channel.isVod) continue;
    ListedEvent? event;
    try {
      event = read != null
          ? read(channel)
          : parseEventName(channel.name, group: channel.group, now: now);
    } catch (e) {
      // One odd name must not cost the whole list.
      AppLogger.warning('Could not read the name of channel ${channel.id}: $e');
    }
    if (event == null) {
      final guideId = channel.epgId ?? '';
      if (guideId.isNotEmpty && !isIdleSlot(channel.name, guideId: guideId)) {
        networks.putIfAbsent(guideId, () => []).add(channel);
      }
      continue;
    }
    final listing = _Listing(channel, event);
    if (event.start case final start?) {
      if (isAround(start)) groups.add(listing, start);
    } else if (event.clock != null) {
      undated.add(listing);
    }
  }

  // Second, when all dated games are known: "1pm Browns at Ravens" may be about
  // any day, but another channel often says which.
  final day = listDayAt(listedAt ?? now);
  for (final listing in undated) {
    final clock = listing.event.clock!;
    final minutes = clock < _nightEnds * 60 ? clock + 24 * 60 : clock;
    final start = EventZone.eastern
        .at(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);
    if (groups.addAtThatTime(listing, start)) continue;
    if (_isOneDayList(listing.event.league, day) && isAround(start)) {
      groups.add(listing, start);
    }
  }

  final found = groups.all
      .where((group) => isInTime(group.start))
      .sorted((a, b) => a.start.compareTo(b.start));
  _findBroadcasts(found, [
    for (final program in programs)
      if (program.endTime.isAfter(earliest) && program.startTime.isBefore(latest))
        if (networks[program.channelId] case final channels?)
          _Broadcast(program, channels),
  ]);

  // In the order of time, so that the second game of a day stays the second.
  final ids = <String, int>{};
  return [
    for (final group in found)
      group.toEvent((id) => ids[id] = (ids[id] ?? 0) + 1),
  ]..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      final byLeague = a.league.index.compareTo(b.league.index);
      return byLeague != 0 ? byLeague : a.title.compareTo(b.title);
    });
}

/// The date in New York that a list from [moment] is about. At night it still
/// has the games of the evening before.
DateTime listDayAt(DateTime moment) {
  final clock =
      EventZone.eastern.clockAt(moment).subtract(const Duration(hours: _nightEnds));
  return DateTime.utc(clock.year, clock.month, clock.day);
}

/// The channels whose name mentions an event that is over at [now], by id. The
/// provider leaves it there until there is another one.
Set<int> finishedChannels(List<Channel> channels, DateTime now) {
  bool isOver(Channel channel) {
    final ListedEvent? event;
    try {
      event = parseEventName(channel.name, group: channel.group, now: now);
    } catch (_) {
      return false; // reported by buildEvents
    }
    final start = event?.start;
    if (event == null || start == null) return false;
    return !(event.end ?? start.add(_lengthOf(event.league))).isAfter(now);
  }

  return {
    for (final channel in channels)
      if (!channel.isVod && isOver(channel)) channel.id,
  };
}

/// Sort [events] into what is on at [now], what is still to come tonight, and
/// tomorrow.
TodaySchedule scheduleAt(List<SportEvent> events, DateTime now) {
  final nightEnds = DateTime(now.year, now.month,
      now.day + (now.hour < _nightEnds ? 0 : 1), _nightEnds);
  final tomorrowEnds = DateTime(
      nightEnds.year, nightEnds.month, nightEnds.day + 1, _nightEnds);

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

/// Whether a list of games without dates is about one day. The first four play
/// almost daily. The NFL plays on Sunday, and its lists name any other day.
bool _isOneDayList(League league, DateTime day) => switch (league) {
      League.nba || League.wnba || League.nhl || League.mlb => true,
      League.nfl => day.weekday == DateTime.sunday,
      _ => false,
    };

/// One channel and what its name says.
class _Listing {
  _Listing(this.channel, this.event)
      : teams = [for (final team in event.teams) _Team(team)];

  final Channel channel;
  final ListedEvent event;
  final List<_Team> teams;

  late final String title = foldText(event.title)
      // The Spanish broadcast of the same fights.
      .replaceAll('preliminares', 'prelims');
}

/// A team under the name one channel gives it.
class _Team {
  _Team(this.written);

  final String written;

  /// What it means depends on the league, which another channel may know better.
  final _meanings = <League, _Meaning>{};

  _Meaning meaningIn(League league) =>
      _meanings[league] ??= _Meaning(league, written);

  Likeness likenessTo(_Team other, League league) {
    final mine = meaningIn(league);
    final its = other.meaningIn(league);
    if (mine.pro != null && its.pro != null) {
      return mine.pro == its.pro ? Likeness.same : Likeness.different;
    }
    // Quick, and enough for nearly all: the words of one name are all in the
    // other one, so their first letters are too.
    if (mine.initials & ~its.initials != 0 &&
        its.initials & ~mine.initials != 0) {
      return Likeness.different;
    }
    return compareTeams(league, mine.words, its.words);
  }
}

class _Meaning {
  _Meaning(League league, String name) : pro = findProTeam(league, name) {
    words = teamWords(league, pro?.fullName ?? name);
    for (final word in words) {
      initials |= 1 << (word.codeUnitAt(0) & 31);
    }
  }

  final ProTeam? pro;
  late final List<String> words;

  /// One bit for the first letter of each word.
  int initials = 0;
}

/// How well a listing fits a group, and whether it names the teams the other way
/// round.
typedef _Match = ({int score, bool isSwapped});

/// Both teams are [Likeness.same], or the title of the show is.
const _fullScore = 4;

/// The events found so far.
class _Groups {
  final all = <_Group>[];

  /// By the hour of the first start time.
  final _byHour = <int, List<_Group>>{};

  static int _hourOf(DateTime time) =>
      time.millisecondsSinceEpoch ~/ Duration.millisecondsPerHour;

  /// Add a listing to the event it is about, or as a new one.
  void add(_Listing listing, DateTime start) {
    final hour = _hourOf(start);
    // The start of a group can move away from its first one, but not further
    // than the longest distance.
    final span = 2 * _sameStartForSure.inHours;
    final nearby = [
      for (var i = hour - span; i <= hour + span; i++) ...?_byHour[i],
    ];
    final best = _bestOf(nearby, listing, start, (group, match) {
      final limit =
          match.score == _fullScore ? _sameStartForSure : _sameStart;
      return group.start.difference(start).abs() <= limit;
    });
    if (best != null) {
      best.group.add(listing, best.match, start);
      return;
    }
    final group = _Group(listing, start);
    all.add(group);
    _byHour.putIfAbsent(hour, () => []).add(group);
  }

  /// Add a listing to an event at the same time of any day, preferably on that
  /// of [start]. Returns whether there is one.
  bool addAtThatTime(_Listing listing, DateTime start) {
    const day = Duration.minutesPerDay;
    final best = _bestOf(all, listing, start, (group, _) {
      final apart = group.start.difference(start).inMinutes % day;
      return apart <= _sameStart.inMinutes || day - apart <= _sameStart.inMinutes;
    });
    // The time of that event is known better.
    best?.group.add(listing, best.match, null);
    return best != null;
  }

  static ({_Group group, _Match match})? _bestOf(
    List<_Group> groups,
    _Listing listing,
    DateTime start,
    bool Function(_Group group, _Match match) isPossible,
  ) {
    ({_Group group, _Match match})? best;
    for (final group in groups) {
      final match = group.match(listing);
      if (match == null || !isPossible(group, match)) continue;
      final isBetter = best == null ||
          match.score > best.match.score ||
          match.score == best.match.score &&
              group.start.difference(start).abs() <
                  best.group.start.difference(start).abs();
      if (isBetter) best = (group: group, match: match);
    }
    return best;
  }
}

/// All channels that list the same event.
class _Group {
  _Group(_Listing first, this.start)
      : league = first.event.league,
        isWomens = first.event.isWomens {
    add(first, (score: _fullScore, isSwapped: false), start);
  }

  final listings = <_Listing>[];
  final broadcasts = <_Broadcast>[];

  League league;
  bool isWomens;

  /// What most channels say. If they disagree, the latest: a broadcast starts
  /// before the game, never after it.
  DateTime start;
  final _votes = <DateTime, int>{};

  /// The names of the two teams, in the order of the first listing. Each pair
  /// once, however many channels use it.
  final _names = <(_Team, _Team)>[];
  final _knownNames = <(String, String)>{};

  /// The first listing that says who plays at home, and in which order.
  bool? _isHomeFirst;

  bool get _isGame => _names.isNotEmpty;

  _Match? match(_Listing listing) {
    final its = listing.event.league;
    if (its != league && its != League.other && league != League.other) {
      return null;
    }
    // The women and the men of two colleges can play at the same time. A
    // channel that does not even name the league may show either.
    if (listing.event.isWomens != isWomens &&
        (isWomens ? its : league) != League.other) {
      return null;
    }
    if (!_isGame || listing.teams.isEmpty) {
      final isSame = !_isGame &&
          listing.teams.isEmpty &&
          listings.first.title == listing.title;
      return isSame ? (score: _fullScore, isSwapped: false) : null;
    }
    // One of them may know more about it.
    final common = league == League.other ? its : league;
    final [first, second] = listing.teams;
    _Match? best;
    void consider(_Team a, _Team b, {required bool isSwapped}) {
      final likeness = a.likenessTo(first, common);
      if (likeness == Likeness.different) return;
      final other = b.likenessTo(second, common);
      if (other == Likeness.different) return;
      final score = likeness.index + other.index;
      if (best == null || score > best!.score) {
        best = (score: score, isSwapped: isSwapped);
      }
    }

    for (final (a, b) in _names) {
      consider(a, b, isSwapped: false);
      consider(b, a, isSwapped: true);
    }
    return best;
  }

  void add(_Listing listing, _Match match, DateTime? start) {
    listings.add(listing);
    if (league == League.other) league = listing.event.league;
    if (listing.event.isWomens) isWomens = true;
    if (listing.teams case [final first, final second]) {
      final names = match.isSwapped ? (second, first) : (first, second);
      if (_knownNames.add((names.$1.written, names.$2.written))) {
        _names.add(names);
      }
      if (listing.event.isHomeKnown) _isHomeFirst ??= match.isSwapped;
    }
    if (start == null) return;
    final count = _votes[start] = (_votes[start] ?? 0) + 1;
    final most = _votes[this.start] ?? 0;
    if (count > most || count == most && start.isAfter(this.start)) {
      this.start = start;
    }
  }

  /// Every name the channels use for one of the teams.
  Iterable<_Team> _namesOf(int side) =>
      _names.map((names) => side == 0 ? names.$1 : names.$2);

  /// The names under which the guide may mention a team, as words.
  Set<String> phrasesFor(int side) {
    final phrases = <String>{};
    for (final team in _namesOf(side)) {
      final meaning = team.meaningIn(league);
      if (meaning.pro case final pro?) {
        return {comparableWords(pro.nickname).join(' ')};
      }
      phrases
        ..add(meaning.words.join(' '))
        ..add(comparableWords(team.written).join(' '));
    }
    return phrases..removeWhere((phrase) => phrase.length < 3);
  }

  SportEvent toEvent(int Function(String id) count) {
    // The visitors first, if any channel says who that is.
    final sides = _isHomeFirst ?? false ? const [1, 0] : const [0, 1];
    final names = [if (_isGame) for (final side in sides) _fullName(side)];
    final title = _isGame
        ? sides.map(_shortName).join(_isHomeFirst != null ? ' at ' : ' vs ')
        : listings.first.event.title;

    final usualEnd = start.add(_lengthOf(league));
    var end = usualEnd;
    for (final listing in listings) {
      final listed = listing.event.end;
      if (listed != null && listed.isAfter(end)) end = listed;
    }
    // Some guides have one entry for a whole afternoon of games.
    final latestEnd = usualEnd.add(const Duration(minutes: 90));
    for (final broadcast in broadcasts) {
      final ends = broadcast.program.endTime;
      if (ends.isAfter(end) && !ends.isAfter(latestEnd)) end = ends;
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
      feeds: _feeds(),
    );
  }

  ProTeam? _proTeam(int side) =>
      _namesOf(side).map((team) => team.meaningIn(league).pro).nonNulls.firstOrNull;

  /// The full name for teams we know, or the longest one the channels use.
  String _fullName(int side) {
    if (_proTeam(side) case final pro?) return pro.fullName;
    final longest = _namesOf(side)
        .map((team) => team.written)
        .reduce((best, name) => name.length > best.length ? name : best);
    final name = longest.replaceFirst(_clubEnding, '');
    return isWomens && !isAboutWomen(name) ? '$name Women' : name;
  }

  static final _clubEnding = RegExp(r' A?FC$');

  String _shortName(int side) => _proTeam(side)?.nickname ?? _fullName(side);

  List<EventFeed> _feeds() {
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
      final fallback = slot.isNotEmpty
          ? slot
          : channelLabel(listing.channel.group ?? listing.event.title);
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
    return team.meaningIn(league).pro?.nickname ??
        team.written.replaceFirst(_clubEnding, '');
  }
}

/// A program of the TV guide, and the channels that show it.
class _Broadcast {
  _Broadcast(this.program, this.channels);

  final EpgProgram program;
  final List<Channel> channels;

  /// Whether the game in [group] could be what is on.
  bool fits(_Group group) {
    final start = group.start;
    final isAtThatTime =
        program.startTime.difference(start).abs() <= const Duration(hours: 1)
            ? program.endTime.difference(start) >= const Duration(minutes: 45)
            : program.startTime.isBefore(start) &&
                program.endTime.difference(start) >=
                    const Duration(minutes: 90);
    if (!isAtThatTime || _isRecorded) return false;
    // The Jets and the Panthers meet in the NFL and in the NHL.
    return _league == null ||
        _league == League.other ||
        group.league == League.other ||
        group.league == _league;
  }

  late final bool isWomens =
      isAboutWomen('${program.title} ${program.description ?? ''}');
  late final League? _league = leagueNamedIn(program.title);
  late final bool _isRecorded = _recorded.hasMatch(program.title);

  static final _recorded = RegExp(
    r'\b(highlights|hlts|replay|rewind|greatest|preview|re-?air)\b',
    caseSensitive: false,
  );
}

/// The words by which the guide may mention one of the teams of a game.
typedef _Name = ({_Group group, int side, List<String> words});

/// Find out which of [broadcasts] show the games in [groups].
void _findBroadcasts(List<_Group> groups, List<_Broadcast> broadcasts) {
  // By the first word of a name. There can be a hundred thousand programs, so
  // each one must only be compared with the games it may be about.
  final byWord = <String, List<_Name>>{};
  for (final group in groups) {
    if (!group._isGame) continue;
    for (final side in const [0, 1]) {
      for (final phrase in group.phrasesFor(side)) {
        final words = phrase.split(' ');
        byWord
            .putIfAbsent(words.first, () => [])
            .add((group: group, side: side, words: words));
      }
    }
  }
  if (byWord.isEmpty) return;

  for (final broadcast in broadcasts) {
    final program = broadcast.program;
    final text =
        comparableWords('${program.title} ${program.description ?? ''}');
    // The sides of each game that are mentioned.
    final mentioned = <_Group, Set<int>>{};
    for (var i = 0; i < text.length; i++) {
      for (final name in byWord[text[i]] ?? const <_Name>[]) {
        if (_isMentionedAt(i, text, name) && broadcast.fits(name.group)) {
          mentioned.putIfAbsent(name.group, () => {}).add(name.side);
        }
      }
    }
    final games = [
      for (final MapEntry(key: group, value: sides) in mentioned.entries)
        if (sides.length == 2) group,
    ];
    // If there is one of the women and one of the men, only the right one.
    final exact = games.where((game) => game.isWomens == broadcast.isWomens);
    for (final game in exact.isEmpty ? games : exact) {
      game.broadcasts.add(broadcast);
    }
  }
}

/// Whether [text] has the team called [name] at position [at], and not one
/// whose name only contains it.
bool _isMentionedAt(int at, List<String> text, _Name name) {
  final end = at + name.words.length;
  if (end > text.length) return false;
  for (var i = 1; i < name.words.length; i++) {
    if (text[at + i] != name.words[i]) return false;
  }
  return !isPartOfOther(
    name.group.league,
    before: at == 0 ? null : text[at - 1],
    after: end == text.length ? null : text[end],
  );
}

/// The name of a channel without the country and picture quality some lists put
/// in front: "US: Sport 1" is "Sport 1", "UKFHD | Sky Sports" is "Sky Sports".
String channelLabel(String name) {
  final plain = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  final label = plain.replaceFirst(_labelPrefix, '');
  return label.isEmpty ? plain : label;
}

final _labelPrefix = RegExp(
  r'^(?:(?:\((?:USA?|UK|CA|NZ|S)\)|(?:USA?|UK|CA|NZ)?(?:FHD|UHD|HD|4K)'
  // A channel of its own.
  r'|USA?(?! Network\b)|UK|CA|NZ)'
  r' ?[:| ] ?){1,4}',
  caseSensitive: false,
);
