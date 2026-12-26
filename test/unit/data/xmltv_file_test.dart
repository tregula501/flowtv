import 'dart:convert';
import 'dart:io';

import 'package:flowtv/core/errors/exceptions.dart';
import 'package:flowtv/data/datasources/remote/xmltv_parser.dart';
import 'package:flutter_test/flutter_test.dart';

String programme(String channel, String start, String stop, String title) =>
    '<programme channel="$channel" start="$start +0000" stop="$stop +0000">'
    '<title>$title</title><desc>About <b>it</b> &amp; more</desc>'
    '<icon src="http://i/$channel.png"/></programme>\n';

void main() {
  late Directory dir;
  final parser = XmltvParser();

  setUp(() async => dir = await Directory.systemTemp.createTemp('xmltv_test'));
  tearDown(() => dir.delete(recursive: true));

  Future<File> write(List<int> bytes) =>
      File('${dir.path}/guide').writeAsBytes(bytes);

  final guide = '<?xml version="1.0"?><tv>\n'
      '<channel id="a"><display-name>A</display-name></channel>\n'
      '${programme('a', '20300101100000', '20300101110000', 'Wanted')}'
      '${programme('b', '20300101100000', '20300101110000', 'Other channel')}'
      '${programme('a', '20200101100000', '20200101110000', 'Long over')}'
      '${programme('a', '20300101110000', '20300101120000', 'Émission')}'
      '</tv>';

  test('reads a file the same way as a string', () async {
    final fromFile = await parser.parseFile(await write(utf8.encode(guide)));
    final fromString = await parser.parseContent(guide);
    String show(XmltvProgram p) =>
        [p.channelId, p.title, p.description, p.startTime, p.iconUrl].join('|');
    expect(fromFile.programs.map(show), fromString.programs.map(show));
    expect(fromFile.programs, hasLength(4));
  });

  test('keeps only the wanted channels and programs that are not over',
      () async {
    final result = await parser.parseFile(
      await write(utf8.encode(guide)),
      filter: (channelIds: {'a'}, endsAfter: DateTime.utc(2026)),
    );
    expect(result.programs.map((p) => p.title), ['Wanted', 'Émission']);
    expect(result.programs.first.iconUrl, 'http://i/a.png');
  });

  test('reads a gzipped guide', () async {
    final result =
        await parser.parseFile(await write(gzip.encode(utf8.encode(guide))));
    expect(result.programs, hasLength(4));
  });

  test('a guide larger than one read is not cut or garbled', () async {
    final many = StringBuffer('<tv>');
    for (var i = 0; i < 5000; i++) {
      many.write(programme(
          'ch${i % 50}', '20300101100000', '20300101110000', 'Émission $i'));
    }
    many.write('</tv>');
    final result =
        await parser.parseFile(await write(utf8.encode(many.toString())));
    expect(result.programs, hasLength(5000));
    for (var i = 0; i < 5000; i++) {
      expect(result.programs[i].title, 'Émission $i');
    }
  });

  test('entities are read correctly wherever the file is cut', () async {
    // Reads are 64 KB. Shift the content byte by byte across a border.
    for (var shift = 0; shift < 8; shift++) {
      final text = '<tv>${' ' * (65536 - 175 + shift)}'
          '${programme('a', '20300101100000', '20300101110000', 'Tom &amp; Jerry &#233; &lt;3')}'
          '</tv>';
      final result = await parser.parseFile(await write(utf8.encode(text)));
      expect(result.programs.single.title, 'Tom & Jerry é <3');
    }
  });

  test('reads titles in CDATA', () async {
    final result = await parser.parseFile(await write(utf8.encode(
        '<tv><programme channel="a" start="20300101100000 +0000" '
        'stop="20300101110000 +0000"><title><![CDATA[Tom & Jerry]]></title>'
        '</programme></tv>')));
    expect(result.programs.single.title, 'Tom & Jerry');
  });

  test('keeps repeated elements apart', () async {
    final result = await parser.parseFile(await write(utf8.encode(
        '<tv><programme channel="a" start="20300101100000 +0000" '
        'stop="20300101110000 +0000">'
        '<title lang="en">Film</title><title lang="de">Kino</title>'
        '<desc>One</desc><desc>Two</desc>'
        '<category>Movie</category><category>Drama</category>'
        '<episode-num system="xmltv_ns">0.1.</episode-num>'
        '<episode-num system="onscreen">S1 E2</episode-num>'
        '</programme></tv>')));
    final program = result.programs.single;
    expect(program.title, 'Film');
    expect(program.description, 'One');
    expect(program.category, 'Movie, Drama');
    expect(program.episode, 'S1 E2');
  });

  test('gives up quickly on broken markup', () async {
    final text = '<tv>${programme('a', '20300101100000', '20300101110000', 'x')}'
        '<programme><title>Goals < 3</title></programme>'
        '${programme('a', '20300101100000', '20300101110000', 'y') * 60000}</tv>';
    final file = await write(utf8.encode(text));
    final watch = Stopwatch()..start();
    await expectLater(
        parser.parseFile(file), throwsA(isA<EpgParseException>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('rejects a file that is not a guide', () async {
    expect(parser.parseFile(await write(utf8.encode('<html></html>'))),
        throwsA(isA<EpgParseException>()));
  });
}
