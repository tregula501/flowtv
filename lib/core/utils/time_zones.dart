/// The time zones that providers use in channel names.
///
/// Only what is needed to read those: the rules as they are now, for dates
/// close to today. It saves shipping a complete time zone database.
enum EventZone {
  eastern(-5),
  central(-6),
  mountain(-7),
  pacific(-8),
  utc(0),
  london(0),
  centralEurope(1),
  easternEurope(2);

  const EventZone(this.standardOffset);

  /// Hours ahead of UTC in winter.
  final int standardOffset;

  /// The zone an abbreviation such as "ET" or "BST" stands for.
  static EventZone? fromName(String? name) => switch (name?.toUpperCase()) {
        'ET' || 'EST' || 'EDT' => eastern,
        'CT' || 'CST' || 'CDT' => central,
        'MT' || 'MST' || 'MDT' => mountain,
        'PT' || 'PST' || 'PDT' => pacific,
        'UTC' || 'GMT' => utc,
        'UK' || 'BST' => london,
        'CET' || 'CEST' || 'MEZ' || 'MESZ' => centralEurope,
        'EET' || 'EEST' => easternEurope,
        _ => null,
      };

  /// The moment at which clocks in this zone show the given time. Of the hour
  /// that comes twice in autumn, this is the second one.
  DateTime at(int year, int month, int day, int hour, int minute) {
    final winter = DateTime.utc(year, month, day, hour - standardOffset, minute);
    return _isSummerTime(winter)
        ? winter.subtract(const Duration(hours: 1))
        : winter;
  }

  /// What clocks in this zone show at [moment], as a UTC value.
  DateTime clockAt(DateTime moment) {
    final utc = moment.toUtc();
    final hours = standardOffset + (_isSummerTime(utc) ? 1 : 0);
    return utc.add(Duration(hours: hours));
  }

  bool _isSummerTime(DateTime moment) {
    final year = moment.year;
    switch (this) {
      case utc:
        return false;
      case london || centralEurope || easternEurope:
        // All of Europe changes at 1:00 UTC.
        final start = _sunday(year, 4, 0).add(const Duration(hours: 1));
        final end = _sunday(year, 11, 0).add(const Duration(hours: 1));
        return !moment.isBefore(start) && moment.isBefore(end);
      default:
        // At 2:00 on the clock.
        final start =
            _sunday(year, 3, 2).add(Duration(hours: 2 - standardOffset));
        final end =
            _sunday(year, 11, 1).add(Duration(hours: 1 - standardOffset));
        return !moment.isBefore(start) && moment.isBefore(end);
    }
  }

  /// The [nth] Sunday of a month. 0 is the last one of the month before.
  static DateTime _sunday(int year, int month, int nth) {
    final first = DateTime.utc(year, month);
    final untilSunday = (DateTime.sunday - first.weekday) % 7;
    return first.add(Duration(days: untilSunday + 7 * (nth - 1)));
  }
}
