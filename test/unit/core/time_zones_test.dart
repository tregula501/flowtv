import 'package:flowtv/core/utils/time_zones.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('abbreviations', () {
    expect(EventZone.fromName('ET'), EventZone.eastern);
    expect(EventZone.fromName('est'), EventZone.eastern);
    expect(EventZone.fromName('CDT'), EventZone.central);
    expect(EventZone.fromName('MST'), EventZone.mountain);
    expect(EventZone.fromName('PT'), EventZone.pacific);
    expect(EventZone.fromName('GMT'), EventZone.utc);
    expect(EventZone.fromName('BST'), EventZone.london);
    expect(EventZone.fromName('CEST'), EventZone.centralEurope);
    expect(EventZone.fromName('EET'), EventZone.easternEurope);
    expect(EventZone.fromName('XYZ'), isNull);
    expect(EventZone.fromName(null), isNull);
  });

  test('winter and summer', () {
    expect(EventZone.eastern.at(2026, 12, 26, 13, 0),
        DateTime.utc(2026, 12, 26, 18));
    expect(EventZone.eastern.at(2026, 7, 4, 13, 0), DateTime.utc(2026, 7, 4, 17));
    expect(EventZone.pacific.at(2026, 7, 4, 13, 0), DateTime.utc(2026, 7, 4, 20));
    expect(EventZone.london.at(2026, 7, 4, 15, 0), DateTime.utc(2026, 7, 4, 14));
    expect(EventZone.centralEurope.at(2026, 7, 4, 15, 0),
        DateTime.utc(2026, 7, 4, 13));
    expect(EventZone.utc.at(2026, 7, 4, 15, 0), DateTime.utc(2026, 7, 4, 15));
  });

  test('the days on which America changes its clocks', () {
    // Forward on March 14, 2027 and back on November 1, 2026.
    expect(EventZone.eastern.at(2027, 3, 14, 1, 59),
        DateTime.utc(2027, 3, 14, 6, 59));
    expect(EventZone.eastern.at(2027, 3, 14, 3, 0), DateTime.utc(2027, 3, 14, 7));
    expect(EventZone.eastern.at(2027, 3, 13, 20, 0), DateTime.utc(2027, 3, 14, 1));
    expect(EventZone.eastern.at(2026, 11, 1, 0, 30),
        DateTime.utc(2026, 11, 1, 4, 30));
    expect(EventZone.eastern.at(2026, 11, 1, 2, 0), DateTime.utc(2026, 11, 1, 7));
    expect(EventZone.eastern.at(2026, 11, 1, 13, 0), DateTime.utc(2026, 11, 1, 18));
    expect(EventZone.pacific.at(2026, 11, 1, 0, 30),
        DateTime.utc(2026, 11, 1, 7, 30));
  });

  test('the days on which Europe changes its clocks', () {
    // Forward on March 28, 2027 and back on October 25, 2026.
    expect(EventZone.london.at(2027, 3, 28, 0, 30),
        DateTime.utc(2027, 3, 28, 0, 30));
    expect(EventZone.london.at(2027, 3, 28, 14, 0), DateTime.utc(2027, 3, 28, 13));
    expect(EventZone.london.at(2026, 10, 25, 14, 0), DateTime.utc(2026, 10, 25, 14));
    expect(EventZone.centralEurope.at(2026, 10, 24, 14, 0),
        DateTime.utc(2026, 10, 24, 12));
    expect(EventZone.centralEurope.at(2026, 10, 25, 14, 0),
        DateTime.utc(2026, 10, 25, 13));
  });

  test('reading a clock is the reverse of setting it, all year', () {
    for (final zone in EventZone.values) {
      for (var day = 0; day < 730; day++) {
        final date = DateTime.utc(2026, 1, 1 + day);
        for (final hour in [0, 12, 23]) {
          final moment = zone.at(date.year, date.month, date.day, hour, 30);
          expect(zone.clockAt(moment),
              DateTime.utc(date.year, date.month, date.day, hour, 30),
              reason: '$zone $date $hour');
        }
      }
    }
  });
}
