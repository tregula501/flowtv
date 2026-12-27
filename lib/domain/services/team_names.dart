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
    _index[league]?[_teamKey(name)];

/// Whether [name] is a football club from one of the bigger leagues.
bool isSoccerClub(String name) {
  final words = foldText(name).split(' ').where((w) => !clubWords.contains(w));
  return _soccerClubs.contains(words.join(' '));
}

/// The league two teams play in, or null if their names leave a doubt: there
/// are Cardinals and Giants in the NFL as well as in baseball.
League? leagueOfTeams(String first, String second) {
  // "Utah vs Colorado" may just as well be a game of two universities.
  bool isNickname(ProTeam team, String name) =>
      _teamKey(name) != _teamKey(team.city);
  final leagues = [
    for (final league in _index.keys)
      if ((findProTeam(league, first), findProTeam(league, second))
          case (final a?, final b?)
          when isNickname(a, first) || isNickname(b, second))
        league,
  ];
  final clubs = [first, second].where(isSoccerClub).length;
  if (clubs == 2 || clubs == 1 && leagues.isEmpty) return League.soccer;
  return leagues.length == 1 ? leagues.single : null;
}

/// Parts of a club's name that some write and others leave out.
const clubWords = {'fc', 'afc', 'cf', 'sc', 'ac', 'fk', 'sv', 'club', 'the'};

/// How sure it is that two names mean the same team.
enum Likeness { different, similar, same }

/// The words of [text] in a form in which names can be compared: "St.", "Saint"
/// and "State" are the same, and what [clubWords] says is left out.
List<String> comparableWords(String text) => [
      // "A&M" is one word, and must not pass for the start of two others.
      for (final word in foldText(text).replaceAll(_aAndM, 'aandm').split(' '))
        if (word.isNotEmpty && !clubWords.contains(word))
          word == 'state' || word == 'saint' ? 'st' : word,
    ];

/// The [comparableWords] of a team's [name], with abbreviations of the whole
/// name spelled out.
List<String> teamWords(League league, String name) {
  final text = comparableWords(name).join(' ');
  final longForms = switch (league) {
    League.ncaaf || League.ncaab => _collegeLongForms,
    League.soccer => _clubLongForms,
    _ => const <String, String>{},
  };
  for (final MapEntry(key: short, value: long) in longForms.entries) {
    if (text == short || text.startsWith('$short ')) {
      return (long + text.substring(short.length)).split(' ');
    }
  }
  return text.isEmpty ? const [] : text.split(' ');
}

/// Compare two names given as [teamWords]. "C Michigan" and "Central Michigan
/// Chippewas" are similar, "Michigan" and "Michigan State" are different.
///
/// Similar is only good enough together with the other team and the time:
/// "Miami" may be short for more than one team.
Likeness compareTeams(League league, List<String> a, List<String> b) {
  final shorter = a.length <= b.length ? a : b;
  final longer = [...identical(shorter, a) ? b : a];
  if (shorter.isEmpty) return Likeness.different;

  final isCollege = league == League.ncaaf || league == League.ncaab;
  // The rest of a college's name is the nickname, and that comes last.
  if (isCollege && !_isSameWord(shorter.first, longer.first)) {
    return Likeness.different;
  }

  var isExact = longer.length == shorter.length;
  var hasFullWord = false;
  for (final word in shorter) {
    var at = longer.indexOf(word);
    if (at == -1) {
      isExact = false;
      at = longer.indexWhere((other) => _isSameWord(word, other));
    }
    if (at == -1) return Likeness.different;
    if (word.length >= 3 && longer[at].length >= 3) hasFullWord = true;
    longer.removeAt(at);
  }
  if (isExact) return Likeness.same;
  final isOther = longer.any((word) =>
      _otherSquad.contains(word) ||
      league != League.soccer && _otherCollege.contains(word));
  return hasFullWord && !isOther ? Likeness.similar : Likeness.different;
}

/// Whether a name that stands between these two words in a text is only a part
/// of another one: "Michigan" in "Central Michigan" or "Michigan State".
bool isPartOfOther(League league, {String? before, String? after}) {
  if (_otherSquad.contains(after)) return true;
  final isCollege = league == League.ncaaf || league == League.ncaab;
  return isCollege &&
      (_otherCollege.contains(after) || _directions.contains(before));
}

const _directions = {
  'central', 'eastern', 'western', 'northern', 'southern', 'north', 'south', //
  'east', 'west',
};

/// Whether one word is short for the other: "Pitt", "Utd", "Ky", or the "C" in
/// "C Michigan".
bool _isSameWord(String a, String b) {
  if (a == b) return true;
  final (short, long) = a.length <= b.length ? (a, b) : (b, a);
  if (short.isEmpty || short[0] != long[0]) return false;
  if (short.length == 1) return 'nsewc'.contains(short);
  var found = 0;
  for (var i = 0; i < long.length && found < short.length; i++) {
    if (long[i] == short[found]) found++;
  }
  return found == short.length;
}

final _aAndM = RegExp(r'\ba (and )?m\b');

/// What follows the name of one college in the name of another.
const _otherCollege = {
  'st', 'tech', 'aandm', 'central', 'eastern', 'western', 'northern', //
  'southern', 'north', 'south', 'east', 'west', 'c', 'e', 'w', 'n', 's', 'so',
  'christian', 'baptist', 'wesleyan', 'international', 'upstate', 'ohio', 'oh',
  'monroe', 'asheville', 'greensboro', 'wilmington', 'pembroke', 'pine',
  'corpus', 'arlington', 'san', 'el', 'rio', 'milwaukee', 'omaha', 'martin',
  'chattanooga', 'birmingham', 'fort', 'marymount',
};

/// The women, juniors or reserves of a club are not the team itself.
const _otherSquad = {
  'women', 'ladies', 'femenino', 'femenil', 'feminine', 'frauen', 'w', //
  'b', 'ii', 'reserves', 'youth', 'u17', 'u18', 'u19', 'u20', 'u21', 'u23',
};

/// As [comparableWords], so "NC State" is "nc st".
const _collegeLongForms = {
  'army west point': 'army',
  'byu': 'brigham young',
  'etsu': 'east tennessee st',
  'fau': 'florida atlantic',
  'fiu': 'florida international',
  'lmu': 'loyola marymount',
  'lsu': 'louisiana st',
  'miami fl': 'miami',
  'mtsu': 'middle tennessee st',
  'nc st': 'north carolina st',
  'ole miss': 'mississippi',
  'sf austin': 'stephen f austin',
  'smu': 'southern methodist',
  'tcu': 'texas christian',
  'ucf': 'central florida',
  'uconn': 'connecticut',
  'umass': 'massachusetts',
  'unc': 'north carolina',
  'unlv': 'nevada las vegas',
  'usc upstate': 'sc upstate',
  'usc': 'southern california',
  'usf': 'south florida',
  'utep': 'texas el paso',
  'utsa': 'texas san antonio',
  'vcu': 'virginia commonwealth',
};

const _clubLongForms = {
  'bayern munchen': 'bayern munich',
  'internazionale': 'inter',
  'psg': 'paris st germain',
  'qpr': 'queens park rangers',
  'spurs': 'tottenham hotspur',
  'wolves': 'wolverhampton wanderers',
};

/// [name] as it stands in the index. "N.Y. Rangers" are the "NY Rangers", and
/// "Saint Louis" is "St. Louis".
String _teamKey(String name) {
  final key = foldText(name);
  for (final (start, usual) in const [
    ('the ', ''),
    ('n y ', 'ny '),
    ('l a ', 'la '),
    ('saint ', 'st '),
  ]) {
    if (key.startsWith(start)) return usual + key.substring(start.length);
  }
  return key;
}

final Map<League, Map<String, ProTeam>> _index = {
  for (final MapEntry(key: league, value: teams) in _teams.entries)
    league: _indexOf(teams),
};

Map<String, ProTeam> _indexOf(List<ProTeam> teams) {
  final index = <String, ProTeam>{};
  final shared = <String>{};
  void add(String name, ProTeam team) {
    final key = _teamKey(name);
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
      // "Cleveland Cavs"
      add('${team.city} $alias', team);
    }
  }
  // A city alone only means a team if it has one, and no team is called that.
  for (final team in teams) {
    final city = _teamKey(team.city);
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
    ProTeam('Minnesota', 'Timberwolves', ['Wolves', 'T-Wolves']),
    ProTeam('New Orleans', 'Pelicans'),
    ProTeam('New York', 'Knicks'),
    ProTeam('Oklahoma City', 'Thunder', ['OKC']),
    ProTeam('Orlando', 'Magic'),
    ProTeam('Philadelphia', '76ers', ['Sixers']),
    ProTeam('Phoenix', 'Suns'),
    ProTeam('Portland', 'Trail Blazers', ['Blazers', 'Trailblazers']),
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
    ProTeam('Utah', 'Mammoth', ['Hockey Club']),
    ProTeam('Vancouver', 'Canucks'),
    ProTeam('Vegas', 'Golden Knights', ['Las Vegas']),
    ProTeam('Washington', 'Capitals', ['Caps']),
    ProTeam('Winnipeg', 'Jets'),
  ],
  League.mlb: [
    ProTeam('Arizona', 'Diamondbacks', ['D-backs', 'Dbacks']),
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
  'manchester united', 'man city', 'man united', 'man utd', 'mansfield town', 'middlesbrough', 'millwall',
  'milton keynes dons', 'mk dons', 'newcastle united', 'newport county',
  'northampton town', 'norwich city', 'nottingham forest', 'notts county',
  'oldham athletic', 'oxford united', 'peterborough united',
  'plymouth argyle', 'port vale', 'portsmouth', 'preston north end',
  'queens park rangers', 'qpr', 'reading', 'rotherham united',
  'salford city', 'sheffield united', 'sheffield wednesday',
  'shrewsbury town', 'southampton', 'spurs', 'stevenage', 'stockport county',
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
  'ajax', 'al ahli', 'al hilal', 'al ittihad', 'al nassr', 'atalanta',
  'athletic bilbao', 'atletico madrid', 'barcelona', 'bayer leverkusen',
  'bayern', 'bayern munchen', 'bayern munich', 'benfica', 'besiktas',
  'boca juniors', 'bologna', 'borussia dortmund', 'cagliari', 'celta vigo',
  'chivas', 'corinthians', 'cruz azul', 'dortmund', 'eintracht frankfurt',
  'espanyol', 'fenerbahce', 'feyenoord', 'fiorentina', 'flamengo', 'freiburg',
  'galatasaray', 'genoa', 'getafe', 'girona', 'guadalajara', 'hellas verona',
  'inter', 'inter miami', 'inter milan', 'juventus', 'la galaxy', 'lafc',
  'lazio', 'lecce', 'leverkusen', 'lille', 'lyon', 'mainz', 'mallorca',
  'marseille', 'milan', 'monaco', 'napoli', 'osasuna', 'palmeiras',
  'paris saint germain', 'parma', 'porto', 'psg', 'psv', 'rayo vallecano',
  'rb leipzig', 'real betis', 'real madrid', 'real sociedad', 'river plate',
  'roma', 'sevilla', 'sporting cp', 'stuttgart', 'torino', 'udinese',
  'union berlin', 'valencia', 'villarreal', 'werder bremen', 'wolfsburg',
};
