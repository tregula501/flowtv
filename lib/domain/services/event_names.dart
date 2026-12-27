import '../entities/sport_event.dart';
import 'event_times.dart';
import 'team_names.dart';

/// What the name of a channel says about the event it shows.
class ListedEvent {
  const ListedEvent({
    required this.league,
    required this.title,
    this.teams = const [],
    this.isHomeKnown = false,
    this.isWomens = false,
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

  /// Whether it says that women play. Only for college basketball: elsewhere
  /// they have leagues of their own, or it is part of the names of the teams.
  final bool isWomens;

  /// In UTC. Null if the name has a time, but no date.
  final DateTime? start;

  /// Only a few names have it.
  final DateTime? end;

  /// The start time as minutes since midnight, US Eastern, if there is no date.
  /// More than a day's worth if it is past midnight there.
  final int? clock;

  /// The name the channel has every day: "NBA 01".
  final String slot;

  /// Whose broadcast it is: "Wizards", "Home", "Away", "National". Or its
  /// language: "Español".
  final String? feed;
}

/// No name is this long. What is longer is not worth the time to read it.
const _longestName = 300;

/// Names of channels that show nothing right now.
final _idle = RegExp(
  r'\bno (scheduled |live )?(events?|match(es)?|games?|court)\b'
  r'|\b(events?|match|game) tba\b|\boffline\b|\breplay available\b'
  r'|\bsin eventos?\b|\bkein (event|spiel)\b'
  // Parked in the far future: "(2097 11 30 09:00:05)".
  r'|\(20[5-9]\d \d\d \d\d ',
  caseSensitive: false,
);

/// Whether [name] is that of a channel that is only used for single events, but
/// has none at the moment: "NFL 71: No Event Scheduled", "MLB 62 :".
///
/// Regular channels can have a number as well: "BBC 1" is not one of these. If
/// there is only a number to go by, a channel with a [guideId] is a regular
/// one: the TV guide has no use for the others.
bool isIdleSlot(String name, {String? guideId}) {
  if (name.length > _longestName) return false;
  if (_idle.hasMatch(name)) return true;
  final slot = _bareSlot.firstMatch(_plainText(name));
  if (slot == null) return false;
  if (slot[1] != null || slot[3] != null) return true;
  return _isEmpty(guideId) && _eventSlot.hasMatch(slot[2]!);
}

bool _isEmpty(String? guideId) => guideId == null || guideId.isEmpty;

/// ":NBA 79", "Arena 03:", "Arena+ 02 |", "UFC 71"
final _bareSlot = RegExp(
  r'^(:)?\s?([\p{L}\p{N}_+() /-]{1,30}?\s?\d{1,3}\)?)'
  r'\s?([:|]\s?(?:TB[AD]|N/?A|-)?)?$',
  caseSensitive: false,
  unicode: true,
);

/// Whether a channel called [name] is only used for single events, by the way it
/// is counted: "NFL 17: Eagles vs Texans", "LIVE EVENT 26 Main Stage". Not every
/// one of them can be told from its name. For [guideId] see [isIdleSlot].
bool isEventChannel(String name, {String? guideId}) {
  if (isIdleSlot(name, guideId: guideId)) return true;
  if (name.length > _longestName || !_isEmpty(guideId)) return false;
  final text = _plainText(name).replaceFirst(_decoration, '');
  final slot = _firstNumber.firstMatch(text);
  return slot != null && _eventSlot.hasMatch(slot[0]!);
}

final _firstNumber = RegExp(
  r'^\(?\p{L}[\p{L}_+ ()-]{0,30}?\d{1,3}\)?(?=\s|[:|]|$)',
  caseSensitive: false,
  unicode: true,
);

/// A channel that is there for single events. They are counted with two or
/// three digits, "Arena 03" and "NCAAF 001", or the name says it. "Sky Sports
/// Main Event 1" is a regular channel.
final _eventSlot = RegExp(
  r'(?:^|\D)0\d{1,2}\)?$|\+\s?\d{2,3}\)?$'
  r'|\b(?:NFL|W?NBA|NHL|MLB|MiLB|NCAA[A-Z]?|CFB|CBB|EPL|UFC|PPV'
  r'|(?<!\bMain )Events?|Game'
  r'|Match|Fixtures)\s?(?:4K\s?)?\d{1,3}\)?$',
  caseSensitive: false,
);

/// "ABC 13" and "Channel 10" have two digits, and are regular channels.
final _regularSlot = RegExp(
  r'\b(?:ABC|CBS|NBC|FOX|CW|PBS|CTV|News|Channel|Canal|Kanal|TV|Radio)\b',
  caseSensitive: false,
);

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
  // Most names are those of regular channels, and end here.
  if (name.length > _longestName || !mayHaveTime(name)) return null;
  if (_idle.hasMatch(name) || name.contains('24/7')) return null;

  // Take the time out first. What is left is easier to read.
  final time = findTime(_plainText(name));
  if (time == null) return null;
  var text = time.rest
      .replaceAll(_spaces, ' ')
      .trim()
      .replaceFirst(_decoration, '');

  String? feed;
  text = text.replaceFirstMapped(_feedInBrackets, (match) {
    feed = match[1]!.trim();
    return ' ';
  }).replaceFirstMapped(_feedInBars, (match) {
    feed = match[1]!.trim();
    return ' | ';
  }).replaceFirstMapped(_language, (match) {
    feed ??= _tidyCase(match[1]!);
    return ' ';
  });

  // Where the channel belongs, in front or behind.
  var slot = '';
  text = text.replaceFirstMapped(_slotBehind, (match) {
    slot = match[1]!;
    return ' ';
  }).trim();
  var kind = '';
  if (_slotInFront.firstMatch(text) case final match?) {
    final found = (match[1] ?? match[2])!;
    final rest = text.substring(match.end);
    if (_isSlot(found, rest, isLoose: !match[0]!.contains(_firmEnd))) {
      kind = found;
      if (slot.isEmpty) slot = kind;
      text = rest;
    }
  }
  slot = slot
      .replaceAll(_slotNoise, ' ')
      .replaceAll(_spaces, ' ')
      .trim()
      .replaceFirst(_country, '')
      .replaceFirst(_liveBehind, '');

  final parts = [
    for (final part in text.split(_separators))
      if (_trim(part) case final String part when part.isNotEmpty) part,
  ];
  if (parts.isEmpty) return null;

  // What the channel says about itself counts more than its category.
  final first = parts.first;
  final mentions = [
    ?_leagueOf('$kind $slot'),
    if (parts.length > 1 && !_versus.hasMatch(first)) ?_leagueOf(first),
    ?_onlyLeagueOf(group ?? ''),
  ];
  final named = mentions.where((mention) => !mention.isVague).firstOrNull ??
      mentions.firstOrNull;

  // The part that says who plays.
  _Game? game;
  for (final part in parts.reversed) {
    game = _gameIn(part, named?.league);
    if (game != null) break;
  }
  final teams = game?.teams ?? const <String>[];
  if (teams.isNotEmpty && teams.every(_unknownTeam.hasMatch)) return null;

  final League league;
  final String title;
  if (game != null) {
    // "Football" is another game to some, and all kinds are pay-per-view.
    final isSure = named != null && !named.isVague;
    league = (isSure ? null : leagueOfTeams(teams.first, teams.last)) ??
        named?.league ??
        League.other;
    title = '${teams.first} vs ${teams.last}';
  } else {
    league = named?.league ??
        (_leagueOf(parts.join(' '))?.league == League.fights
            ? League.fights
            : League.other);
    // Without a game it takes more to tell an event from a regular channel that
    // says what is on, or from "Last update: 12/26 8:00 PM".
    final isForEvents = _eventSlot.hasMatch(slot) ||
        _severalDigits.hasMatch(slot) && !_regularSlot.hasMatch(slot);
    if (!isForEvents && league != League.fights) return null;
    final show = _tidyCase(parts.join(', ')).replaceAll(' :', ':');
    if (show.length < 3) return null;
    // The slot of "UFC 336: Prelims" is part of the name.
    title = _numberedShow.hasMatch(slot) ? '$slot: $show' : show;
  }

  final start = time.startIn(league, now);
  final clock = !time.isDated && game != null && _hasHomeTeams(league)
      ? time.easternClock
      : null;
  // It could be any day, in any zone.
  if (start == null && clock == null) return null;

  return ListedEvent(
    league: league,
    title: title,
    teams: teams,
    isHomeKnown: game?.isHomeKnown ?? false,
    isWomens: league == League.ncaab &&
        (isAboutWomen(name) ||
            !_men.hasMatch(name) && isAboutWomen(group ?? '')),
    start: start,
    end: time.end,
    clock: clock,
    slot: slot,
    feed: feed,
  );
}

/// [name] in one line, without symbols, emoji and invisible characters.
String _plainText(String name) {
  final text = _beyondAscii.hasMatch(name)
      ? name
          .replaceAll(_invisible, '')
          .replaceAll(_bars, '|')
          .replaceAll(_symbols, ' ')
      : name;
  return text.replaceAll(_spaces, ' ').trim();
}

final _beyondAscii = RegExp(r'[^\x00-\x7f]');
final _invisible = RegExp(r'[\p{Cf}\u{FE0F}]', unicode: true);
final _bars = RegExp('[│┃❘❙｜]');
final _symbols = RegExp(r'[\p{So}\u{1F3FB}-\u{1F3FF}]', unicode: true);
final _spaces = RegExp(r'\s+');
final _separators = RegExp(r'\s*(?:[|•]|//)\s*');
final _digit = RegExp(r'\d');
final _severalDigits = RegExp(r'\d\d\)?$');

/// In front of everything else: "US: ", "[UK] ", "LIVE: ", "| ".
final _decoration = RegExp(
  r'^(?:[|*=~:.–—-]\s*'
  r'|[\[(|]?(?:USA?|UK|CAN?|AU|NZ|IE|MX|LAT|EN)[\])]?\s?[|:]\s*'
  r'|[\[(](?:USA?|UK|CAN?|AU|NZ|IE|MX|LAT|EN|LIVE)[\])]\s*'
  r'|LIVE(?: NOW)?\s?[|:!–-]\s*)+',
  caseSensitive: false,
);
final _country = RegExp(r'^USA? (?=\S)');
final _liveBehind = RegExp(r'\s+LIVE$', caseSensitive: false);

/// "vs" and "@" say more than "x" does.
final _versus =
    RegExp(r'\s(?:vs?\.?|@)\s|\s(?:vs\.|@)(?=\S)', caseSensitive: false);
final _cross = RegExp(r'\sx\s', caseSensitive: false);
final _at = RegExp(r'\sat\s', caseSensitive: false);
final _dash = RegExp(r'\s[-–—]\s');

final _feedInBrackets = RegExp(
  r'[\[(](Home|Away|[^\])]{1,40}?(?= (?:Feed|Stream|Broadcast)))'
  r'(?: (?:Feed|Stream|Broadcast))?[\])]',
  caseSensitive: false,
);
final _feedInBars = RegExp(
    r'\|\s*(Home|Away|National) (?:Stream|Feed)\s*(?:\||$)',
    caseSensitive: false);

/// "(ESPAÑOL)", "(ENGLISH DUBBING)"
final _language = RegExp(
  r'[\[(]((?:Español|Spanish|English|Français|French|Portugu[eê]se|Português'
  r'|Deutsch|German|Italiano?|Korean|Japanese|Arabic|Russian|Polish)'
  r'(?: \p{L}{1,12})?)[\])]',
  caseSensitive: false,
  unicode: true,
);

/// ":NBA 01" at the end.
final _slotBehind = RegExp(
  r'\s:(\p{L}[\p{L}\p{N}_+ ]{0,30}?\s?\d{1,3})\s*$',
  unicode: true,
);

/// "NBA 01:", "NFL | 13", "Football Event 05:", "US (UFC 03) |", "NCAAM:",
/// "NFL 05 - ", or a league right in front of a game: "NFL 05 Bears".
final _slotInFront = RegExp(
  r"^(\(?\p{L}[\p{L}\p{N}_+&.'/ -]{0,30}?(?:\(\p{L}[\p{L}\p{N}_+ ]{0,20}\)|\))?"
  r'(?:\s?\|)?\s?(?:\d{1,4}|4k)?\)?)\s?'
  r'(?:[:|]|[-–—](?=\s)|(?<=\|\s?(?:\d{1,3}|4k))\s)\s?'
  r'|^((?:NFL|W?NBA|NHL|MLB|MiLB|NCAA[BFMW]|CFB|CBB|EPL|UFC)(?: ?\d{1,3})?) (?=\D)',
  caseSensitive: false,
  unicode: true,
);
final _firmEnd = RegExp(r'[:|]');
final _slotNoise = RegExp(r'[|()]');
final _numberedShow = RegExp(r'^UFC \d{3}$', caseSensitive: false);

/// Whether [text], at the start of a name, is where the channel belongs, and
/// not part of the event in [rest]. [isLoose] if no colon or bar divides them.
bool _isSlot(String text, String rest, {required bool isLoose}) {
  if (_versus.hasMatch(text)) return false; // "Rams vs 49ers: Week 17"
  final isGame = _versus.hasMatch(rest) || _at.hasMatch(rest);
  final league = _leagueOf(text)?.league;
  if (text.contains(_digit)) {
    // "Schalke 04 - Dortmund" is a game.
    return !isLoose || isGame || league != null;
  }
  // "Highlight Show: Canadian Open" is all title.
  return text.length <= 6 && !isLoose ||
      isGame && league != null && league != League.other;
}

final _edgeStart = RegExp(r'^(?:[\s:@,;()\[\]/–—-]|(?:SNF|MNF|TNF)\s)+');
final _edgeEnd = RegExp(
  r'(?:[\s:@,;(\[/–—-]|\s(?:at|on|from|live|HD|FHD|UHD|4K|HEVC|\d\d ?FPS))+$',
  caseSensitive: false,
);

/// [part] without what is left over at its ends when the time is gone.
String _trim(String part) {
  var text = part.replaceAll(_spaces, ' ').replaceFirst(_edgeEnd, '').trim();
  // Brackets that belong together stay: "(Women) Arsenal", "Miami (OH)".
  if (!(text.startsWith('(') && text.contains(')'))) {
    text = text.replaceFirst(_edgeStart, '');
  }
  return text.endsWith(')') && !text.contains('(')
      ? text.substring(0, text.length - 1).trim()
      : text;
}

// ---------------------------------------------------------------------------
// Teams
// ---------------------------------------------------------------------------

typedef _Game = ({List<String> teams, bool isHomeKnown});

/// Who plays according to [part], or null if it is not about a game.
_Game? _gameIn(String part, League? league) {
  _Game? split(RegExp pattern) {
    final match = pattern.firstMatch(part);
    if (match == null) return null;
    final first = _team(part.substring(0, match.start), league, isFirst: true);
    final second = _team(part.substring(match.end), league, isFirst: false);
    if (first.isEmpty || second.isEmpty) return null;
    final word = match[0]!.trim().toLowerCase();
    return (teams: [first, second], isHomeKnown: word == '@' || word == 'at');
  }

  if (split(_versus) ?? split(_cross) case final game?) return game;
  if (_hasHomeTeams(league)) return split(_at);
  // Elsewhere "at" and a dash only mean a game between teams we know.
  for (final pattern in [
    if (league == null) _at,
    if (league == null || league == League.soccer) _dash,
  ]) {
    if (split(pattern) case final game?
        when leagueOfTeams(game.teams.first, game.teams.last) != null) {
      return game;
    }
  }
  return null;
}

/// A team as written, without what does not belong to its name.
String _team(String text, League? league, {required bool isFirst}) {
  var team = text;
  // "Italy, Serie B: Modena FC", and "Arsenal: Matchday 5" at the other end.
  for (final mark in [': ', ' - ', ' – ', if (!isFirst) ' @ ']) {
    final at = isFirst ? team.lastIndexOf(mark) : team.indexOf(mark);
    if (at == -1) continue;
    team = isFirst ? team.substring(at + mark.length) : team.substring(0, at);
  }
  final isCollege = league == League.ncaaf || league == League.ncaab;
  team = team.replaceAllMapped(_brackets, (match) {
    final note = match[1]!.toUpperCase();
    final isPartOfName =
        _squad.hasMatch(note) || isCollege && _states.contains(note);
    return isPartOfName ? ' ($note) ' : ' ';
  });
  return _tidyCase(_trim(
    team
        .replaceAll(_spaces, ' ')
        .trim()
        .replaceFirst(_rank, '')
        .replaceFirst(_round, ''),
  ));
}

final _brackets = RegExp(r'[(\[]([^)\]]*)[)\]]?');
final _rank = RegExp(r'^(?:#|No\. ?)\d{1,2}\s');
final _round = RegExp(
    r'^(?:(?:Week|Game|Round|Matchday|Day) \d{1,2}|NFL|W?NBA|NHL|MLB)\s(?=\S)',
    caseSensitive: false);

/// If neither is known, it is not worth showing.
final _unknownTeam =
    RegExp(r'^(?:TB[ACD]|\?+|(?:Winner|Loser)\b.*)$', caseSensitive: false);

/// Whether [text] says that women play: "NCAAW 01", "Duke (W)", "College
/// Women's Basketball". Not if it names the men as well.
bool isAboutWomen(String text) =>
    _women.hasMatch(text) && !_men.hasMatch(text);

final _women = RegExp(
  r'\b(?:wom[ae]n|ladies|NCAA ?W(?:BB?)?(?![a-z])|WCBB)|[\[(]W[\])]',
  caseSensitive: false,
);
final _men = RegExp(
  r'\b(?:men\b|NCAA ?M(?:BB?)?(?![a-z]))|[\[(]M[\])]',
  caseSensitive: false,
);

/// Women, reserves, juniors.
final _squad = RegExp(r'^(?:W|B|II|U\d\d)$');

/// Colleges of the same name are told apart by their state: "Miami (OH)".
const _states = {
  'AL', 'AK', 'AZ', 'AR', 'CA', 'CO', 'CT', 'DE', 'DC', 'FL', 'GA', 'HI', //
  'ID', 'IL', 'IN', 'IA', 'KS', 'KY', 'LA', 'ME', 'MD', 'MA', 'MI', 'MN',
  'MS', 'MO', 'MT', 'NE', 'NV', 'NH', 'NJ', 'NM', 'NY', 'NC', 'ND', 'OH',
  'OK', 'OR', 'PA', 'RI', 'SC', 'SD', 'TN', 'TX', 'UT', 'VT', 'VA', 'WA',
  'WV', 'WI', 'WY',
};

// ---------------------------------------------------------------------------
// League
// ---------------------------------------------------------------------------

/// Whether "Bears at Packers" is how this league writes a game. Elsewhere "at"
/// is just a word.
bool _hasHomeTeams(League? league) => switch (league) {
      null || League.soccer || League.fights || League.other => false,
      _ => true,
    };

/// A league that a text names. The vague words can mean something else.
typedef _Mention = ({League league, bool isVague});

/// From the most specific to the least: "College Football" is not "Football",
/// and a Premiership is also one of rugby.
const _leagueWords = [
  (League.wnba, false, 'WNBA'),
  (League.ncaaf, false, 'NCAAF|NCAA ?FB|CFB|CFP|(?:College|NCAA) Football'),
  (
    League.ncaab,
    false,
    'NCAA ?[BMW]|NCAA ?[MW]BB?|W?CBB|March Madness'
        "|(?:College|NCAA)(?: (?:Men|Women)'?s)? Basketball"
  ),
  (League.other, false, 'G[ -]League'),
  (League.nfl, false, 'NFL'),
  (League.nba, false, 'NBA(?:LP)?'),
  (League.nhl, false, 'NHL'),
  (League.mlb, false, 'MLB|MiLB'),
  (
    League.other,
    false,
    'Rugby|Cricket|Tennis|ATP|WTA|Golf|PGA|LIV|Darts|PDC|Snooker|Handball'
        '|Volleyball|Lacrosse|Softball|AHL|KHL|AFL|NRL|CFL|UFL|PRL|Gallagher'
        '|F1|Formula|NASCAR|IndyCar|MotoGP|Rally|Euroleague|Eurocup|ACB'
        '|(?:College|NCAA) (?:Baseball|Hockey|Soccer)'
  ),
  (
    League.fights,
    false,
    // On Boxing Day there is much else.
    'UFC|MMA|PFL|DWCS|Boxing(?! Day)|WWE|AEW|Fights?|Bellator'
  ),
  (League.fights, true, r'PPV\s?\d+'),
  (
    League.soccer,
    false,
    'EPL|EFL|SPFL|MLS|NWSL|UEFA|FIFA|Soccer|Premier League|Premiership'
        '|La ?Liga|Liga|Liga ?MX|Serie [AB]|Ligue ?[12]?|Bundesliga|Eredivisie'
        '|Champions League|Europa League|FA Cup|Copa|Libertadores'
        '|Sudamericana|Scottish Prem|F[uú]tbol'
  ),
  (League.soccer, true, 'Football'),
];

final _leaguePatterns = [
  for (final (league, isVague, words) in _leagueWords)
    // Not \b, which would end a word in front of an accent.
    (
      (league: league, isVague: isVague),
      RegExp('(?<![\\p{L}\\p{N}])(?:$words)(?![\\p{L}\\p{N}])',
          caseSensitive: false, unicode: true)
    ),
];

_Mention? _leagueOf(String text) {
  for (final (mention, pattern) in _leaguePatterns) {
    if (pattern.hasMatch(text)) return mention;
  }
  return null;
}

/// The league that [text] is about, or null if it does not name one.
League? leagueNamedIn(String text) => switch (_leagueOf(text)) {
      (:final league, isVague: false) => league,
      _ => null,
    };

/// The league of a category, or null for "NBA, NHL and NFL".
_Mention? _onlyLeagueOf(String group) {
  if (group.isEmpty) return null;
  final found = {
    for (final (mention, pattern) in _leaguePatterns)
      if (pattern.hasMatch(group)) mention,
  };
  // "NCAA Football" is not "Football".
  final sure = found.where((mention) => !mention.isVague).toSet();
  final left = sure.isEmpty ? found : sure;
  return left.length == 1 ? left.single : null;
}

// ---------------------------------------------------------------------------
// Capitals
// ---------------------------------------------------------------------------

/// Written in capitals because it is an abbreviation, not because all is.
const _abbreviations = {
  'AEW', 'AFC', 'AIC', 'APFC', 'BYU', 'DWCS', 'ETSU', 'FAU', 'FC', 'FIU', //
  'FL', 'IFL', 'II', 'III', 'IUPUI', 'IV', 'LIU', 'MMA', 'NC', 'NCAA', 'NE',
  'NJIT', 'OH', 'QPR', 'SC', 'SE', 'SEMO', 'SFA', 'SIU', 'SIUE', 'TV', 'UAB',
  'UAE', 'UCLA', 'UIC', 'UIW', 'UL', 'UMKC', 'UNI', 'UNO', 'URI', 'USA', 'UT',
  'UTA', 'UTEP', 'UTSA', 'VA', 'WWE',
};

/// Universities that write themselves with small letters after the U.
const _universities = {
  'UALBANY': 'UAlbany', 'UCONN': 'UConn', 'UMASS': 'UMass', //
};

/// "OKLAHOMA ST" becomes "Oklahoma St". Text that is not all capitals stays.
String _tidyCase(String text) {
  if (text != text.toUpperCase() || text == text.toLowerCase()) return text;
  return text.replaceAllMapped(_capitals, (match) {
    final word = match[0]!;
    final before = match.start == 0 ? '' : text[match.start - 1];
    final after = match.end == text.length ? '' : text[match.end];
    // "MARY'S" and "N'WESTERN", but "O'NEILL"
    if (before == "'") {
      return word.length == 1 || !_nameStart.hasMatch(text.substring(0, match.start))
          ? word.toLowerCase()
          : _capitalize(word);
    }
    if (word.length == 1) return word;
    if (_digit.hasMatch(before)) return word.toLowerCase(); // "49ERS"
    // "TEXAS A&M", "UNION (KY)", "MIAMI OH"
    final isState = _states.contains(word) &&
        (before == '(' || before == ' ' && after.isEmpty);
    if (isState || before == '&' || after == '&') return word;
    return _universities[word] ??
        (_isAbbreviation(word) ? word : _capitalize(word));
  });
}

final _nameStart = RegExp(r"\b[ODL]'$");
final _capitals = RegExp(r'\p{Lu}+', unicode: true);

String _capitalize(String word) {
  if (word.length > 3 && word.startsWith('MC')) {
    return 'Mc${word[2]}${word.substring(3).toLowerCase()}';
  }
  return word[0] + word.substring(1).toLowerCase();
}

bool _isAbbreviation(String word) {
  if (_abbreviations.contains(word)) return true;
  if (_shortWords.contains(word)) return false;
  return word.length <= 4 && !word.contains(_vowel) || _university.hasMatch(word);
}

const _shortWords = {'ST', 'FT', 'MT', 'JR', 'SR', 'DR', 'UTD', 'UFF'};
final _vowel = RegExp('[AEIOUYÀ-Ý]');

/// "UCSB", "LMU"
final _university = RegExp(r'^U[B-DF-HJ-NP-TV-XZ]{1,4}$|^[B-DF-HJ-NP-TV-XZ]{1,3}U$');
