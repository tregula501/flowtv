import 'package:flowtv/core/utils/text_folding.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('case, accents and spaces do not matter', () {
    expect(foldText('Montréal Canadiens'), 'montreal canadiens');
    expect(foldText('  MONTREAL   CANADIENS '), 'montreal canadiens');
    expect(foldText('Atlético–Madrid (ESP)'), 'atletico madrid esp');
    expect(foldText('Beşiktaş Győr Łódź Ąžuolas'), 'besiktas gyor lodz azuolas');
    expect(foldText('Straße Ærø Œuvre'), 'strasse aero oeuvre');
  });

  test('accents that are stored on their own', () {
    expect(foldText('Montre\u0301al'), 'montreal');
    expect(foldText('İstanbul'), 'istanbul');
  });

  test('apostrophes do not divide a word', () {
    for (final mark in ["'", '’', '‘', '`', '´', 'ʼ']) {
      expect(foldText('Int${mark}l'), 'intl', reason: mark);
    }
  });

  test('other signs do', () {
    expect(foldText('A&M'), 'a m');
    expect(foldText('ESPN+ 12: Winston-Salem'), 'espn 12 winston salem');
  });

  test('other alphabets stay, symbols and emoji go', () {
    expect(foldText('Спартак ⚽ Москва'), 'спартак москва');
    expect(foldText('قناة 1'), 'قناة 1');
    expect(foldText('🏈 NFL 🔴'), 'nfl');
    expect(foldText('\u200fNFL\u200e 01'), 'nfl 01');
  });

  test('nothing in, nothing out', () {
    expect(foldText(''), '');
    expect(foldText(' - '), '');
  });
}
