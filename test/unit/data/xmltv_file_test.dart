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

  test('rejects a file that is not a guide', () async {
    expect(parser.parseFile(await write(utf8.encode('<html></html>'))),
        throwsA(isA<EpgParseException>()));
  });
}
