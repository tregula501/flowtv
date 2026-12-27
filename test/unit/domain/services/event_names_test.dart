import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/domain/services/event_names.dart';
import 'package:flutter_test/flutter_test.dart';

/// Saturday, half past seven in the evening in New York.
final _now = DateTime.utc(2026, 12, 27, 0, 30);

void main() {
  ListedEvent? read(String name, {String? group, DateTime? now}) =>
      parseEventName(name, group: group, now: now ?? _now);

  /// The start on an American clock: "12-27 13:00".
  String? start(String name, {String? group, DateTime? now}) {
    final event = read(name, group: group, now: now);
    if (event == null) return null;
    if (event.clock case final clock?) {
      return 'clock ${clock ~/ 60}:${'${clock % 60}'.padLeft(2, '0')}';
    }
    return event.start!.toIso8601String().substring(5, 16).replaceFirst('T', ' ');
  }

  List<String>? teams(String name, {String? group}) =>
      read(name, group: group)?.teams;
  League? league(String name, {String? group}) =>
      read(name, group: group)?.league;

  group('when', () {
    test('American dates and times', () {
      for (final name in [
        'NFL 01: Bears vs Packers (12.27 1:00PM ET)',
        'NFL 01 | Bears @ Packers | 12/27 1:00 PM ET',
        'NFL 01 | Bears @ Packers | 12/27/2026 1:00 PM ET',
        'NFL 01 | Bears @ Packers | 12/27/26 1 PM',
        'NFL 01 - Bears @ Packers - 12/27 1PM ET',
        'NFL 01: BEARS @ PACKERS • FOX • DEC 27, 1:00 PM ET',
        'NFL 01: Bears at Packers | Sun 27th Dec 1:00PM ET',
        'NFL 01: Bears vs Packers Dec 27, 2026 1:00 PM',
        'NFL 01: Bears vs Packers December 27 @ 1:00 p.m. ET',
        'NFL 01: Bears vs Packers 1:00 PM ET 12/27',
        'NFL 01: Bears vs Packers | 1 PM ET | 12.27',
        'NFL 01 | 12/27 | Bears @ Packers | 1:00 PM ET',
        '[Dec 27] NFL 01: Bears @ Packers 1:00 PM ET',
        'NFL 01: Bears vs Packers 12/27 1:00PM EST',
        'NFL 01: Bears vs Packers 12/27 1:00PMEST',
        'NFL 01: Bears vs Packers (12/27 1:00PM Eastern Time)',
        'NFL 01: Bears vs Packers 12/27 12:00 PM CT',
        'NFL 01: Bears vs Packers 12/27 10:00 AM PT',
        'NFL 01: Bears vs Packers (12/27 1:00PM ET / 10:00AM PT)',
        'NFL 01: Bears vs Packers (12/27 1:00PM ET/PT)',
        'NFL 01: Bears vs Packers Sun 1:00 PM ET',
        'NFL | 01 Sun 1pm Bears at Packers',
        'NFL 01: Bears vs Packers // UK Sun 27 Dec 6:00pm // ET Sun 27 Dec 1:00pm',
        'NFL 01: Bears vs Packers // ET Sun 27 Dec 1:00pm // UK Sun 27 Dec 6:00pm',
        'NFL 01: 1:00 PM ET - Bears vs Packers (12/27)',
        'NFL 01: Bears vs Packers Sun, Dec 27th, 2026 - 1PM EST',
        'LIVE: NFL 01: Bears vs Packers 12/27 1:00 PM ET',
      ]) {
        expect(start(name), '12-27 18:00', reason: name);
        expect(teams(name), ['Bears', 'Packers'], reason: name);
        expect(league(name), League.nfl, reason: name);
        expect(read(name)!.slot, 'NFL 01', reason: name);
      }
    });

    test('written by a machine', () {
      for (final name in [
        'NFL 01: Bears vs Packers 2026-12-27 18:00',
        'NFL 01: Bears vs Packers 2026-12-27 18:00:00',
        'NFL 01: Bears vs Packers 2026/12/27 18:00 UTC',
        'NFL 01: Bears vs Packers 2026-12-27T18:00:00Z',
        'NFL 01: Bears vs Packers 2026-12-27T13:00:00-05:00',
        'NFL 01: Bears vs Packers 2026-12-27 1:00 PM',
        'NFL 01: Bears vs Packers 2026-12-27 19:00 CET',
        'NFL 01: Bears vs Packers 2026-12-27 19:00 GMT+1',
        'US (NFL 01) | Bears at Packers (2026 12 27 18:00:05)',
        'NFL 01 : Bears x Packers start:2026 12 27 18:00:00 '
            'stop:2026 12 27 22:00:00',
      ]) {
        expect(start(name), '12-27 18:00', reason: name);
        expect(teams(name), ['Bears', 'Packers'], reason: name);
      }
      expect(
          read('NFL 01 : A x B start:2026 12 27 18:00:00 stop:2026 12 27 22:00:00')!
              .end,
          DateTime.utc(2026, 12, 27, 22));
    });

    test('stamps on fights are in the time of New York', () {
      expect(start('US (UFC 02) | Smith vs Jones (2026 12 29 21:00:00)'),
          '12-30 02:00');
      expect(start('UFC event 02 : SMITH VS JONES start:2026 12 29 21:00:00'),
          '12-29 21:00');
    });

    test('European dates', () {
      for (final name in [
        'EPL 01: Arsenal vs Chelsea 27/12 20:00',
        'EPL 01: Arsenal vs Chelsea 27/12/2026 20:00',
        'EPL 01: Arsenal vs Chelsea 27.12.2026 20:00',
        'EPL 01: Arsenal vs Chelsea 27.12. 20:00',
        'EPL 01: Arsenal vs Chelsea | Sunday, 27 December 2026 20:00',
        'EPL 01: Arsenal vs Chelsea dom 27 dic 20:00h',
        'EPL 01: Arsenal vs Chelsea 27 de diciembre de 2026 20:00',
        'EPL 01: Arsenal vs Chelsea 27/12 9:00 PM CET',
        'EPL 01: Arsenal vs Chelsea 27/12 20h00',
        'EPL 01 | 27/12 | Arsenal vs Chelsea | 20:00',
      ]) {
        expect(start(name), '12-27 20:00', reason: name);
        expect(teams(name), ['Arsenal', 'Chelsea'], reason: name);
      }
      expect(start('EPL 01: Arsenal vs Chelsea 4 July 2027 15:00'), '07-04 14:00');
      // An American league in a British list.
      expect(start('NFL 01: Bears vs Packers 27/12 18:00'), '12-27 18:00');
    });

    test('a date that can be read both ways is the one closer to now', () {
      // The second of January, not the first of February.
      expect(start('NBA 05: Lakers vs Suns 01/02 20:00'), '01-03 01:00');
      expect(start('EPL 01: Arsenal vs Chelsea 02/01 20:00'), '01-02 20:00');
      // With am or pm it is American.
      expect(
          start('NBA 05: Lakers vs Suns 02/01 8:00 PM',
              now: DateTime.utc(2027, 1, 5)),
          '02-02 01:00');
    });

    test('the year that is missing is the closest one', () {
      final eve = DateTime.utc(2027, 1, 1, 1); // still December in New York
      expect(read('NFL 01: Bears vs Packers (01.01 1:00PM ET)', now: eve)!.start,
          DateTime.utc(2027, 1, 1, 18));
      expect(read('NFL 01: Bears vs Packers (12.31 1:00PM ET)', now: eve)!.start,
          DateTime.utc(2026, 12, 31, 18));
      final newYear = DateTime.utc(2027, 1, 1, 12);
      expect(
          read('NFL 01: Bears vs Packers (12.31 1:00PM ET)', now: newYear)!.start,
          DateTime.utc(2026, 12, 31, 18));
    });

    test('a weekday that does not fit is from another year', () {
      // April 28 was a Sunday in 2024.
      expect(read('NHL 03: Flames @ Ducks | Sun Apr 28th 9:30PM'), isNull);
    });

    test('evenings that are named after a day', () {
      expect(start('NFL | 15 SNF 8:20pm Bears at Packers'), '12-28 01:20');
      expect(start('NFL | 16 MNF 8:15pm Bears at Packers'), '12-29 01:15');
      expect(teams('NFL | 16 MNF 8:15pm Bears at Packers'), ['Bears', 'Packers']);
      // Half past midnight on Monday is still Sunday night.
      expect(
          start('NFL | 15 SNF 8:20pm Bears at Packers',
              now: DateTime.utc(2026, 12, 28, 5, 30)),
          '12-28 01:20');
    });

    test('a time without a date', () {
      expect(start('NBA 05: Lakers @ Suns 9:00 PM ET'), 'clock 21:00');
      expect(start('NHL | 01 6pm Bruins @ Panthers'), 'clock 18:00');
      expect(start('NBA 05: Lakers @ Suns 6:00 PM PT'), 'clock 21:00');
      expect(start('NBA 05: Lakers @ Suns 10:30 PM PT'), 'clock 25:30');
      expect(start('NBA 05: Lakers @ Suns 12:00 AM'), 'clock 0:00');
      // Anywhere in the world.
      expect(start('NBA 05: Lakers @ Suns 21:00'), isNull);
      expect(start('NBA 05: Lakers @ Suns 9:00 PM CET'), isNull);
      expect(start('Live Football 02: Fulham vs Walsall 20:00 pm'), isNull);
    });

    test('clocks that are hard to read', () {
      expect(start('P+ 02: Barrow vs Walsall (12.27 12:30AM ET)'), '12-27 05:30');
      expect(start('P+ 02: Barrow vs Walsall (12.27 12:30PM ET)'), '12-27 17:30');
      expect(start('P+ 02: Barrow vs Walsall 12/27 20:00 pm ET'), '12-28 01:00');
      expect(start('COPA 2 | Santos vs Junior | 8.30 PM ET | 12.27'),
          '12-28 01:30');
      expect(start('P+ 02: Barrow vs Walsall 12/27 25:00'), isNull);
      expect(start('P+ 02: Barrow vs Walsall 13/32 8:00 PM'), isNull);
    });

    test('zones far away', () {
      expect(start('AFL 01: Swans vs Lions 27/12 7:30 PM AEDT'), '12-27 08:30');
      expect(start('Cricket 01: India vs England 27/12 9:30 AM IST'),
          '12-27 04:00');
    });

    test('on the days when the clocks change', () {
      final march = DateTime.utc(2027, 3, 13, 12);
      expect(start('NBA 05: Lakers @ Suns (03.13 8:00PM ET)', now: march),
          '03-14 01:00');
      expect(start('NBA 05: Lakers @ Suns (03.14 8:00PM ET)', now: march),
          '03-15 00:00');
      final november = DateTime.utc(2026, 11, 1);
      expect(start('NFL 01: Bears vs Packers (10.31 1:00PM ET)', now: november),
          '10-31 17:00');
      expect(start('NFL 01: Bears vs Packers (11.01 1:00PM ET)', now: november),
          '11-01 18:00');
    });

    test('days of the week and months inside the name of a team', () {
      expect(teams('NBA 05: Lakers vs Suns Dec 27 9:00 PM'), ['Lakers', 'Suns']);
      expect(teams('EPL 02: Arsenal vs Sunderland 27 Dec 2026 15:00'),
          ['Arsenal', 'Sunderland']);
      expect(teams('Ligue 1 02: Lille vs Monaco 27 Dec 2026 15:00'),
          ['Lille', 'Monaco']);
      final july = DateTime.utc(2026, 7, 5);
      for (final name in [
        'WNBA 03: Dallas Wings vs Connecticut Sun Jul 5 7:00 PM',
        'WNBA 03: Dallas Wings vs Connecticut Sun 7:00 PM ET',
      ]) {
        expect(parseEventName(name, now: july)!.teams,
            ['Dallas Wings', 'Connecticut Sun']);
      }
      expect(teams('NCAAB 12: 7PM Mt St Marys at Iona'), ['Mt St Marys', 'Iona']);
      expect(teams('NCAAB 12: 7PM Central Michigan at Iona'),
          ['Central Michigan', 'Iona']);
      expect(teams('NCAAB 12: 7PM West Virginia at Iona'),
          ['West Virginia', 'Iona']);
    });
  });

  group('who', () {
    test('ways to say that two teams play', () {
      const tail = '12/27 1:00 PM ET';
      expect(teams('EPL 1: Arsenal vs Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal vs. Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal vs.Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal v Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal V Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal x Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('EPL 1: Arsenal - Chelsea $tail'), ['Arsenal', 'Chelsea']);
      expect(teams('NFL 01 Bears @ Packers $tail'), ['Bears', 'Packers']);
      expect(teams('NFL Bears @ Packers $tail'), ['Bears', 'Packers']);
      expect(teams('Tennis 01: Alvarez x Novak $tail'), ['Alvarez', 'Novak']);
    });

    test('the home team is known from "at" only', () {
      expect(read('NBA 05: Lakers @ Suns 9PM')!.isHomeKnown, isTrue);
      expect(read('NBA 05: Lakers at Suns 9PM')!.isHomeKnown, isTrue);
      expect(read('NBA 05: Lakers vs Suns 9PM')!.isHomeKnown, isFalse);
      expect(
          read('Lakers vs Suns @ Dec 27 9:00 PM :NBA  05')!.isHomeKnown, isFalse);
    });

    test('what does not belong to the name of a team', () {
      expect(teams('NCAAB 1: #5 Duke (9-1) vs No. 12 Iowa (8-2) 7PM ET'),
          ['Duke', 'Iowa']);
      expect(teams('EPL 02: Arsenal vs Chelsea: Matchday 18 12/27 3PM ET'),
          ['Arsenal', 'Chelsea']);
      expect(teams('EPL 02: Matchday 18: Arsenal vs Chelsea HD 12/27 3PM ET'),
          ['Arsenal', 'Chelsea']);
      expect(teams('NFL 02: Week 17 - Bears vs Packers - Week 17 12/27 3PM ET'),
          ['Bears', 'Packers']);
      expect(teams('NFL 05: Bears vs Packers at 1PM ET 12/27'),
          ['Bears', 'Packers']);
      expect(teams('Football Event 02: Italy, Serie B | Modena FC vs. Cesena FC '
              '| Sunday, 27 December 2026 11:30'),
          ['Modena FC', 'Cesena FC']);
      expect(teams('NFL 01: TBD vs TBD 12/27 1PM ET'), isNull);
    });

    test('names that are told apart by what is in brackets', () {
      expect(teams('CBB 05: MIAMI (OH) @ UNION (KY) • DEC 27, 7:00 PM ET'),
          ['Miami (OH)', 'Union (KY)']);
      expect(teams('EPL 05: Arsenal (W) vs Chelsea (W) 12/27 3PM ET'),
          ['Arsenal (W)', 'Chelsea (W)']);
    });

    test('capitals', () {
      expect(teams('CBB 1: OKLAHOMA ST @ TEXAS A&M • DEC 27, 7:00 PM ET'),
          ['Oklahoma St', 'Texas A&M']);
      expect(teams("CBB 1: SAINT MARY'S @ N'WESTERN ST • DEC 27, 7:00 PM ET"),
          ["Saint Mary's", "N'western St"]);
      expect(teams('CBB 1: WINSTON-SALEM @ MCNEESE • DEC 27, 7:00 PM ET'),
          ['Winston-Salem', 'McNeese']);
      expect(teams('CBB 1: UCLA @ UMASS LOWELL • DEC 27, 7:00 PM ET'),
          ['UCLA', 'UMass Lowell']);
      expect(teams('CBB 1: LMU @ UC IRVINE • DEC 27, 7:00 PM ET'),
          ['LMU', 'UC Irvine']);
      expect(teams('LMP 1: ÁGUILAS vs CAÑEROS 12/27 7:00 PM ET'),
          ['Águilas', 'Cañeros']);
      expect(teams('NFL 1: 49ERS vs JETS 12/27 7:00 PM ET'), ['49ers', 'Jets']);
      // Only what is all capitals changes.
      expect(teams('EPL 1: AFC Wimbledon vs FC KOLN 12/27 7:00 PM ET'),
          ['AFC Wimbledon', 'FC Koln']);
    });

    test('whose broadcast it is', () {
      String? feed(String name) => read(name)!.feed;
      expect(feed('NBA 1: Lakers @ Suns [Suns Feed] (12.27 9:00PM ET)'), 'Suns');
      expect(feed('NBA 1: Lakers @ Suns (Home Feed) (12.27 9:00PM ET)'), 'Home');
      expect(feed('NBA 1: Lakers @ Suns (Away) 12/27 9:00PM ET'), 'Away');
      expect(feed('NBA 1: Lakers @ Suns | Home Stream | 9:00 PM'), 'Home');
      expect(feed('US (UFC 05) | (ESPAÑOL) UFC BJJ 99 (2026 12 27 20:00:00)'),
          'Español');
      expect(feed('UFC event 02 : SMITH VS JONES (ENGLISH DUBBING) '
          'start:2026 12 27 10:55:00'), 'English Dubbing');
      expect(feed('NBA 1: Lakers @ Suns (12.27 9:00PM ET)'), isNull);
    });
  });

  group('what', () {
    test('the league comes from the name, then from the category', () {
      const tail = 'Duke vs Iowa (12.27 1:00PM ET)';
      expect(league('NCAAF 01: $tail'), League.ncaaf);
      expect(league('NCAA Football 01: $tail'), League.ncaaf);
      expect(league('CBB 01: $tail'), League.ncaab);
      expect(league('NCAA Basketball 01: $tail'), League.ncaab);
      expect(league('WNBA 01: $tail'), League.wnba);
      expect(league('MiLB 01: $tail'), League.mlb);
      expect(league('ESPN+ 01: $tail'), League.other);
      expect(league('ESPN+ 01: $tail', group: 'US | NCAAF'), League.ncaaf);
      expect(league('ESPN+ 01: $tail', group: 'NCAA Football'), League.ncaaf);
      expect(league('NBA 01: $tail', group: 'NFL'), League.nba);
      expect(league('NHL: $tail :Sportsnet+ 07'), League.nhl);
    });

    test('college basketball of the women', () {
      const game = 'Duke vs Iowa (12.27 1:00PM ET)';
      bool isWomens(String name, {String? group}) {
        final event = read(name, group: group)!;
        expect(event.league, League.ncaab, reason: name);
        return event.isWomens;
      }

      for (final name in [
        'NCAAW 01: $game', 'NCAA W 01: $game', 'NCAAWBB 01: $game',
        'WCBB 01: $game', "NCAA Women's Basketball 01: $game",
        "CBB 01 | Women's | $game", 'CBB 01: Duke (W) vs Iowa (W) 12/27 1PM ET',
        'NCAAB 01: Duke Women vs Iowa Women 12/27 1PM ET', //
      ]) {
        expect(isWomens(name), isTrue, reason: name);
      }
      for (final name in [
        'NCAAB 01: $game', 'NCAAM 01: $game', 'CBB 01: $game',
        "NCAA Men's Basketball 01: $game", //
      ]) {
        expect(isWomens(name), isFalse, reason: name);
      }
      const women = "NCAA Women's Basketball";
      expect(isWomens('ESPN+ 01: $game', group: women), isTrue);
      expect(isWomens('NCAAM 01: $game', group: women), isFalse);
      expect(
          isWomens('CBB 01: $game', group: "College Basketball Men's & Women's"),
          isFalse);
      // Leagues of their own.
      expect(read('WNBA 01: Aces vs Sky (W) 12/27 1PM ET')!.isWomens, isFalse);
    });

    test('a category of several leagues says nothing', () {
      expect(
          league('ESPN+ 01: Duke vs Iowa 12/27 1PM ET', group: 'NBA, NHL, NFL'),
          League.other);
    });

    test('words that mean something else', () {
      expect(league('P+ 08: Boxing Day: Arsenal vs Chelsea (12.26 9:00AM ET)'),
          League.soccer);
      expect(league('Rugby 01: Gallagher Premiership | Bath vs Sale 12/27 9AM ET'),
          League.other);
      expect(league('Iowa Hawkeyes vs Notre Dame Fighting Irish | 12/27 1PM ET'),
          League.other);
      expect(league('Football 03: Bears vs Packers 12/27 1PM ET'), League.nfl);
      expect(league('PPV 03: Arsenal vs Chelsea 12/27 1PM ET'), League.soccer);
      expect(league('PPV 03: Smith vs Jones 12/27 1PM ET'), League.fights);
    });

    test('two teams that only one league has', () {
      String game(String teams) => 'Event 01: $teams 12/27 1PM ET';
      expect(league(game('Rangers vs Kings')), League.nhl);
      expect(league(game('Rangers vs Giants')), League.mlb);
      expect(league(game('Kings vs Lakers')), League.nba);
      expect(league(game('Bears at Packers')), League.nfl);
      expect(league(game('Rangers vs Kilmarnock')), League.soccer);
      expect(league(game('Wolves vs Swansea City')), League.soccer);
      // The NFL and baseball, the NFL and the NHL.
      expect(league(game('Cardinals vs Giants')), League.other);
      expect(league(game('Panthers vs Jets')), League.other);
      // These could be universities.
      expect(league(game('Utah vs Colorado')), League.other);
      expect(league(game('Miami vs Atlanta')), League.other);
    });

    test('shows without teams', () {
      final darts = read('PDC 01 | 2026/27 Winter Masters | '
          'Round 2   Late Session | Sun 27th Dec 12:30PM')!;
      expect(darts.title, '2026/27 Winter Masters, Round 2 Late Session');
      expect(darts.teams, isEmpty);
      expect(darts.league, League.other);
      expect(darts.start, DateTime.utc(2026, 12, 27, 12, 30));
      expect(read('HBO 01: AEW Dynamite: Winter Special (12.26 8:00PM ET)')!.league,
          League.fights);
      expect(read('US (UFC 05) | (ESPAÑOL) UFC BJJ 99 (2026 12 27 20:00:00)')!
          .title, 'UFC BJJ 99');
      expect(read('UFC 900: Prelims 12/27 6PM ET')!.title, 'UFC 900: Prelims');
      expect(read('Weekly Golf Highlight Show: The Open @ Dec 27 00:00 :TSN+  33')!
          .title, 'Weekly Golf Highlight Show: The Open');
    });

    test('where the channel belongs', () {
      String slot(String name) => read(name)!.slot;
      expect(slot('Lakers vs Suns @ Dec 27 9:00 PM :NBA  05'), 'NBA 05');
      expect(slot('NHL: Oilers vs Kings @ Dec 27 9:00 PM :Sportsnet+  07'),
          'Sportsnet+ 07');
      expect(slot('NFL  | 14   4:25pm 49ers at Colts'), 'NFL 14');
      expect(slot('US (UFC 72) | Smith vs Jones (2026 12 29 21:00:00)'), 'UFC 72');
      expect(slot('USA | NFL Game 03ⓧ: Bears @ Jets | 12/27 1PM'), 'NFL Game 03');
      expect(slot('Fútbol 01: América vs. Águilas 27 dic 20:00'), 'Fútbol 01');
      // Never call it live: nobody knows.
      expect(slot('LIVE: Bears vs Packers 12/27 1:00 PM ET'), '');
      expect(slot('NFL 01 (LIVE): Bears vs Packers 12/27 1:00 PM ET'), 'NFL 01');
      // A number does not make it a slot.
      expect(teams('Rams vs 49ers: Week 17 12/27 1PM ET'), ['Rams', '49ers']);
    });
  });

  group('regular channels', () {
    test('a time in the name does not make it an event', () {
      for (final name in [
        'Sky Sports 1',
        'BBC 1 24/7',
        'Fox 5 at 10 PM',
        'Fox 5: News at 10 PM',
        '24 Hour News',
        'Channel 4 +1',
        'NFL Network',
        'NBA TV',
        'Movies at 9pm',
        'NFL Network at 8PM',
        'Law & Order 24/7 (2026 06 29 09:00:00)',
        'Kramer vs. Kramer (1979)',
        'Alien vs Predator',
        'ESPN 2 | SportsCenter 12/26 6:00 PM ET',
        'ABC 13: World News 12/26 6:30 PM',
        'Last update: 12/26 8:00 PM',
        'EXPIRES 12/31 11:59 PM',
        'Radio 98.5',
        '2:22 (2024)',
      ]) {
        for (final group in [null, 'US ENTERTAINMENT', 'NBA', 'NFL']) {
          expect(read(name, group: group), isNull, reason: '$name in $group');
        }
      }
    });

    test('and a number does not make it an idle slot', () {
      for (final name in [
        'BBC 1', 'ESPN 2', 'Sky Sports 1', 'Fox 5', 'Channel 4', 'Channel 10',
        'ABC 13', 'TNT Sports 1', 'Canal+ 1', 'NBA TV', 'Seinfeld 24/7',
        'BBC 1 24/7', 'TV 2', 'DAZN LaLiga 2', 'News 12', '', ' ', //
        'Sky Sports Main Event 1',
      ]) {
        expect(isIdleSlot(name), isFalse, reason: name);
      }
    });
  });

  test('channels that wait for an event', () {
    for (final name in [
      'NFL 71: No Event Scheduled', 'MLB 62 :', 'NFL 74 : Offline', 'Arena 03:',
      ':CBB  88', 'BOUT EVENT 61', 'PPV63 |', 'Arena+ 02 |', 'UFC 71', 'NBA 9',
      'LIVE EVENT 84', 'EPL 4K 71', 'ESPN+ 37', 'CBB 07: EVENT TBA', 'NFL 05: TBA',
      'Football Event 09ⓧ: No Scheduled Event', 'ATP 73: No live court',
      'US (UFC 70) |  (2097 11 30 09:00:05)', 'LIGA 03: Sin evento', //
    ]) {
      expect(isIdleSlot(name), isTrue, reason: name);
      expect(read(name), isNull, reason: name);
    }
    expect(isIdleSlot('NFL 01: Bears vs Packers (12.27 1:00PM ET)'), isFalse);
    // Not parked any more once that year has come.
    expect(isIdleSlot('NFL 01: Bears vs Packers (2031 01 05 18:00:00)'), isFalse);
  });

  test('channels that are there for events', () {
    for (final name in [
      'NFL 71: No Event Scheduled', 'NFL 17: Colts vs Texans', 'MLB 62 :',
      'LMP 02 | 8 PM ET | Leones vs Tigres', 'LIVE EVENT 26   Main Stage',
      'US (UFC 02) | Smith vs Jones (2026 12 29 21:00:00)', 'ESPN+ 37: Show',
      'US: PPV 03 | Smith vs Jones', 'Football Event 04ⓧ: Lille vs Nice', //
    ]) {
      expect(isEventChannel(name), isTrue, reason: name);
    }
    for (final name in [
      'BBC 1', 'ESPN 2', 'ABC 13: World News', 'Channel 10 HD', 'NBA TV', '',
      'Seinfeld 24/7', 'Sky Sports 1: Golf', 'CBS 2 (KCBS) Los Angeles', //
      'Sky Sports Main Event 2: Golf',
    ]) {
      expect(isEventChannel(name), isFalse, reason: name);
    }
  });

  test('a channel with a guide needs more than a number to be one of them', () {
    for (final name in ['Sky Sports 01', 'TSN 05', 'Eurosport 02', 'UFC 71']) {
      expect(isIdleSlot(name), isTrue, reason: name);
      expect(isIdleSlot(name, guideId: ''), isTrue, reason: name);
      expect(isIdleSlot(name, guideId: 'a.tv'), isFalse, reason: name);
      expect(isEventChannel('$name: Golf'), isTrue, reason: name);
      expect(isEventChannel('$name: Golf', guideId: 'a.tv'), isFalse,
          reason: name);
    }
    for (final name in ['NFL 71: No Event Scheduled', 'MLB 62 :', ':CBB  88']) {
      expect(isIdleSlot(name, guideId: 'a.tv'), isTrue, reason: name);
      expect(isEventChannel(name, guideId: 'a.tv'), isTrue, reason: name);
    }
  });

  group('names that are made to cause trouble', () {
    final hostile = {
      'letters': 'a' * 5000,
      'spaces': 'US${' ' * 5000}x',
      'spaces before a time': 'x${' ' * 5000}12:00 pm',
      'brackets': '(' * 5000,
      'square brackets': '[' * 5000,
      'dates': '12.26 ' * 800,
      'times': '1:00 PM ' * 600,
      'dates and times': '12/26 1:00 PM ' * 350,
      'colons': 'a b1: ' * 800,
      'commas': '${',' * 4000} 12/26 1:00 PM',
      'countries': 'US ' * 1600,
      'versus': 'a vs ' * 1000,
    };

    test('take no time', () {
      for (final MapEntry(key: what, value: name) in hostile.entries) {
        // As long as they are, and at the length that is still read.
        for (final text in [name, name.substring(0, 299), '$name 12/26 1:00 PM']) {
          final watch = Stopwatch()..start();
          read(text, group: text);
          isEventChannel(text);
          expect(watch.elapsedMilliseconds, lessThan(150), reason: what);
        }
      }
    });

    test('do no harm', () {
      for (final name in [
        '', ' ', ':', '|', '🏈', '🏈🏈 vs ⚽ 12/27 1PM', 'vs', ' vs  vs ', '@',
        'NFL 01:', 'NFL 01: vs 12/27 1PM', 'NFL 01: Bears vs 12/27 1PM',
        'قناة الرياضة ١ vs الأهلي 12/27 1:00 PM', '\u202eNFL 01\u202c 1PM',
        '99/99 99:99 PM', '(2026 99 99 99:99:99)', '2026-02-30T25:61:00Z',
        '\u0000 1PM', '\ud83c 12/27 1PM ET', 'NFL 01: Bears vs Packers 0/0 0:00 AM',
        '\n12/27\n1PM\n', //
      ]) {
        expect(() => read(name), returnsNormally, reason: name);
        expect(() => isEventChannel(name), returnsNormally, reason: name);
      }
    });

    test('symbols, emoji and invisible characters are skipped', () {
      expect(teams('🏈 NFL 01ⓧ: Bears ✖ vs \u200bPackers ⚡ 12/27 1PM ET'),
          ['Bears', 'Packers']);
      expect(teams('\u200fNFL 01│Bears vs Packers│12/27 1PM ET'),
          ['Bears', 'Packers']);
    });
  });

  test('the league that a text is about', () {
    expect(leagueNamedIn('Live: NFL Football'), League.nfl);
    expect(leagueNamedIn('College Football'), League.ncaaf);
    expect(leagueNamedIn('Football'), isNull);
    expect(leagueNamedIn('SportsCenter'), isNull);
  });
}
