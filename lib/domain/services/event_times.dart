import '../../core/utils/time_zones.dart';
import '../entities/sport_event.dart';

/// A day as written. The year is mostly missing.
typedef ListedDay = ({int? year, int month, int day, bool isDayFirst});

/// The start time in the name of a channel.
class ListedTime {
  ListedTime._({
    required this.rest,
    required this.hour,
    required this.minute,
    required this.is24Hours,
    this.days = const [],
    this.weekday,
    this.zone,
    this.offset,
    this.isInUtc = false,
    this.isStamp = false,
    this.end,
  });

  /// The name without the time.
  final String rest;

  final int hour;
  final int minute;
  final bool is24Hours;

  /// Two if it can be read both ways: "4/5" is in April or in May.
  final List<ListedDay> days;

  /// As in [DateTime.weekday].
  final int? weekday;

  final EventZone? zone;

  /// Minutes ahead of UTC, for "GMT+1" and zones without rules of their own.
  final int? offset;

  /// Known to be UTC although the name does not say so.
  final bool isInUtc;

  /// Written by a machine, without a word about the zone.
  final bool isStamp;

  /// In UTC. Only a few names have it.
  final DateTime? end;

  bool get isDated => days.isNotEmpty || weekday != null;

  /// The start time as minutes since midnight in New York, or null if it is
  /// not an American time.
  int? get easternClock {
    final zone = this.zone ?? EventZone.eastern;
    final isAmerican = zone.standardOffset <= EventZone.eastern.standardOffset;
    if (offset != null || !isAmerican) return null;
    final hoursBehind = EventZone.eastern.standardOffset - zone.standardOffset;
    return (hour + hoursBehind) * 60 + minute;
  }

  /// The moment that is meant, or null without a date. Of all dates that fit,
  /// it is the one closest to [now].
  DateTime? startIn(League league, DateTime now) {
    final candidates = <DateTime>[];
    for (final day in days) {
      final years = switch (day.year) {
        final year? => [year],
        null => [now.year - 1, now.year, now.year + 1],
      };
      for (final year in years) {
        final date = DateTime.utc(year, day.month, day.day);
        // "Sat 26th Dec" of another year is a name nobody has cleaned up.
        final isOtherYear =
            day.year == null && weekday != null && date.weekday != weekday;
        if (!isOtherYear) {
          candidates.add(_on(date, league, isDayFirst: day.isDayFirst));
        }
      }
    }
    if (days.isEmpty && weekday != null) {
      // The night belongs to the day before.
      final today =
          EventZone.eastern.clockAt(now).subtract(const Duration(hours: 4));
      for (var i = -1; i <= 5; i++) {
        final date = DateTime.utc(today.year, today.month, today.day + i);
        if (date.weekday == weekday) candidates.add(_on(date, league));
      }
    }
    if (candidates.isEmpty) return null;
    Duration distance(DateTime date) => date.difference(now).abs();
    return candidates.reduce((a, b) => distance(a) <= distance(b) ? a : b);
  }

  DateTime _on(DateTime date, League league, {bool isDayFirst = false}) {
    if (offset case final offset?) {
      return DateTime.utc(
          date.year, date.month, date.day, hour, minute - offset);
    }
    return (zone ?? _usualZone(league, isDayFirst: isDayFirst))
        .at(date.year, date.month, date.day, hour, minute);
  }

  /// The zone of a time that does not name one.
  EventZone _usualZone(League league, {required bool isDayFirst}) {
    if (isInUtc) return EventZone.utc;
    if (isStamp) {
      // The source that writes stamps for fights does so in the time of New
      // York. All others use UTC.
      return league == League.fights ? EventZone.eastern : EventZone.utc;
    }
    // American lists are in Eastern time, whatever they show. Lists that put
    // the day before the month are British.
    final isForeign = switch (league) {
      League.soccer || League.fights || League.other => true,
      _ => is24Hours,
    };
    return isDayFirst && isForeign ? EventZone.london : EventZone.eastern;
  }
}

// ---------------------------------------------------------------------------
// Patterns
// ---------------------------------------------------------------------------

const _clock12 =
    r'(?<!\d)(?<hour12>\d{1,2})(?:[:.](?<minute12>\d\d)(?::\d\d)?)?'
    r'\s?(?<half>[ap])\.?m(?:\b\.?|(?=[ECMP][SD]?T\b))';
const _clock24 = r'(?<!\d)(?<hour24>\d{1,2})[:h](?<minute24>\d\d)(?::\d\d)?'
    r'(?:\s?h(?:rs?|s)?\b)?(?!\d)';
const _clock = '(?:$_clock12|$_clock24)';

/// Not every "MT" is a zone: "7PM Mt St Marys at Iona".
const _zone =
    r'(?:\s?[(\[]?(?<zone>[ECP][SD]?T|M[SD]?T(?!\.? (?:St|Saint|Union)\b)'
    r'|(?:Eastern|Central|Mountain|Pacific)(?: Standard| Daylight)? Time'
    r'|(?:GMT|UTC)(?:\s?(?<shift>[+-]\d{1,2})(?::?00)?(?!\d))?'
    r'|UK|BST|CES?T|MES?Z|EES?T'
    r'|A[CEW][SD]T|NZ[SD]T|IST|JST|KST|SGT|HKT|MSK)\b'
    // "8 PM ET/PT"
    r'[)\]]?(?:\s?/\s?[CMP][SD]?T\b)?)?[)\]]?';

/// "UK Sat 27 Dec 1:00am // ET Fri 26 Dec 8:00pm"
const _zoneBefore = r'(?:\b(?<zoneBefore>[ECMP][SD]?T|UK|GMT|CET)\s)?';

/// In minutes, for the zones that [EventZone] does not know.
const _offsets = {
  'MSK': 180, 'IST': 330, 'AWST': 480, 'SGT': 480, 'HKT': 480, 'JST': 540, //
  'KST': 540, 'ACST': 570, 'AEST': 600, 'ACDT': 630, 'AEDT': 660,
  'NZST': 720, 'NZDT': 780,
};

/// In full or as the usual abbreviations, or "Suns" and "Sunderland" would be
/// days. Monday first.
const _weekdays = [
  'mon(?:day)?|lun(?:es)?|lundi|montag|MNF',
  'tue(?:s(?:day)?)?|mar(?:tes)?|mardi|dienstag',
  'wed(?:nesday)?|mi[eé](?:rcoles)?|mercredi|mittwoch',
  'thu(?:r(?:s(?:day)?)?)?|jue(?:ves)?|jeudi|donnerstag|TNF',
  'fri(?:day)?|vie(?:rnes)?|vendredi|freitag',
  'sat(?:urday)?|s[aá]b(?:ado)?|samedi|samstag',
  'sun(?:day)?|dom(?:ingo)?|dimanche|sonntag|SNF',
];
const _months = [
  'jan(?:uary|uar|vier|eiro)?|ene(?:ro)?',
  'feb(?:ruary|ruar|rero)?|fev(?:ereiro)?|f[ée]vr(?:ier)?',
  'mar(?:ch|zo|ço|s)?|märz',
  'apr(?:il)?|abr(?:il)?|avr(?:il)?',
  'may(?:o)?|mai(?:o)?',
  'jun(?:e|i|io|ho)?|juin',
  'jul(?:y|i|io|ho)?|juil(?:let)?',
  'aug(?:ust)?|ago(?:sto)?|ao[uû]t',
  'sep(?:t|tember|tiembre|tembre)?|setembro',
  'o[ck]t(?:ober|ubre|obre)?|outubro',
  'nov(?:ember|iembre|embre|embro)?',
  'dec(?:ember)?|dic(?:iembre)?|dez(?:ember|embro)?|d[ée]c(?:embre)?',
];

RegExp _regExp(String pattern) =>
    RegExp(pattern, caseSensitive: false, unicode: true);

final _weekdayNames = [for (final name in _weekdays) _regExp('^(?:$name)\$')];
final _monthNames = [for (final name in _months) _regExp('^(?:$name)\$')];

/// The Connecticut Sun do not only play on Sundays.
final _weekday = r'(?:(?<![\p{L}\p{N}]|Connecticut )'
    '(?<weekday>${_weekdays.join('|')})'
    r'\.?,?\s+)';
final _month = '(?<month>${_months.join('|')})\\.?';

/// "DEC 26" and "Apr 28th", "27 December 2026", "12/26" and "27.12.2026".
final _dates = [
  r'(?<![\p{L}\p{N}])'
      '$_month'
      r' (?<day>\d{1,2})(?:st|nd|rd|th)?(?:,? (?<year>20\d\d))?(?![\d:])',
  r'(?<![\d:./])(?<dayFirst>\d{1,2})(?:st|nd|rd|th|\.)? (?:de )?'
      '$_month'
      r'(?:,? (?:de )?(?<year>20\d\d))?(?![\p{L}\d:])',
  r'(?<![\d:./-])(?<first>\d{1,2})(?<mark>[/.-])(?<second>\d{1,2})'
      r'(?:\k<mark>(?<year>(?:20)?\d\d))?\.?(?![\d:])',
];

/// "start:2026 12 19 10:55:00 stop:2026 12 19 16:00:00",
/// "(2026 12 30 10:30:00)", "2026-12-27T18:00:00Z".
final _stamp = _regExp(
  r'[(\[]?(?<start>start:\s*)?(?<year>\d{4})(?<mark>[ /.-])(?<month>\d\d)'
  r'\k<mark>(?<day>\d\d)(?:T|[\s,|-]{1,3})'
  '$_clock'
  r'(?:\.\d+)?(?:(?<utc>Z)\b|(?<east>[+-]\d\d):?(?<eastMinutes>\d\d)(?!\d))?'
  '$_zone'
  r'(?:\s*stop:\s*(?<stop>\d{4}[ /.-]\d\d[ /.-]\d\d \d\d:\d\d)(?::\d\d)?)?',
);

/// "(12.26 1:00PM ET)", "12/26 8pm", "Sun Apr 28th 10:30PM",
/// "Sunday, 27 December 2026 19:00".
final _dateAndTime = [
  for (final date in _dates)
    _regExp(r'[(\[]?'
        '$_zoneBefore$_weekday?$date'
        r'[\s,)\]]*(?:(?:@|[|•–—-]|at|a las|um)\s*)?[(\[]?'
        '$_clock$_zone'),
];

/// "1:00 PM ET 12/27", "6 PM ET | 5.27"
final _timeAndDate = [
  for (final date in _dates)
    _regExp(r'[(\[]?'
        '$_clock$_zone'
        r'[\s,)\]]*(?:(?:[|•–—-]|on)\s*)?[(\[]?'
        '$_weekday?$date'
        r'[)\]]?'),
];

/// "Sun 1:00 PM ET", "SNF 8:20pm"
final _weekdayAndTime = _regExp(r'[(\[]?'
    '$_weekday'
    r'(?:(?:@|[|•–—-]|at)\s*)?'
    '$_clock12$_zone');

/// "8:00 PM", "1pm", "19:45"
final _timeAlone = _regExp(r'[(\[]?' '$_clock$_zone');

/// A date that stands apart from the time.
final _dateAlone = [
  for (final date in _dates)
    _regExp(r'[(\[]?'
        '$_weekday?$date'
        r'[)\]]?'),
];

/// The same moment for the rest of the country: "/ 5:00 PM PT".
final _otherTimes = _regExp(r'[/|,(]?\s*' '$_clock12$_zone');

/// Without one of these there is no time in a name.
final _mayHaveTime =
    RegExp(r'\d\s?[ap]\.?m|\d[:h]\d\d', caseSensitive: false);

/// What a date with a dot needs around it if the time is somewhere else. It
/// could be a version or a number: "5.1".
final _boundaryBefore = RegExp(r'(?:^|[|(\[•])\s*$');
final _boundaryAfter = RegExp(r'^\s*(?:$|[|)\]•])');

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

/// Whether [name] may have a time in it. Quick, and wrong only if it says yes.
bool mayHaveTime(String name) => _mayHaveTime.hasMatch(name);

/// Find when the event in [text] starts, in whatever way it is written. [text]
/// is in one line, with single spaces.
ListedTime? findTime(String text) {
  final time = _find(text);
  if (time == null || !mayHaveTime(time.rest)) return time;
  var rest = time.rest;
  for (final pattern in [..._dateAndTime, _otherTimes]) {
    rest = rest.replaceAll(pattern, ' ');
  }
  return time._withRest(rest);
}

ListedTime? _find(String text) {
  if (_stamp.firstMatch(text) case final match?) return _readStamp(match);

  for (final pattern in _dateAndTime) {
    final match = pattern.firstMatch(text);
    if (match == null) continue;
    if (_readDays(match) case final days?) return _readTime(match, days: days);
  }
  for (final pattern in _timeAndDate) {
    final match = pattern.firstMatch(text);
    if (match == null) continue;
    final isDate = !_hasDotOnly(match) ||
        text.substring(match.end).startsWith(_boundaryAfter) ||
        match[0]!.endsWith(')');
    final days = isDate ? _readDays(match) : null;
    if (days != null) return _readTime(match, days: days);
  }
  if (_weekdayAndTime.firstMatch(text) case final match?) {
    return _readTime(match);
  }

  final match = _timeAlone.firstMatch(text);
  final time = match == null ? null : _readTime(match);
  if (time == null) return null;
  for (final pattern in _dateAlone) {
    final found = pattern.firstMatch(time.rest);
    if (found == null) continue;
    final isDate = !_hasDotOnly(found) ||
        time.rest.substring(0, found.start).contains(_boundaryBefore) &&
            time.rest.substring(found.end).startsWith(_boundaryAfter);
    final days =
        isDate ? _readDays(found, is24Hours: time.is24Hours) : null;
    if (days != null) {
      return _readTime(match!, days: days, date: found);
    }
  }
  // "22:30" alone could be anywhere in the world.
  return time.is24Hours && time.zone == null ? null : time;
}

ListedTime? _readStamp(RegExpMatch match) {
  final days = _readDays(match);
  if (days == null) return null;

  int? offset;
  if (match.maybe('east') case final hours?) {
    final minutes = int.parse(match.maybe('eastMinutes')!);
    offset = int.parse(hours) * 60 + (hours[0] == '-' ? -minutes : minutes);
  }
  DateTime? end;
  if (match.maybe('stop') case final stop?) {
    final day = stop.substring(0, 10).replaceAll(RegExp('[ /.]'), '-');
    end = DateTime.tryParse('${day}T${stop.substring(11)}Z');
  }
  final is24Hours = match.maybe('half') == null;
  return _readTime(
    match,
    days: days,
    offset: offset,
    isInUtc: match.maybe('utc') != null || match.maybe('start') != null,
    isStamp: is24Hours,
    end: end,
  );
}

ListedTime? _readTime(
  RegExpMatch match, {
  List<ListedDay> days = const [],
  RegExpMatch? date,
  int? offset,
  bool isInUtc = false,
  bool isStamp = false,
  DateTime? end,
}) {
  final half = match.maybe('half');
  var hour = int.parse(match.maybe('hour12') ?? match.maybe('hour24')!);
  final minute =
      int.parse(match.maybe('minute12') ?? match.maybe('minute24') ?? '0');
  // Some write "20:00 pm".
  if (half != null && hour <= 12) {
    hour = hour % 12 + (half.toLowerCase() == 'p' ? 12 : 0);
  }
  if (hour > 23 || minute > 59) return null;

  EventZone? zone;
  if (match.maybe('zone') ?? match.maybe('zoneBefore') case final written?) {
    final name = written.toUpperCase().split(RegExp('[ +-]')).first;
    zone = switch (name) {
      'EASTERN' => EventZone.eastern,
      'CENTRAL' => EventZone.central,
      'MOUNTAIN' => EventZone.mountain,
      'PACIFIC' => EventZone.pacific,
      _ => EventZone.fromName(name),
    };
    final shift = match.maybe('shift');
    offset ??= shift == null ? _offsets[name] : int.parse(shift) * 60;
  }

  var rest = match.input.replaceRange(match.start, match.end, ' ');
  if (date != null) rest = rest.replaceRange(date.start, date.end, ' ');
  final weekday = date?.maybe('weekday') ?? match.maybe('weekday');
  return ListedTime._(
    rest: rest,
    hour: hour,
    minute: minute,
    is24Hours: half == null,
    days: days,
    weekday: weekday == null ? null : _indexIn(_weekdayNames, weekday) + 1,
    zone: zone,
    offset: offset,
    isInUtc: isInUtc,
    isStamp: isStamp,
    end: end,
  );
}

/// The day in [match], or null if it is none after all.
List<ListedDay>? _readDays(RegExpMatch match, {bool? is24Hours}) {
  final written = match.maybe('year');
  final year = written == null ? null : 2000 + int.parse(written) % 100;
  final days = <ListedDay>[];
  void add(int month, int day, {required bool isDayFirst}) {
    if (month < 1 || month > 12) return;
    if (day < 1 || day > DateTime.utc(2024, month + 1, 0).day) return;
    days.add((year: year, month: month, day: day, isDayFirst: isDayFirst));
  }

  if (match.maybe('first') case final first?) {
    // "7-3" is a score.
    if (match.maybe('mark') == '-' && year == null) return null;
    final (a, b) = (int.parse(first), int.parse(match.maybe('second')!));
    final isAmerican = !(is24Hours ?? match.maybe('half') == null);
    if (isAmerican || a != b) add(a, b, isDayFirst: false);
    // With am or pm it is American, unless there is no such month.
    if (!isAmerican || days.isEmpty) add(b, a, isDayFirst: true);
  } else {
    final month = match.maybe('month')!;
    final dayFirst = match.maybe('dayFirst');
    add(
      int.tryParse(month) ?? _indexIn(_monthNames, month) + 1,
      int.parse(dayFirst ?? match.maybe('day')!),
      isDayFirst: dayFirst != null,
    );
  }
  return days.isEmpty ? null : days;
}

bool _hasDotOnly(RegExpMatch match) =>
    match.maybe('mark') == '.' && match.maybe('year') == null;

int _indexIn(List<RegExp> names, String name) =>
    names.indexWhere((pattern) => pattern.hasMatch(name));

extension on RegExpMatch {
  /// The group called [name], or null if the pattern does not have it.
  String? maybe(String name) =>
      groupNames.contains(name) ? namedGroup(name) : null;
}

extension on ListedTime {
  ListedTime _withRest(String rest) => ListedTime._(
        rest: rest,
        hour: hour,
        minute: minute,
        is24Hours: is24Hours,
        days: days,
        weekday: weekday,
        zone: zone,
        offset: offset,
        isInUtc: isInUtc,
        isStamp: isStamp,
        end: end,
      );
}
