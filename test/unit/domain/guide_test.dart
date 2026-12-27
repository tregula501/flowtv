import 'package:flowtv/domain/entities/guide.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/today_fixtures.dart';

void main() {
  group('a station', () {
    String nameOf(String channel) =>
        GuideStation(guideId: 'a', channels: [listedChannel(1, channel)]).name;

    test('is called what its channels have in common', () {
      for (final (channel, name) in const [
        ('US: Arena 1', 'Arena 1'),
        ('US: Arena 1*', 'Arena 1'),
        ('US Arena 1 (A)', 'Arena 1'),
        ('US (S) Arena 1 4K', 'Arena 1'),
        ('US Arena 1 (FHD) (S)', 'Arena 1'),
        ('(NZ) Arena 1 (UHD/4K) (D)', 'Arena 1'),
        ('UK FHD  Arena Main Events FHD', 'Arena Main Events'),
        ('UKFHD | Arena Racing  50FPS FHD', 'Arena Racing'),
        ('UK: Arena 1 50 fps', 'Arena 1'),
        ('Arena 1 HEVC 1080p', 'Arena 1'),
        ('Arena 1 H.265', 'Arena 1'),
      ]) {
        expect(nameOf(channel), name, reason: channel);
      }
    });

    test('keeps what is a part of its name', () {
      for (final name in const [
        'Channel 4',
        'Arena 24',
        'CBS 10 (WXYZ) Springfield',
        'Arena 3 (ESP)',
        'Arena (Event Only)',
        'Movies+',
        // The East and the West coast show the same three hours apart.
        'Movies (E)',
        'Movies (W)',
        'Studio 1080',
        'HD',
      ]) {
        expect(nameOf(name), name);
      }
      expect(nameOf('US: 4K'), isNotEmpty);
    });

    test('is not called something else after each visit', () {
      final plain = listedChannel(1, 'US: Arena');
      final other = listedChannel(2, 'US Arena 1 (A)',
          lastWatched: DateTime(2026, 12, 26));
      expect(GuideStation(guideId: 'a', channels: [plain, other]).name, 'Arena');
      expect(GuideStation(guideId: 'a', channels: [other, plain]).name, 'Arena');
      // A refresh of the playlist has put a new channel in front.
      final added = listedChannel(9, 'Arena Sports').copyWith(sortOrder: 0);
      expect(GuideStation(guideId: 'a', channels: [plain, added]).name,
          'Arena Sports');
      // Lists from before there was an order have only the ids.
      final first = plain.copyWith(sortOrder: 0);
      final second = other.copyWith(sortOrder: 0);
      expect(
          GuideStation(guideId: 'a', channels: [second, first]).name, 'Arena');
    });

    test('is a favorite if any of its channels is', () {
      final plain = listedChannel(1, 'Arena');
      final starred = listedChannel(2, 'Arena HD', isFavorite: true);
      expect(GuideStation(guideId: 'a', channels: [plain]).isFavorite, isFalse);
      expect(GuideStation(guideId: 'a', channels: [plain, starred]).isFavorite,
          isTrue);
    });

    test('is the same as long as its channels are', () {
      GuideStation station({bool isFavorite = false}) => GuideStation(
          guideId: 'a',
          channels: [listedChannel(1, 'Arena', isFavorite: isFavorite)]);
      expect(station(), station());
      expect(station().hashCode, station().hashCode);
      expect(station(), isNot(station(isFavorite: true)));
    });
  });

  group('a program', () {
    final end = testNow.add(const Duration(hours: 1));
    GuideEntry entry(String title, {bool hasGame = false}) => GuideEntry(
          program: testProgram('a', title, start: testNow, end: end),
          event: hasGame
              ? testEvent('Chicago Bears', 'Green Bay Packers', firstChannel: 1)
              : null,
        );

    test('has a title without the marks of the guide', () {
      for (final (written, title) in const [
        ('[LIVE]: NBA Basketball [NEW]', 'NBA Basketball'),
        ('Live: NFL Football', 'NFL Football'),
        ('New: Season Review', 'Season Review'),
        ('Sports Desk (New)', 'Sports Desk'),
        ('Sports Desk ᴺᵉʷ', 'Sports Desk'),
        ('NHL Hockey ᴸᶦᵛᵉ', 'NHL Hockey'),
        ('Live: ⚽ [EPL] Premier League [NEW]', 'Premier League'),
        ('The ⚽ [EPL] Premier League Show', 'The Premier League Show'),
        ('  Two\n words  ', 'Two words'),
      ]) {
        expect(entry(written).title, title, reason: written);
      }
    });

    test('but with everything that belongs to it', () {
      for (final title in const [
        'Live with the Neighbors',
        'Saturday Night Live',
        'New York Stories',
        'Pregame Live',
        'Movie [2024]',
        'Movie ★★★ [2024]',
        '9-1-1',
        '05',
        '[NEW]',
        'Live:',
      ]) {
        expect(entry(title).title, title);
      }
    });

    test('has a description without the marks of the guide', () {
      String? description(String? written) => GuideEntry(
            program: testProgram('a', 'A game',
                start: testNow, end: end, description: written),
          ).description;

      for (final (written, plain) in const [
        ('The Raiders visit the 🏈 [NFL] Titans.', 'The Raiders visit the Titans.'),
        ('⚽ [EPL] Arsenal at home.', 'Arsenal at home.'),
        ('🏎️ [F1] The last race.', 'The last race.'),
        ('[LIVE]: Two teams meet. [NEW]', 'Two teams meet.'),
        ('First part. [NEW]\n[LIVE] Second part.', 'First part. \nSecond part.'),
        (' \n', null),
        ('[NEW]', null),
        (null, null),
      ]) {
        expect(description(written), plain, reason: written);
      }
      for (final text in const [
        'Live: how a concert is made.',
        'He calls it "a [new] beginning".',
        'A film from the coast [2024]. ★★★ [PG]',
        'It is 20° [68°F] outside.',
        'What a night! 🎉',
        'First part.\n\nSecond part.',
      ]) {
        expect(description(text), text);
      }
    });

    test('is called by the game, and says what the guide calls it', () {
      final game = entry('Live: NFL Football', hasGame: true);
      expect(game.title, 'Bears at Packers');
      expect(game.programTitle, 'NFL Football');
      expect(entry('NFL Football').programTitle, isNull);
      // Twice the same would look like a mistake.
      expect(entry('BEARS at Packers [NEW]', hasGame: true).programTitle, isNull);
    });

    test('is on from its start until its end', () {
      final program = entry('News');
      expect(program.isOnAt(testNow), isTrue);
      expect(program.isOnAt(end.subtract(const Duration(seconds: 1))), isTrue);
      expect(program.isOnAt(end), isFalse);
      expect(program.isOnAt(testNow.subtract(const Duration(seconds: 1))),
          isFalse);
    });
  });
}
