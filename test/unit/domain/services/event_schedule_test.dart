import 'dart:math';

import 'package:flowtv/core/utils/time_zones.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/domain/services/event_names.dart';
import 'package:flowtv/domain/services/event_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/today_fixtures.dart';

/// Saturday, half past seven in the evening in New York.
final _now = DateTime.utc(2026, 12, 27, 0, 30);

void main() {
  List<SportEvent> build(
    List<String> names, {
    List<Channel> channels = const [],
    List<EpgProgram> programs = const [],
    DateTime? now,
    DateTime? listedAt,
  }) =>
      buildEvents(
        channels: [
          for (final (i, name) in names.indexed) listedChannel(i + 1, name),
          ...channels,
        ],
        programs: programs,
        now: now ?? _now,
        listedAt: listedAt ?? now ?? _now,
      );

  List<String> titles(List<SportEvent> events) =>
      [for (final event in events) event.title];
  List<String> labels(SportEvent event) =>
      [for (final feed in event.feeds) feed.label];
  DateTime eastern(int day, int hour, [int minute = 0]) =>
      EventZone.eastern.at(2026, 12, day, hour, minute);

  group('one game, many channels', () {
    test('in different words', () {
      final events = build([
        'NFL 02: Raiders vs Broncos (12.27 4:05PM ET)',
        'NFL | 13 12/27 4:05pm Broncos at Raiders',
        'NFL 07: Denver Broncos @ Las Vegas Raiders 12/27 4:05 PM ET',
        'NFL: Denver vs Las Vegas @ Dec 27 4:00 PM :Sportsnet+ 07',
      ]);
      expect(titles(events), ['Broncos at Raiders']);
      expect(events.single.teams, ['Denver Broncos', 'Las Vegas Raiders']);
      expect(events.single.start, eastern(27, 16, 5).toLocal());
      expect(labels(events.single),
          ['NFL 02', 'NFL 13', 'NFL 07', 'Sportsnet+ 07']);
    });

    test('a short name, whichever comes first', () {
      final names = [
        'CFB 04: TULANE @ C MICHIGAN • ESPN • DEC 27, 5:30 PM ET',
        'NCAAF 004: Tulane vs Central Michigan (12.27 5:30PM ET)',
        'NCAAF 14: Tulane Green Wave vs Central Michigan Chippewas '
            '(12.27 5:30PM ET)',
      ];
      for (final order in [names, names.reversed.toList()]) {
        final events = build(order);
        expect(titles(events),
            ['Tulane Green Wave at Central Michigan Chippewas']);
        expect(events.single.feeds, hasLength(3));
      }
    });

    test('other names for the same college or club', () {
      expect(
          build([
            'CBB 01: UNC @ NC STATE • DEC 27, 7:00 PM ET',
            'NCAAB 01: North Carolina Tar Heels vs North Carolina State Wolfpack '
                '(12.27 7:00PM ET)',
            'CBB 02: MIAMI (OH) @ WESTERN KY • DEC 27, 7:00 PM ET',
            'NCAAB 02: Miami Ohio vs Western Kentucky (12.27 7:00PM ET)',
          ]),
          hasLength(2));
      expect(
          build([
            'EPL 01: Man Utd vs Spurs 27/12 15:00',
            'P+ 04: Manchester United vs Tottenham Hotspur (12.27 10:00AM ET)',
            'EPL 02: Wolves vs Sheff Utd 27/12 15:00',
            'P+ 05: Sheffield United FC vs Wolverhampton (12.27 10:00AM ET)',
          ]),
          hasLength(2));
    });

    test('initials with dots, saints and short nicknames', () {
      expect(
          titles(build([
            'NHL 01: N.Y. Rangers @ Saint Louis Blues (12.27 7:00PM ET)',
            'NHL 02: NY Rangers @ St. Louis (12.27 7:00PM ET)',
            'NBA 01: Cleveland Cavs @ L.A. Lakers (12.27 7:00PM ET)',
            'NBA 02: Cavaliers @ Lakers (12.27 7:00PM ET)',
          ])),
          ['Cavaliers at Lakers', 'Rangers at Blues']);
    });

    test('starts that are a little apart are one, the common one counts', () {
      final events = build([
        'NBA 01: Raptors vs Hawks (12.27 6:30PM ET)',
        'NBA 02: Toronto Raptors @ Atlanta Hawks (12.27 7:00PM ET)',
        'NBA 03: Toronto Raptors @ Atlanta Hawks (12.27 7:00PM ET)',
      ]);
      expect(events.single.start, eastern(27, 19).toLocal());
      // Without a majority it is the later one: broadcasts start early.
      expect(
          build([
            'NBA 02: Raptors @ Hawks (12.27 7:00PM ET)',
            'NBA 01: Raptors @ Hawks (12.27 6:30PM ET)',
          ]).single.start,
          eastern(27, 19).toLocal());
      // An hour, if the teams are beyond doubt.
      expect(
          build([
            'NBA 02: Raptors @ Hawks (12.27 7:00PM ET)',
            'NBA 01: Raptors @ Hawks (12.27 6:00PM ET)',
          ]),
          hasLength(1));
    });

    test('a list that does not name the league', () {
      final events = build([
        'Event 03: Las Vegas Raiders vs Denver Broncos (12.27 4:05PM ET)',
        'NFL 02: Raiders vs Broncos (12.27 4:05PM ET)',
        'ESPN+ 14: Duke vs Iowa (12.27 4:00PM ET)',
        'NCAAF 02: Duke Blue Devils vs Iowa Hawkeyes (12.27 4:00PM ET)',
      ]);
      expect([for (final event in events) (event.league, event.feeds.length)],
          [(League.ncaaf, 2), (League.nfl, 2)]);
    });

    test('a broadcast in several languages', () {
      final events = build([
        'US (UFC 76) | UFC 900: EARLY PRELIMS (2026 12 27 20:00:00)',
        'US (UFC 75) | (PORTUGUESE) UFC 900: EARLY PRELIMS '
            '(2026 12 27 20:00:05)',
        'US (UFC 77) | (ESPAÑOL) UFC 900: EARLY PRELIMINARES '
            '(2026 12 27 20:00:10)',
      ]);
      expect(titles(events), ['UFC 900: Early Prelims']);
      expect(labels(events.single), ['UFC 76', 'Portuguese', 'Español']);
    });
  });

  group('games that are not the same', () {
    test('two of the same teams on one day', () {
      final events = build([
        'MLB 05: Yankees @ Red Sox (12.27 7:05PM ET)',
        'MLB 01: Yankees @ Red Sox (12.27 1:05PM ET)',
        'MLB | 01 1:05pm Yankees at Red Sox',
        'MLB | 02 7:05pm Yankees at Red Sox',
      ], now: eastern(27, 10));
      expect(titles(events), ['Yankees at Red Sox', 'Yankees at Red Sox']);
      expect(labels(events.first), ['MLB 01', 'MLB 01 #2']);
      expect(labels(events.last), ['MLB 05', 'MLB 02']);
      expect({for (final event in events) event.id}, hasLength(2));
    });

    test('and they keep their ids when the list has another order', () {
      final names = [
        'MLB 05: Yankees @ Red Sox (12.27 7:05PM ET)',
        'MLB 01: Yankees @ Red Sox (12.27 1:05PM ET)',
      ];
      Map<DateTime, String> ids(List<String> names) =>
          {for (final event in build(names)) event.start: event.id};
      expect(ids(names), ids(names.reversed.toList()));
    });

    test('several games in one city', () {
      final events = build([
        'NHL 01: Rangers @ Devils (12.27 7:00PM ET)',
        'NHL 02: Islanders @ Sabres (12.27 7:00PM ET)',
        'NBA 01: Knicks @ Nets (12.27 7:00PM ET)',
        'NBA 02: Lakers @ Kings (12.27 10:00PM ET)',
        'NBA 03: Clippers @ Suns (12.27 10:00PM ET)',
        'NHL 03: Kings @ Sharks (12.27 10:00PM ET)',
      ]);
      expect(events, hasLength(6));
      expect(events.every((event) => event.feeds.length == 1), isTrue);
    });

    test('a city with two teams goes with the game it can be', () {
      final events = build([
        'NHL 01: Rangers @ Devils (12.27 7:00PM ET)',
        'NHL 02: Islanders @ Sabres (12.27 7:00PM ET)',
        'NHL: New York vs Buffalo @ Dec 27 7:00 PM :Sportsnet+ 07',
      ]);
      expect(events, hasLength(2));
      expect(
          events.singleWhere((e) => e.title == 'Islanders at Sabres').feeds,
          hasLength(2));
    });

    test('teams of the same name in two leagues', () {
      final events = build([
        'NFL 01: Panthers vs Jets (12.27 1:00PM ET)',
        'NHL 01: Panthers vs Jets (12.27 1:00PM ET)',
        'NFL 02: Cardinals vs Giants (12.27 1:00PM ET)',
        'MLB 02: Cardinals vs Giants (12.27 1:00PM ET)',
      ]);
      expect(events, hasLength(4));
      expect([for (final event in events) event.teams], [
        ['Arizona Cardinals', 'New York Giants'],
        ['Carolina Panthers', 'New York Jets'],
        ['Florida Panthers', 'Winnipeg Jets'],
        ['St. Louis Cardinals', 'San Francisco Giants'],
      ]);
    });

    test('colleges whose name is part of another one', () {
      final games = [
        'Michigan vs Miami', 'Michigan State vs Miami (OH)',
        'Central Michigan vs Ohio', 'Ohio State vs Iowa State',
        'North Carolina vs Texas', 'North Carolina State vs Texas Tech',
        'South Carolina vs Texas A&M', 'Virginia vs Georgia',
        'West Virginia vs Georgia Tech', 'Virginia Tech vs Georgia State', //
      ];
      final events = build([
        for (final (i, game) in games.indexed)
          'NCAAF 0$i: $game (12.27 1:00PM ET)',
        for (final (i, game) in games.reversed.indexed)
          'CFB 0$i: ${game.toUpperCase()} • DEC 27, 1:00 PM ET',
      ]);
      expect(titles(events).toSet(), games.toSet());
      expect(events.every((event) => event.feeds.length == 2), isTrue);
    });

    test('a college against its neighbor', () {
      for (final (first, second) in [
        ('Iowa', 'Iowa State'),
        ('Mississippi State', 'Ole Miss'),
        ('Miami', 'Miami (OH)'),
        ('Michigan', 'Michigan State'),
      ]) {
        final event = build([
          'NCAAF 01: $first vs $second (12.27 1:00PM ET)',
          'CFB 01: ${second.toUpperCase()} @ ${first.toUpperCase()} '
              '• DEC 27, 1:00 PM ET',
        ]).single;
        expect(event.teams, [second, first]);
        expect(event.title, '$second at $first');
      }
      expect(
          build(['Serie A 01: AC Milan vs Inter Milan 27/12 19:45']).single.teams,
          ['AC Milan', 'Inter Milan']);
    });

    test('women, juniors and reserves', () {
      expect(
          build([
            'EPL 01: Arsenal vs Chelsea 27/12 15:00',
            'EPL 02: Arsenal Women vs Chelsea Women 27/12 15:00',
            'EPL 04: Arsenal U21 vs Chelsea U21 27/12 15:00',
          ]),
          hasLength(3));
    });

    test('the women and the men of two colleges at the same time', () {
      final names = [
        'NCAAB 01: Duke vs Iowa (12.27 1:00PM ET)',
        'NCAAW 01: Duke vs Iowa (12.27 1:00PM ET)',
        'CBB 01: DUKE @ IOWA • DEC 27, 1:00 PM ET',
        "NCAA Women's Basketball 02: Duke vs Iowa (12.27 1:00PM ET)",
      ];
      for (final order in [names, names.reversed.toList()]) {
        final events = build(order);
        expect({
          for (final event in events) event.title: labels(event).toSet(),
        }, {
          'Duke at Iowa': {'NCAAB 01', 'CBB 01'},
          'Duke Women vs Iowa Women': {
            'NCAAW 01',
            "NCAA Women's Basketball 02",
          },
        });
        expect({for (final event in events) event.id}, hasLength(2));
      }
      // The names say it already.
      expect(
          build(['CBB 01: Duke (W) vs Iowa (W) 12/27 1PM ET']).single.teams,
          ['Duke (W)', 'Iowa (W)']);
    });

    test('a channel without a league can show the game of the women', () {
      final names = [
        'Event 03: Duke vs Iowa (12.27 1:00PM ET)',
        'NCAAW 01: Duke vs Iowa (12.27 1:00PM ET)',
      ];
      for (final order in [names, names.reversed.toList()]) {
        expect(titles(build(order)), ['Duke Women vs Iowa Women']);
      }
    });

    test('two shows at the same time', () {
      expect(
          build([
            'PDC 01 | Winter Masters | Board 1 | Sun 27th Dec 12:30PM',
            'PDC 02 | Winter Masters | Board 2 | Sun 27th Dec 12:30PM',
          ]),
          hasLength(2));
    });
  });

  group('names without a date', () {
    test('join a game that another channel has the date of', () {
      final events = build([
        'NFL | 12 1pm Bengals at Ravens',
        'NFL 08: Ravens vs Bengals (12.27 1:00PM ET)',
        'NCAAF 58: 7PM Duke at Iowa',
        'NCAAF 02: Duke vs Iowa (12.28 7:00PM ET)',
      ]);
      expect(titles(events), ['Bengals at Ravens', 'Duke at Iowa']);
      expect(events.first.start, eastern(27, 13).toLocal());
      expect(events.every((event) => event.feeds.length == 2), isTrue);
    });

    test('of teams that meet two days in a row are about today', () {
      final events = build([
        'MLB 09: Yankees @ Red Sox (12.27 7:05PM ET)',
        'MLB 01: Yankees @ Red Sox (12.26 7:05PM ET)',
        'MLB | 02 7:05pm Yankees at Red Sox',
      ]);
      expect(labels(events.first), ['MLB 01', 'MLB 02']);
      expect(labels(events.last), ['MLB 09']);
    });

    test('are about the day of the list for leagues that play daily', () {
      const names = ['NBA 05: Lakers @ Suns 10:00 PM ET'];
      expect(build(names).single.start, eastern(26, 22).toLocal());

      // Past midnight the game is still on, whatever day the list is from.
      final night = eastern(27, 0, 30);
      for (final listedAt in [eastern(26, 19), eastern(27, 0, 10)]) {
        final event = build(names, now: night, listedAt: listedAt).single;
        expect(event.start, eastern(26, 22).toLocal());
        expect(event.isOnAt(night), isTrue);
      }

      // In the morning, it takes a new list to know today's games.
      final morning = eastern(27, 11);
      expect(build(names, now: morning, listedAt: eastern(26, 12)), isEmpty);
      expect(
          build(names, now: morning, listedAt: eastern(27, 8)).single.start,
          eastern(27, 22).toLocal());
    });

    test('of a game that another channel has on a day not shown', () {
      // Nobody has cleaned up since yesterday.
      expect(
          build([
            'NBA 05: Lakers @ Suns (12.25 6:00PM ET)',
            'NBA 09: Lakers @ Suns 6:00 PM ET',
          ]),
          isEmpty);
    });

    test('that start after midnight', () {
      expect(build(['NHL 05: Sharks @ Kings 12:30 AM ET']).single.start,
          eastern(27, 0, 30).toLocal());
      expect(build(['NHL 05: Sharks @ Kings 10:30 PM PT']).single.start,
          eastern(27, 1, 30).toLocal());
    });

    test('are left out if it could be any day', () {
      expect(build(['NCAAF 58: 7PM Duke at Iowa']), isEmpty);
      expect(build(['NFL | 12 1pm Bengals at Ravens']), isEmpty);
    });

    test('of the NFL are about Sunday', () {
      final sunday = eastern(27, 12);
      final events = build([
        'NFL | 12 1pm Bengals at Ravens',
        'NFL | 15 SNF 8:20pm Colts at Cowboys',
        'NFL | 16 MNF 8:15pm Bears at Lions',
      ], now: sunday);
      expect([for (final event in events) event.start], [
        eastern(27, 13).toLocal(),
        eastern(27, 20, 20).toLocal(),
        eastern(28, 20, 15).toLocal(),
      ]);
    });
  });

  group('the TV guide', () {
    Channel network(int id, String name) =>
        listedChannel(id, name, epgId: 'tv$id');
    EpgProgram program(
      int channel,
      String title,
      String description, {
      DateTime? start,
      Duration length = const Duration(hours: 3),
    }) {
      final from = start ?? eastern(27, 13);
      return testProgram('tv$channel', title,
          description: description, start: from, end: from.add(length));
    }

    const ravens = 'NFL 08: Ravens vs Bengals (12.27 1:00PM ET)';
    const text = 'The Baltimore Ravens welcome the Cincinnati Bengals.';

    test('adds the regular channels that show a game, and puts them first', () {
      final event = build([ravens], channels: [
        network(20, 'US: Channel 20'),
        network(10, 'Channel 10'),
        network(30, 'Channel 30'),
      ], programs: [
        program(20, 'NFL Football', text),
        program(10, 'NFL: Bengals @ Ravens', ''),
        program(30, 'Movie', 'About ravens and a tiger.'),
      ]).single;
      expect(labels(event), ['Channel 10', 'Channel 20', 'NFL 08']);
      expect([for (final feed in event.feeds) feed.isNetwork],
          [true, true, false]);
    });

    test('works for a channel with a number, but not for slots and movies', () {
      final event = build([ravens], channels: [
        network(20, 'Sky Sports 1'),
        network(30, 'NFL 71: No Event Scheduled'),
        network(40, 'Movie').copyWith(isVod: true),
        network(50, 'Eurosport 02'),
        network(60, 'Sky Sports Main Event 1'),
      ], programs: [
        for (final channel in [20, 30, 40, 50, 60])
          program(channel, 'NFL', text),
      ]).single;
      expect(labels(event), [
        'Sky Sports 1', 'Eurosport 02', 'Sky Sports Main Event 1', 'NFL 08', //
      ]);
    });

    test('has to be at the time of the game', () {
      int feeds(DateTime start, Duration length) => build([ravens], channels: [
            network(20, 'Channel 20'),
          ], programs: [
            program(20, 'NFL', text, start: start, length: length),
          ]).single.feeds.length - 1;

      expect(feeds(eastern(27, 12, 30), const Duration(hours: 4)), 1);
      expect(feeds(eastern(27, 13, 45), const Duration(hours: 3)), 1);
      // One entry for the whole day.
      expect(feeds(eastern(27, 6), const Duration(hours: 18)), 1);
      // A talk about the game, and the game once more in the evening.
      expect(feeds(eastern(27, 12, 15), const Duration(minutes: 45)), 0);
      expect(feeds(eastern(27, 20), const Duration(hours: 3)), 0);
      expect(feeds(eastern(26, 13), const Duration(hours: 3)), 0);
    });

    test('does not mean old games', () {
      final event = build([ravens], channels: [
        network(20, 'Channel 20'),
      ], programs: [
        program(20, 'NFL Greatest Games: Ravens v Bengals', text),
      ]).single;
      expect(event.feeds, hasLength(1));
    });

    test('knows the leagues apart', () {
      final events = build([
        'NFL 01: Panthers vs Jets (12.27 1:00PM ET)',
        'NHL 01: Panthers vs Jets (12.27 1:00PM ET)',
      ], channels: [
        network(20, 'Channel 20'),
      ], programs: [
        program(20, 'NHL Hockey', 'The Panthers welcome the Jets.'),
      ]);
      expect([for (final event in events) (event.league, event.feeds.length)],
          [(League.nfl, 1), (League.nhl, 2)]);
    });

    test('knows the women and the men apart', () {
      const women = 'NCAAW 01: Duke vs Iowa (12.27 1:00PM ET)';
      const men = 'NCAAB 01: Duke vs Iowa (12.27 1:00PM ET)';
      List<List<String>> feeds(List<String> names) => [
            for (final event in build(names, channels: [
              network(20, 'Channel 20'),
              network(21, 'Channel 21'),
            ], programs: [
              program(20, "Women's College Basketball", 'Duke at Iowa.'),
              program(21, 'College Basketball', 'Duke at Iowa.'),
            ]))
              labels(event),
          ];
      expect(feeds([women, men]), unorderedEquals([
        ['Channel 20', 'NCAAW 01'],
        ['Channel 21', 'NCAAB 01'],
      ]));
      // Not every list says which one it is.
      expect(feeds([men]), [
        ['Channel 20', 'Channel 21', 'NCAAB 01'],
      ]);
    });

    test('knows colleges apart', () {
      final events = build([
        'NCAAF 01: Michigan vs Texas (12.27 1:00PM ET)',
        'NCAAF 02: Michigan State vs Texas Tech (12.27 1:00PM ET)',
        "NCAAF 03: St. John's vs Texas A&M (12.27 1:00PM ET)",
      ], channels: [
        for (final id in [20, 21, 22]) network(id, 'Channel $id'),
      ], programs: [
        program(20, 'College Football', 'Michigan State faces Texas Tech.'),
        program(21, 'College Football', 'Michigan at Texas, from Austin.'),
        program(22, 'College Football', "Saint John's meets Texas A&M."),
      ]);
      expect({
        for (final event in events) event.title: labels(event).first,
      }, {
        'Michigan vs Texas': 'Channel 21',
        'Michigan State vs Texas Tech': 'Channel 20',
        "St. John's vs Texas A&M": 'Channel 22',
      });
    });

    test('may prolong an event, but not for the whole day', () {
      SportEvent event(Duration length) => build([ravens], channels: [
            network(20, 'Channel 20'),
          ], programs: [
            program(20, 'NFL', text, length: length),
          ]).single;
      expect(event(const Duration(hours: 4)).end, eastern(27, 17).toLocal());
      expect(event(const Duration(hours: 9)).end, eastern(27, 16, 45).toLocal());
      expect(event(const Duration(hours: 2)).end, eastern(27, 16, 45).toLocal());
    });
  });

  group('feeds', () {
    test('are called after whose broadcast they are', () {
      final event = build([
        'NBA 03: Lakers @ Suns [Suns Feed] (12.27 9:00PM ET)',
        'NBA 04: Lakers @ Suns [Lakers Feed] (12.27 9:00PM ET)',
        'NBA 05: Lakers @ Suns [National Feed] (12.27 9:00PM ET)',
        'NBA 06: Lakers @ Suns | Home Stream | 12/27 9:00 PM',
        'NBA 06: Lakers @ Suns (12.27 9:00PM ET)',
        'NBA 06: Lakers @ Suns (12.27 9:00PM ET)',
      ]).single;
      expect(labels(event), [
        'Suns (NBA 03)', 'Lakers', 'NBA 05', 'Suns (NBA 06)', 'NBA 06', //
        'NBA 06 #2',
      ]);
    });

    test('without a number are called after their category', () {
      final event = build([], channels: [
        for (final id in [1, 2])
          listedChannel(id, 'LIVE: Lakers vs Suns 12/27 9PM ET',
              group: 'US | NBA'),
        listedChannel(3, 'LIVE: Lakers vs Suns 12/27 9PM ET'),
      ]).single;
      expect(labels(event), ['NBA', 'NBA #2', 'Lakers vs Suns']);
    });

    test('never have the same name twice', () {
      final event = build([
        for (var i = 0; i < 14; i++) 'NBA 0${i % 3}: Lakers @ Suns [Suns Feed] 9PM',
      ]).single;
      expect(labels(event).toSet(), hasLength(14));
    });
  });

  test('events are sorted, and only those around now', () {
    final events = build([
      'NBA 04: Lakers @ Suns (12.27 9:00PM ET)',
      'NFL 01: Colts vs Texans (12.24 8:15PM ET)',
      'NBA 01: Hawks @ Heat (12.26 1:00PM ET)',
      'NFL 09: Bears vs Lions (12.30 8:15PM ET)',
      'NBA 02: Bulls @ Nets (12.26 7:00PM ET)',
    ]);
    expect(titles(events), ['Hawks at Heat', 'Bulls at Nets', 'Lakers at Suns']);
  });

  test('a cup game is still on after extra time and penalties', () {
    final game = build(['EPL 01: Arsenal vs Chelsea 27/12 15:00']).single;
    expect(game.isOnAt(game.start.add(const Duration(hours: 2, minutes: 50))),
        isTrue);
  });

  test('movies and series are not events', () {
    final movie = listedChannel(1, 'Rocky vs Drago 12/27 8:00 PM')
        .copyWith(isVod: true);
    expect(build([], channels: [movie]), isEmpty);
  });

  test('one name that cannot be read does not cost the others', () {
    final events = buildEvents(
      channels: [
        listedChannel(1, 'NBA 01: Lakers @ Suns 9PM'),
        listedChannel(2, 'NBA 02: Bulls @ Nets 9PM'),
      ],
      now: _now,
      read: (channel) => channel.id == 1
          ? throw const FormatException('odd')
          : parseEventName(channel.name, now: _now),
    );
    expect(titles(events), ['Bulls at Nets']);
  });

  test('a playlist without events', () {
    expect(build([]), isEmpty);
    expect(build(['BBC 1', 'Movies at 9pm', 'NFL 71: No Event Scheduled']),
        isEmpty);
  });

  test('a long list takes seconds, not minutes', () {
    final random = Random(1);
    const places = [
      'Duke', 'Iowa', 'Baylor', 'Texas', 'Kansas', 'Oregon', 'Utah', 'Auburn',
      'Georgia', 'Clemson', 'Purdue', 'Indiana', 'Michigan', 'Ohio', 'Navy', //
    ];
    const nicknames = ['Bears', 'Tigers', 'Owls', 'Lions', 'Eagles', 'Rams'];
    String team() => '${places[random.nextInt(places.length)]} '
        '${nicknames[random.nextInt(nicknames.length)]}';
    final channels = [
      for (var i = 0; i < 2000; i++)
        listedChannel(
            i,
            'NCAAB ${i % 100}: ${team()} vs ${team()} '
            '(12.${26 + random.nextInt(3)} ${1 + random.nextInt(11)}:00PM ET)'),
      for (var i = 2000; i < 20000; i++)
        listedChannel(i, 'US: Channel Number $i', epgId: 'tv${i % 2000}'),
    ];
    final first = _now.subtract(const Duration(hours: 6));
    final programs = [
      for (var i = 0; i < 100000; i++)
        testProgram('tv${i % 2000}', 'College Basketball',
            description: 'The ${team()} host the ${team()} in a game of the '
                'season, with a long text about what happened before.',
            start: first.add(Duration(minutes: 64 * (i ~/ 2000))),
            end: first.add(Duration(minutes: 64 * (i ~/ 2000) + 100))),
    ];
    final watch = Stopwatch()..start();
    final events = buildEvents(
        channels: channels, programs: programs, now: _now, listedAt: _now);
    expect(events, isNotEmpty);
    // About two on a computer.
    expect(watch.elapsed, lessThan(const Duration(seconds: 12)));
  });

  group('on now, later and tomorrow', () {
    SportEvent at(DateTime start, {Duration length = const Duration(hours: 3)}) =>
        testEvent('A', 'B', start: start, length: length, firstChannel: 1);
    List<int> count(DateTime start, DateTime now) {
      final schedule = scheduleAt([at(start)], now);
      return [
        schedule.onNow.length,
        schedule.laterToday.length,
        schedule.tomorrow.length,
      ];
    }

    const onNow = [1, 0, 0];
    const later = [0, 1, 0];
    const tomorrow = [0, 0, 1];
    const none = [0, 0, 0];

    test('from the start to the end', () {
      final start = DateTime(2026, 12, 26, 20);
      expect(count(start, DateTime(2026, 12, 26, 19, 59)), later);
      expect(count(start, start), onNow);
      expect(count(start, DateTime(2026, 12, 26, 22, 59)), onNow);
      expect(count(start, DateTime(2026, 12, 26, 23)), none);
    });

    test('the night belongs to the day before', () {
      final evening = DateTime(2026, 12, 26, 20);
      expect(count(DateTime(2026, 12, 27, 0, 30), evening), later);
      expect(count(DateTime(2026, 12, 27, 3, 59), evening), later);
      expect(count(DateTime(2026, 12, 27, 4), evening), tomorrow);
      expect(count(DateTime(2026, 12, 28, 3, 59), evening), tomorrow);
      expect(count(DateTime(2026, 12, 28, 4), evening), none);
    });

    test('until four in the morning', () {
      final noon = DateTime(2026, 12, 27, 13);
      expect(count(noon, DateTime(2026, 12, 27, 0, 30)), tomorrow);
      expect(count(noon, DateTime(2026, 12, 27, 3, 59)), tomorrow);
      expect(count(noon, DateTime(2026, 12, 27, 4)), later);
    });

    test("over New Year's Eve and the days the clocks change", () {
      expect(count(DateTime(2027, 1, 1, 1), DateTime(2026, 12, 31, 20)), later);
      expect(count(DateTime(2027, 1, 1, 13), DateTime(2026, 12, 31, 20)),
          tomorrow);
      for (final day in [DateTime(2027, 3, 13, 20), DateTime(2026, 10, 31, 20)]) {
        final next = DateTime(day.year, day.month, day.day + 1, 13);
        expect(count(next, day), tomorrow);
        expect(count(DateTime(next.year, next.month, next.day, 3, 30), day),
            later);
      }
    });
  });

  test('channels whose event is over', () {
    final channels = [
      listedChannel(1, 'NFL 02: Bears vs Packers (12.25 1:00PM ET)'),
      listedChannel(2, 'NBA 01: Hawks @ Celtics (12.26 5:00PM ET)'),
      listedChannel(3, 'NBA 02: Suns @ Lakers (12.26 7:00PM ET)'),
      listedChannel(4, 'NFL 13: Raiders vs Titans (12.27 4:05PM ET)'),
      listedChannel(5, 'NHL | 09   10pm Canucks @ Flames'),
      listedChannel(6, 'NFL 71: No Event Scheduled'),
      listedChannel(7, 'BBC 1', epgId: 'bbc'),
    ];
    expect(finishedChannels(channels, eastern(26, 20)), {1, 2});
    expect(finishedChannels(channels, eastern(26, 23)), {1, 2, 3});
  });

  test('the day a list is about', () {
    expect(listDayAt(eastern(26, 19)), DateTime.utc(2026, 12, 26));
    expect(listDayAt(eastern(27, 3, 59)), DateTime.utc(2026, 12, 26));
    expect(listDayAt(eastern(27, 4)), DateTime.utc(2026, 12, 27));
  });

  test('the label of a channel', () {
    expect(channelLabel('US: Sport 1'), 'Sport 1');
    expect(channelLabel('UKFHD | Sky Sports F1'), 'Sky Sports F1');
    expect(channelLabel('(US) (FHD)  Channel   20 HD'), '(FHD) Channel 20 HD');
    expect(channelLabel('US: USA Network'), 'USA Network');
    expect(channelLabel('USA Network HD'), 'USA Network HD');
    expect(channelLabel('ESPN 2'), 'ESPN 2');
    expect(channelLabel(' US: '), 'US:');
    expect(channelLabel(''), '');
    final watch = Stopwatch()..start();
    channelLabel('US ' * 2000);
    channelLabel('US${' ' * 5000}x');
    expect(watch.elapsedMilliseconds, lessThan(150));
  });
}
