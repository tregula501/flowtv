import '../../core/utils/text_folding.dart';
import '../entities/sport_event.dart';

/// A team of a league with a fixed set of teams.
class ProTeam {
  const ProTeam(this.city, this.nickname, [this.aliases = const []]);

  final String city;
  final String nickname;
  final List<String> aliases;

  String get fullName => city.isEmpty ? nickname : '$city $nickname';
}

/// Find the team that [name] means: "Las Vegas Raiders", "Raiders", or
/// "Las Vegas" if no other team of the league plays there.
ProTeam? findProTeam(League league, String name) =>
    _index[league]?[foldText(name)];

/// Whether [name] is a football club from one of the bigger leagues.
bool isSoccerClub(String name) {
  final words = foldText(name).split(' ').where((w) => !clubWords.contains(w));
  return _soccerClubs.contains(words.join(' '));
}

/// Parts of a club's name that some write and others leave out.
const clubWords = {'fc', 'afc', 'cf', 'sc', 'ac', 'fk', 'sv', 'club', 'the'};

final Map<League, Map<String, ProTeam>> _index = {
  for (final MapEntry(key: league, value: teams) in _teams.entries)
    league: _indexOf(teams),
};

Map<String, ProTeam> _indexOf(List<ProTeam> teams) {
  final index = <String, ProTeam>{};
  final shared = <String>{};
  void add(String name, ProTeam team) {
    final key = foldText(name);
    if (key.isEmpty || shared.contains(key)) return;
    if (index[key] case final other? when other != team) {
      index.remove(key);
      shared.add(key);
    } else {
      index[key] = team;
    }
  }

  for (final team in teams) {
    add(team.fullName, team);
    add(team.nickname, team);
    for (final alias in team.aliases) {
      add(alias, team);
    }
  }
  // A city alone only means a team if it has one, and no team is called that.
  for (final team in teams) {
    final city = foldText(team.city);
    final isOnlyOne = teams.where((t) => t.city == team.city).length == 1;
    if (city.isNotEmpty && isOnlyOne) index.putIfAbsent(city, () => team);
  }
  return index;
}

const Map<League, List<ProTeam>> _teams = {
  League.nfl: [
    ProTeam('Arizona', 'Cardinals'),
    ProTeam('Atlanta', 'Falcons'),
    ProTeam('Baltimore', 'Ravens'),
    ProTeam('Buffalo', 'Bills'),
    ProTeam('Carolina', 'Panthers'),
    ProTeam('Chicago', 'Bears'),
    ProTeam('Cincinnati', 'Bengals'),
    ProTeam('Cleveland', 'Browns'),
    ProTeam('Dallas', 'Cowboys'),
    ProTeam('Denver', 'Broncos'),
    ProTeam('Detroit', 'Lions'),
    ProTeam('Green Bay', 'Packers'),
    ProTeam('Houston', 'Texans'),
    ProTeam('Indianapolis', 'Colts'),
    ProTeam('Jacksonville', 'Jaguars'),
    ProTeam('Kansas City', 'Chiefs'),
    ProTeam('Las Vegas', 'Raiders'),
    ProTeam('Los Angeles', 'Chargers', ['LA Chargers']),
    ProTeam('Los Angeles', 'Rams', ['LA Rams']),
    ProTeam('Miami', 'Dolphins'),
    ProTeam('Minnesota', 'Vikings'),
    ProTeam('New England', 'Patriots'),
    ProTeam('New Orleans', 'Saints'),
    ProTeam('New York', 'Giants', ['NY Giants']),
    ProTeam('New York', 'Jets', ['NY Jets']),
    ProTeam('Philadelphia', 'Eagles'),
    ProTeam('Pittsburgh', 'Steelers'),
    ProTeam('San Francisco', '49ers', ['Niners']),
    ProTeam('Seattle', 'Seahawks'),
    ProTeam('Tampa Bay', 'Buccaneers', ['Bucs']),
    ProTeam('Tennessee', 'Titans'),
    ProTeam('Washington', 'Commanders'),
  ],
  League.nba: [
    ProTeam('Atlanta', 'Hawks'),
    ProTeam('Boston', 'Celtics'),
    ProTeam('Brooklyn', 'Nets'),
    ProTeam('Charlotte', 'Hornets'),
    ProTeam('Chicago', 'Bulls'),
    ProTeam('Cleveland', 'Cavaliers', ['Cavs']),
    ProTeam('Dallas', 'Mavericks', ['Mavs']),
    ProTeam('Denver', 'Nuggets'),
    ProTeam('Detroit', 'Pistons'),
    ProTeam('Golden State', 'Warriors'),
    ProTeam('Houston', 'Rockets'),
    ProTeam('Indiana', 'Pacers'),
    ProTeam('Los Angeles', 'Clippers', ['LA Clippers']),
    ProTeam('Los Angeles', 'Lakers', ['LA Lakers']),
    ProTeam('Memphis', 'Grizzlies'),
    ProTeam('Miami', 'Heat'),
    ProTeam('Milwaukee', 'Bucks'),
    ProTeam('Minnesota', 'Timberwolves', ['Wolves']),
    ProTeam('New Orleans', 'Pelicans'),
    ProTeam('New York', 'Knicks'),
    ProTeam('Oklahoma City', 'Thunder', ['OKC']),
    ProTeam('Orlando', 'Magic'),
    ProTeam('Philadelphia', '76ers', ['Sixers']),
    ProTeam('Phoenix', 'Suns'),
    ProTeam('Portland', 'Trail Blazers', ['Blazers']),
    ProTeam('Sacramento', 'Kings'),
    ProTeam('San Antonio', 'Spurs'),
    ProTeam('Toronto', 'Raptors'),
    ProTeam('Utah', 'Jazz'),
    ProTeam('Washington', 'Wizards'),
  ],
  League.wnba: [
    ProTeam('Atlanta', 'Dream'),
    ProTeam('Chicago', 'Sky'),
    ProTeam('Connecticut', 'Sun'),
    ProTeam('Dallas', 'Wings'),
    ProTeam('Golden State', 'Valkyries'),
    ProTeam('Indiana', 'Fever'),
    ProTeam('Las Vegas', 'Aces'),
    ProTeam('Los Angeles', 'Sparks', ['LA Sparks']),
    ProTeam('Minnesota', 'Lynx'),
    ProTeam('New York', 'Liberty'),
    ProTeam('Phoenix', 'Mercury'),
    ProTeam('Portland', 'Fire'),
    ProTeam('Seattle', 'Storm'),
    ProTeam('Toronto', 'Tempo'),
    ProTeam('Washington', 'Mystics'),
  ],
  League.nhl: [
    ProTeam('Anaheim', 'Ducks'),
    ProTeam('Boston', 'Bruins'),
    ProTeam('Buffalo', 'Sabres'),
    ProTeam('Calgary', 'Flames'),
    ProTeam('Carolina', 'Hurricanes', ['Canes']),
    ProTeam('Chicago', 'Blackhawks'),
    ProTeam('Colorado', 'Avalanche'),
    ProTeam('Columbus', 'Blue Jackets'),
    ProTeam('Dallas', 'Stars'),
    ProTeam('Detroit', 'Red Wings'),
    ProTeam('Edmonton', 'Oilers'),
    ProTeam('Florida', 'Panthers'),
    ProTeam('Los Angeles', 'Kings', ['LA Kings']),
    ProTeam('Minnesota', 'Wild'),
    ProTeam('Montreal', 'Canadiens', ['Habs']),
    ProTeam('Nashville', 'Predators', ['Preds']),
    ProTeam('New Jersey', 'Devils'),
    ProTeam('New York', 'Islanders', ['NY Islanders']),
    ProTeam('New York', 'Rangers', ['NY Rangers']),
    ProTeam('Ottawa', 'Senators'),
    ProTeam('Philadelphia', 'Flyers'),
    ProTeam('Pittsburgh', 'Penguins'),
    ProTeam('San Jose', 'Sharks'),
    ProTeam('Seattle', 'Kraken'),
    ProTeam('St. Louis', 'Blues'),
    ProTeam('Tampa Bay', 'Lightning'),
    ProTeam('Toronto', 'Maple Leafs', ['Leafs']),
    ProTeam('Utah', 'Mammoth'),
    ProTeam('Vancouver', 'Canucks'),
    ProTeam('Vegas', 'Golden Knights', ['Las Vegas']),
    ProTeam('Washington', 'Capitals', ['Caps']),
    ProTeam('Winnipeg', 'Jets'),
  ],
  League.mlb: [
    ProTeam('Arizona', 'Diamondbacks', ['D-backs']),
    ProTeam('', 'Athletics', ["A's", 'Oakland Athletics', 'Sacramento Athletics']),
    ProTeam('Atlanta', 'Braves'),
    ProTeam('Baltimore', 'Orioles'),
    ProTeam('Boston', 'Red Sox'),
    ProTeam('Chicago', 'Cubs'),
    ProTeam('Chicago', 'White Sox'),
    ProTeam('Cincinnati', 'Reds'),
    ProTeam('Cleveland', 'Guardians'),
    ProTeam('Colorado', 'Rockies'),
    ProTeam('Detroit', 'Tigers'),
    ProTeam('Houston', 'Astros'),
    ProTeam('Kansas City', 'Royals'),
    ProTeam('Los Angeles', 'Angels', ['LA Angels']),
    ProTeam('Los Angeles', 'Dodgers', ['LA Dodgers']),
    ProTeam('Miami', 'Marlins'),
    ProTeam('Milwaukee', 'Brewers'),
    ProTeam('Minnesota', 'Twins'),
    ProTeam('New York', 'Mets', ['NY Mets']),
    ProTeam('New York', 'Yankees', ['NY Yankees']),
    ProTeam('Philadelphia', 'Phillies'),
    ProTeam('Pittsburgh', 'Pirates'),
    ProTeam('San Diego', 'Padres'),
    ProTeam('San Francisco', 'Giants', ['SF Giants']),
    ProTeam('Seattle', 'Mariners'),
    ProTeam('St. Louis', 'Cardinals'),
    ProTeam('Tampa Bay', 'Rays'),
    ProTeam('Texas', 'Rangers'),
    ProTeam('Toronto', 'Blue Jays'),
    ProTeam('Washington', 'Nationals', ['Nats']),
  ],
};

/// For names that say who plays, but not what. Without [clubWords].
const _soccerClubs = {
  // England
  'arsenal', 'aston villa', 'barnsley', 'barrow', 'birmingham city',
  'blackburn rovers', 'blackpool', 'bolton wanderers', 'bournemouth',
  'bradford city', 'brentford', 'brighton', 'brighton hove albion',
  'bristol city', 'bristol rovers', 'burnley', 'burton albion',
  'cambridge united', 'cardiff city', 'charlton athletic', 'chelsea',
  'cheltenham town', 'chesterfield', 'colchester united', 'coventry city',
  'crewe alexandra', 'crystal palace', 'derby county', 'doncaster rovers',
  'everton', 'exeter city', 'fleetwood town', 'fulham', 'gillingham',
  'grimsby town', 'harrogate town', 'huddersfield town', 'hull city',
  'ipswich town', 'leeds united', 'leicester city', 'leyton orient',
  'lincoln city', 'liverpool', 'luton town', 'manchester city',
  'manchester united', 'mansfield town', 'middlesbrough', 'millwall',
  'milton keynes dons', 'mk dons', 'newcastle united', 'newport county',
  'northampton town', 'norwich city', 'nottingham forest', 'notts county',
  'oldham athletic', 'oxford united', 'peterborough united',
  'plymouth argyle', 'port vale', 'portsmouth', 'preston north end',
  'queens park rangers', 'qpr', 'reading', 'rotherham united',
  'salford city', 'sheffield united', 'sheffield wednesday',
  'shrewsbury town', 'southampton', 'stevenage', 'stockport county',
  'stoke city', 'sunderland', 'swansea city', 'swindon town', 'tottenham',
  'tottenham hotspur', 'tranmere rovers', 'walsall', 'watford',
  'west bromwich albion', 'west brom', 'west ham', 'west ham united',
  'wigan athletic', 'wimbledon', 'wolverhampton wanderers', 'wolves',
  'wrexham', 'wycombe wanderers',
  // Scotland
  'aberdeen', 'celtic', 'celtic glasgow', 'dundee', 'dundee united',
  'falkirk', 'glasgow rangers', 'hearts', 'heart of midlothian', 'hibernian',
  'kilmarnock', 'livingston', 'motherwell', 'st johnstone', 'st mirren',
  // Elsewhere
  'ajax', 'atalanta', 'atletico madrid', 'barcelona', 'bayer leverkusen',
  'bayern munich', 'benfica', 'borussia dortmund', 'feyenoord', 'fiorentina',
  'inter', 'inter milan', 'juventus', 'lazio', 'marseille', 'milan', 'monaco',
  'napoli', 'paris saint germain', 'porto', 'psg', 'psv', 'rb leipzig',
  'real betis', 'real madrid', 'real sociedad', 'roma', 'sevilla',
  'sporting cp', 'valencia', 'villarreal',
};
