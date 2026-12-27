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
      if (rune == 0x27 || rune == 0x60) continue; // the apostrophe in "Int'l"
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
    if (_partOfWord.hasMatch(letters)) continue;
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

/// Other apostrophes, accents that are stored apart from their letter, and
/// characters without a shape, such as the ones that set the writing direction.
final _partOfWord = RegExp(r'[‘’ʼ´\p{M}\p{Cf}]', unicode: true);

final Map<String, String> _plain = {
  for (final MapEntry(key: plain, value: accented) in const {
    'a': 'àáâãäåāăą',
    'ae': 'æ',
    'c': 'çćčċĉ',
    'd': 'ďđð',
    'e': 'èéêëēėęěĕ',
    'g': 'ğģġĝ',
    'h': 'ħĥ',
    'i': 'ìíîïīıįĭĩ',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'łľĺļ',
    'n': 'ñńňņ',
    'o': 'òóôõöøōőŏ',
    'oe': 'œ',
    'r': 'řŕŗ',
    's': 'śšşșŝ',
    'ss': 'ß',
    't': 'ťțţŧ',
    'th': 'þ',
    'u': 'ùúûüūůűųŭũ',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  }.entries)
    for (final char in accented.split('')) char: plain,
};
