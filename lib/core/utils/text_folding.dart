/// Reduce [text] to what matters when comparing names: lower case, no accents,
/// single spaces, and nothing but letters and digits.
///
/// "Montréal Canadiens" and "MONTREAL  CANADIENS" become the same.
String foldText(String text) {
  final folded = StringBuffer();
  var pendingSpace = false;
  for (final rune in text.toLowerCase().runes) {
    if (rune < 0x80) {
      // By far the most, and quick to decide.
      if (rune == 0x27) continue; // the apostrophe in "Int'l"
      final isWord =
          rune >= 0x61 && rune <= 0x7a || rune >= 0x30 && rune <= 0x39;
      if (!isWord) {
        pendingSpace = folded.isNotEmpty;
        continue;
      }
      if (pendingSpace) folded.writeCharCode(0x20);
      pendingSpace = false;
      folded.writeCharCode(rune);
      continue;
    }
    final char = String.fromCharCode(rune);
    final letters = _plain[char] ?? char;
    if (letters == '’') continue;
    final isWord = _wordCharacter.hasMatch(letters);
    if (!isWord) {
      pendingSpace = folded.isNotEmpty;
      continue;
    }
    if (pendingSpace) folded.write(' ');
    pendingSpace = false;
    folded.write(letters);
  }
  return folded.toString();
}

final _wordCharacter = RegExp(r'[\p{L}\p{N}]', unicode: true);

final Map<String, String> _plain = {
  for (final MapEntry(key: plain, value: accented) in const {
    'a': 'àáâãäåāă',
    'ae': 'æ',
    'c': 'çćč',
    'd': 'ďđ',
    'e': 'èéêëēėęě',
    'g': 'ğ',
    'i': 'ìíîïīı',
    'l': 'ł',
    'n': 'ñńň',
    'o': 'òóôõöøō',
    'oe': 'œ',
    'r': 'ř',
    's': 'śšşș',
    'ss': 'ß',
    't': 'ťțţ',
    'u': 'ùúûüūů',
    'y': 'ýÿ',
    'z': 'źżž',
  }.entries)
    for (final char in accented.split('')) char: plain,
};
