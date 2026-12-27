import '../../core/utils/time_zones.dart';
import '../entities/sport_event.dart';
import 'team_names.dart';

/// What the name of a channel says about the event it shows.
class ListedEvent {
  const ListedEvent({
    required this.league,
    required this.title,
    this.teams = const [],
    this.isHomeKnown = false,
    this.start,
    this.end,
    this.clock,
    this.slot = '',
    this.feed,
  });

  final League league;

  /// The name of the show. For games, the teams as they were written.
  final String title;

  /// Both teams as they were written, or empty.
  final List<String> teams;

  /// Whether the second team is known to be the one that plays at home.
  final bool isHomeKnown;

  /// In UTC. Null if the name has a time, but no date.
  final DateTime? start;

  /// Only a few names have it.
  final DateTime? end;

  /// The start time as minutes since midnight, US Eastern, if there is no date.
  final int? clock;

  /// The name the channel has every day: "NBA 01".
  final String slot;

  /// Whose broadcast it is: "Wizards", "Home", "Away", "National".
  final String? feed;
}

/// Names of channels that show nothing right now.
final _idle = RegExp(
  r'\bno (scheduled |live )?(events?|match(es)?|games?|court)\b'
  r'|\bno (event|match|game) scheduled\b|\bevents? tba\b|\boffline\b'
  r'|\breplay available\b|\b24/7\b'
  // Parked in the far future: "(2098 12 31 08:00:02)".
  r'|\(20[3-9]\d \d\d \d\d ',
  caseSensitive: false,
);

/// Whether [name] is that of a channel that is only used for single events, but
/// has none at the moment: "NFL 17: No Event Scheduled", "MLB 02 :".
bool isIdleSlot(String name) =>
    _idle.hasMatch(name) || _bareSlot.hasMatch(name.replaceAll(_symbols, ''));

final _bareSlot = RegExp(r'^:?\s*[\w+ ()-]{1,24}?\s*\d{1,3}\s*[:|]?\s*$');
final _symbols = RegExp(r'[ⓧ✖✕]');

/// Read the event out of the [name] of a channel. Returns null if it names no
/// event, or one without a time.
///
/// Every provider, and every source a provider copies from, has a format of its
/// own. [now] is needed because most of them leave out the year.
ListedEvent? parseEventName(
  String name, {
  String? group,
  required DateTime now,
}) {
  if (_idle.hasMatch(name)) return null;

  var text = name.replaceAll(_symbols, '').replaceAll(_spaces, ' ').trim();

  // Take the time out first. What is left is easier to read.
  final time = _findTime(text, now);
  if (time == null) return null;
  text = text.replaceRange(time.from, time.to, ' ');

  String? feed;
  text = text.replaceFirstMapped(_feedInBrackets, (match) {
    feed = match[1]!.trim();
    return ' ';
  }).replaceFirstMapped(_feedInBars, (match) {
    feed = match[1]!.trim();
    return ' | ';
  });

  // Where the channel belongs, in front or behind.
  var slot = '';
  text = text.replaceFirstMapped(_slotBehind, (match) {
    slot = match[1]!;
    return ' ';
  });
  var kind = '';
  text = text.replaceFirstMapped(_slotInFront, (match) {
    kind = match[1]!;
    // "Highlight Show: Canadian Open" is all title.
    final isSlot = kind.contains(_digit) ||
        kind.length <= 6 ||
        _leagueOf(kind) != null;
    if (!isSlot) return match[0]!;
    if (slot.isEmpty) slot = kind;
    return ' ';
  });
  slot = slot.replaceAll(_slotNoise, ' ').replaceAll(_spaces, ' ').trim();

  final parts = [
    for (final part in text.split(_separators))
      if (_trim(part) case final String part when part.isNotEmpty) part,
  ];
  if (parts.isEmpty) return null;

  var league = _leagueOf('$kind $slot') ??
      _leagueOf(parts.length > 1 ? parts.first : '') ??
      _leagueOf(group ?? '');

  // The part that says who plays.
  List<String> teams = const [];
  var isHomeKnown = false;
  for (final part in parts.reversed) {
    final match = _versus.firstMatch(part) ??
        (_hasHomeTeams(league) ? _at.firstMatch(part) : null);
    if (match == null) continue;
    final first = _team(part.substring(0, match.start));
    final second = _team(part.substring(match.end));
    if (first.isEmpty || second.isEmpty) continue;
    teams = [first, second];
    isHomeKnown = match[1] == '@' || match[1]!.toLowerCase() == 'at';
    break;
  }

  if (teams.isEmpty) {
    league ??= _leaguePatterns[League.fights]!.hasMatch(parts.join(' '))
        ? League.fights
        : League.other;
  } else {
    league ??= isSoccerClub(teams.first) || isSoccerClub(teams.last)
        ? League.soccer
        : League.other;
  }

  final title = teams.isEmpty
      ? _tidyCase(parts.join(', '))
      : '${teams.first} vs ${teams.last}';
  if (teams.isEmpty && title.length < 3) return null;

  DateTime? start = time.utc;
  int? clock;
  if (start == null) {
    final zone = time.zone ?? _defaultZone(league, time.style);
    if (time.day case final day?) {
      start = _nearestYear(now, day.year, (year) {
        return zone.at(year, day.month, day.day, time.hour, time.minute);
      });
    } else if (teams.isNotEmpty &&
        _hasHomeTeams(league) &&
        zone == EventZone.eastern) {
      clock = time.hour * 60 + time.minute;
    } else {
      return null; // could be any day, in any zone
    }
  }

  return ListedEvent(
    league: league,
    title: title,
    teams: teams,
    isHomeKnown: isHomeKnown,
    start: start,
    end: time.end,
    clock: clock,
    slot: slot,
    feed: feed,
  );
}

final _spaces = RegExp(r'\s+');
final _separators = RegExp(r'\s*[|•]\s*');
final _versus = RegExp(r'\s(vs?\.?|@|x)\s', caseSensitive: false);
final _at = RegExp(r'\s(at)\s', caseSensitive: false);
final _feedInBrackets =
    RegExp(r'\[([^\]]+?) (?:Feed|Stream|Broadcast)\]', caseSensitive: false);
final _feedInBars = RegExp(r'\|\s*(Home|Away|National) (?:Stream|Feed)\s*(?:\||$)',
    caseSensitive: false);

/// ":NBA  01" at the end.
final _slotBehind = RegExp(r'\s:(?=\S)([A-Za-z][\w+ ]*?\s*\d{1,3})\s*$');

/// "NBA 01:", "NFL | 13", "Football Event 05:", "US (UFC 03) |", "NCAAM:".
final _slotInFront = RegExp(
  r'^((?:USA?\s*\|?\s*)?\(?[A-Za-z][\w+ ]{0,24}?\)?(?:\s*\|)?\s*(?:\d{1,3}|4k)?\)?)\s*(?:[:|]|(?<=\|\s*(?:\d{1,3}|4k))\s)\s*',
  caseSensitive: false,
);
final _slotNoise = RegExp(r'[|()]');
final _digit = RegExp(r'\d');

String _trim(String part) => part
    .replaceAll(_spaces, ' ')
    .replaceAll(RegExp(r'^[\s:@,;()\-–]+|[\s:@,;(\-–]+$'), '')
    .replaceFirst(RegExp(r'^(SNF|MNF|TNF)\s+'), '');

/// A team as written, without what does not belong to its name.
String _team(String text) {
  var team = text;
  // "Italy, Serie B: Modena FC", but not "St: Louis".
  final colon = team.lastIndexOf(': ');
  if (colon != -1) team = team.substring(colon + 2);
  team = team
      .replaceAll(RegExp(r'\([^)]*\)?|\[[^\]]*\]?'), ' ')
      .replaceFirst(RegExp(r'^\s*(#|No\. ?)\d{1,2}\s+'), '')
      .replaceAll(_spaces, ' ');
  return _tidyCase(_trim(team));
}

// ---------------------------------------------------------------------------
// League
// ---------------------------------------------------------------------------

/// Whether "Bears at Packers" is how this league writes a game. Elsewhere "at"
/// is just a word.
bool _hasHomeTeams(League? league) => switch (league) {
      null || League.soccer || League.fights || League.other => false,
      _ => true,
    };

/// From the most specific to the least: WNBA contains NBA.
final _leaguePatterns = {
  League.wnba: RegExp(r'\bWNBA\b', caseSensitive: false),
  League.ncaaf: RegExp(r'\b(NCAAF|CFB|College Football)\b', caseSensitive: false),
  League.ncaab: RegExp(
      r'\b(NCAA[BMW]|NCAA Basketball|CBB|College Basketball)\b',
      caseSensitive: false),
  League.nfl: RegExp(r'\bNFL\b', caseSensitive: false),
  League.nba: RegExp(r'\bNBA(LP)?\b', caseSensitive: false),
  League.nhl: RegExp(r'\bNHL\b', caseSensitive: false),
  League.mlb: RegExp(r'\b(MLB|MiLB)\b', caseSensitive: false),
  League.fights: RegExp(
      r'\b(UFC|MMA|PFL|Boxing|WWE|AEW|Fight(s|ing)?|Bellator|PPV\s?\d+)\b',
      caseSensitive: false),
  League.soccer: RegExp(
      r'\b(EPL|EFL|SPFL|MLS|NWSL|UEFA|FIFA|Football|Soccer|Premier League'
      r'|Premiership|LaLiga|La Liga|Liga|LigaMX|Serie [AB]|Ligue ?\d?'
      r'|Bundesliga|Eredivisie|Champions League|Europa League|FA Cup|Copa'
      r'|Libertadores|Sudamericana|Scottish Prem)\b',
      caseSensitive: false),
};

League? _leagueOf(String text) {
  for (final MapEntry(key: league, value: pattern) in _leaguePatterns.entries) {
    if (pattern.hasMatch(text)) return league;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Time
// ---------------------------------------------------------------------------

/// How a time was written, for guessing the zone if it is not named.
enum _Style { american, european }

class _FoundTime {
  _FoundTime(
    this.from,
    this.to, {
    this.hour = 0,
    this.minute = 0,
    this.day,
    this.zone,
    this.style = _Style.american,
    this.utc,
    this.end,
  });

  /// Where it stands in the name.
  final int from;
  final int to;

  final int hour;
  final int minute;
  final ({int? year, int month, int day})? day;
  final EventZone? zone;
  final _Style style;

  /// Known without looking any further.
  final DateTime? utc;
  final DateTime? end;
}

const _months = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
  'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];
const _month =
    '(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*';
const _zone = r'(?:\s*(E[SD]?T|C[SD]?T|M[SD]?T|P[SD]?T|GMT|UTC|UK|BST|CES?T)\b)?';
const _weekday = r'(?:(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*,?\s+)?';

RegExp _time(String pattern) => RegExp(pattern, caseSensitive: false);

/// "start:2026 12 19 10:55:00 stop:2026 12 19 16:00:00" and
/// "(2026 12 30 10:30:00)". These are in UTC.
final _stamp = _time(r'\(?(?:start:\s*)?(\d{4})[ -](\d\d)[ -](\d\d) '
    r'(\d\d):(\d\d)(?::\d\d)?'
    r'(?:\s*stop:\s*(\d{4})[ -](\d\d)[ -](\d\d) (\d\d):(\d\d)(?::\d\d)?)?\)?');

/// "(12.26 1:00PM ET)"
final _dotted = _time(
    '\\(?\\b(\\d{1,2})\\.(\\d{1,2}) (\\d{1,2}):(\\d\\d) ?([ap])m$_zone\\)?');

/// "12/26 4:30pm", "12/26 8pm"
final _slashed = _time(
    '\\b(\\d{1,2})/(\\d{1,2}) (\\d{1,2})(?::(\\d\\d))? ?([ap])m$_zone');

/// "DEC 26, 2:00 PM ET", "Sun Apr 28th 10:30PM", "Dec 27 00:00"
final _monthFirst = _time('$_weekday\\b$_month (\\d{1,2})(?:st|nd|rd|th)?,? '
    '(\\d{1,2}):(\\d\\d)(?: ?([ap])m)?$_zone');

/// "Sat 26th Dec 6:00PM ET", "Sunday, 27 December 2026 19:00"
final _dayFirst = _time('$_weekday\\b(\\d{1,2})(?:st|nd|rd|th)? $_month,? '
    '(?:(\\d{4}),? )?(\\d{1,2}):(\\d\\d)(?: ?([ap])m)?$_zone');

/// "| 6 PM ET | 5.27"
final _dateBehind = _time(
    '\\b(\\d{1,2})(?:[.:](\\d\\d))? ?([ap])m$_zone\\s*\\|\\s*(\\d{1,2})\\.(\\d{1,2})\\s*\$');

/// "8:00 PM", "1pm", "7PM"
final _timeOnly =
    _time('\\b(\\d{1,2})(?:[.:](\\d\\d))? ?([ap])m\\b$_zone');

_FoundTime? _findTime(String text, DateTime now) {
  if (_stamp.firstMatch(text) case final m?) {
    final year = int.parse(m[1]!);
    // Slots without an event are parked in the far future.
    if ((year - now.year).abs() > 1) return null;
    DateTime utc(int i) => DateTime.utc(int.parse(m[i]!), int.parse(m[i + 1]!),
        int.parse(m[i + 2]!), int.parse(m[i + 3]!), int.parse(m[i + 4]!));
    return _FoundTime(m.start, m.end,
        utc: utc(1), end: m[6] == null ? null : utc(6));
  }

  for (final pattern in [_dotted, _slashed]) {
    if (pattern.firstMatch(text) case final m?) {
      return _found(m,
          month: int.parse(m[1]!),
          day: int.parse(m[2]!),
          hour: m[3]!,
          minute: m[4],
          half: m[5],
          zone: m[6]);
    }
  }
  if (_monthFirst.firstMatch(text) case final m?) {
    return _found(m,
        month: _monthNumber(m[1]!),
        day: int.parse(m[2]!),
        hour: m[3]!,
        minute: m[4],
        half: m[5],
        zone: m[6]);
  }
  if (_dayFirst.firstMatch(text) case final m?) {
    return _found(m,
        year: m[3] == null ? null : int.parse(m[3]!),
        month: _monthNumber(m[2]!),
        day: int.parse(m[1]!),
        hour: m[4]!,
        minute: m[5],
        half: m[6],
        zone: m[7],
        style: _Style.european);
  }
  if (_dateBehind.firstMatch(text) case final m?) {
    return _found(m,
        month: int.parse(m[5]!),
        day: int.parse(m[6]!),
        hour: m[1]!,
        minute: m[2],
        half: m[3],
        zone: m[4]);
  }
  if (_timeOnly.firstMatch(text) case final m?) {
    return _found(m, hour: m[1]!, minute: m[2], half: m[3], zone: m[4]);
  }
  return null;
}

int _monthNumber(String name) =>
    _months.indexOf(name.substring(0, 3).toLowerCase()) + 1;

_FoundTime? _found(
  RegExpMatch match, {
  int? year,
  int? month,
  int? day,
  required String hour,
  String? minute,
  String? half,
  String? zone,
  _Style style = _Style.american,
}) {
  var hours = int.parse(hour);
  final minutes = int.parse(minute ?? '0');
  // Some write "20:00 pm".
  if (half != null && hours <= 12) {
    hours = hours % 12 + (half.toLowerCase() == 'p' ? 12 : 0);
  }
  if (hours > 23 || minutes > 59) return null;
  if (month != null && (month < 1 || month > 12)) return null;
  if (day != null && (day < 1 || day > 31)) return null;
  return _FoundTime(
    match.start,
    match.end,
    hour: hours,
    minute: minutes,
    day: month == null || day == null
        ? null
        : (year: year, month: month, day: day),
    zone: EventZone.fromName(zone),
    style: style,
  );
}

/// The zone of a time that does not name one.
///
/// American lists are in Eastern time, whatever they show. Lists that put the
/// day before the month are British.
EventZone _defaultZone(League league, _Style style) {
  if (_hasHomeTeams(league)) return EventZone.eastern;
  return style == _Style.european ? EventZone.london : EventZone.eastern;
}

/// The date without a year that is closest to [now].
DateTime _nearestYear(
  DateTime now,
  int? year,
  DateTime Function(int year) dateIn,
) {
  if (year != null) return dateIn(year);
  final dates = [for (var y = now.year - 1; y <= now.year + 1; y++) dateIn(y)];
  Duration distance(DateTime date) => date.difference(now).abs();
  return dates.reduce((a, b) => distance(a) <= distance(b) ? a : b);
}

// ---------------------------------------------------------------------------
// Capitals
// ---------------------------------------------------------------------------

/// Written in capitals because it is an abbreviation, not because all is.
const _abbreviations = {
  'AFC', 'BYU', 'ETSU', 'FAU', 'FC', 'FGCU', 'FIU', 'LIU', 'LSU', 'MMA', //
  'MTSU', 'NC', 'NCAA', 'NFC', 'NJIT', 'PFL', 'PSG', 'PSV', 'QPR', 'SC', 'SE',
  'SFA', 'SIU', 'SMU', 'TCU', 'UAB', 'UC', 'UCF', 'UCLA', 'UFC', 'UIC', 'UL',
  'UMBC', 'UMKC', 'UNC', 'UNH', 'UNLV', 'URI', 'USA', 'USC', 'UTEP', 'UTSA',
  'VCU', 'WWE', 'AEW', 'II', 'III', 'IV', 'VA', 'FL', 'TV', 'UT', 'OH', 'IFL',
};

/// "OKLAHOMA ST" becomes "Oklahoma St". Text that is not all capitals stays.
String _tidyCase(String text) {
  if (text != text.toUpperCase() || text == text.toLowerCase()) return text;
  return text.split(' ').map((word) {
    final letters = word.replaceAll(RegExp(r'[^A-Z]'), '');
    if (letters.length < 2 || _isAbbreviation(letters)) return word;
    final first = word.indexOf(RegExp(r'[A-Z]'));
    return word.substring(0, first + 1) +
        word.substring(first + 1).toLowerCase();
  }).join(' ').replaceAllMapped(
      RegExp(r'\bMc([a-z])'), (match) => 'Mc${match[1]!.toUpperCase()}');
}

bool _isAbbreviation(String letters) {
  if (_abbreviations.contains(letters)) return true;
  if (letters == 'ST' || letters == 'FT' || letters == 'MT') return false;
  return letters.length <= 4 && !letters.contains(RegExp(r'[AEIOUY]'));
}
