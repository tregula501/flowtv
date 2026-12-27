import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/core/themes/flow_colors.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import 'package:flowtv/domain/entities/guide.dart';
import 'package:flowtv/domain/entities/sport_event.dart';
import 'package:flowtv/l10n/app_localizations.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/guide_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flowtv/presentation/widgets/common/app_error_view.dart';
import 'package:flowtv/presentation/widgets/common/skeleton.dart';
import 'package:flowtv/presentation/widgets/guide/grid_program.dart';
import 'package:flowtv/presentation/widgets/guide/grid_row.dart';
import 'package:flowtv/presentation/widgets/guide/grid_station.dart';
import 'package:flowtv/presentation/widgets/guide/grid_steps.dart';
import 'package:flowtv/presentation/widgets/guide/grid_strip.dart';
import 'package:flowtv/presentation/widgets/guide/guide_grid.dart';
import 'package:flowtv/presentation/widgets/today/your_channels.dart'
    show ChannelLogo;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../helpers/guide_view_fixtures.dart';
import '../helpers/today_fixtures.dart';

/// Seven minutes past eight on a Saturday evening.
final _now = testNow.add(const Duration(minutes: 7));

/// A clock that only moves when it is told to.
class _Clock extends NowNotifier {
  _Clock(this._start);

  final DateTime _start;

  @override
  DateTime build() => _start;

  void set(DateTime time) => state = time;
}

/// Selects the channel like the real one, without a player.
class _FakeWatchController extends Fake implements WatchController {
  _FakeWatchController(this._ref);

  final Ref _ref;
  final List<int> watched = [];

  @override
  bool get isBringingBack => false;

  @override
  Future<void> watch(Channel channel) async {
    watched.add(channel.id);
    _ref.read(currentChannelProvider.notifier).select(channel);
  }
}

/// The stations, to change them during a test.
class _Listed extends Notifier<List<GuideStation>> {
  _Listed(this._first);

  final List<GuideStation> _first;

  @override
  List<GuideStation> build() => _first;

  void set(List<GuideStation> stations) => state = stations;
}

final _listed = NotifierProvider<_Listed, List<GuideStation>>(
  () => _Listed(_stations),
);

class _Repository extends FakeEpgRepository {
  _Repository(super.programs);

  /// From when on it was read, each time.
  final asked = <DateTime>[];

  @override
  Future<Map<String, List<EpgProgram>>> getProgramsForTimeRange(
    DateTime from,
    DateTime to, {
    Duration atLeast = Duration.zero,
  }) {
    asked.add(from);
    return super.getProgramsForTimeRange(from, to, atLeast: atLeast);
  }
}

final _espn = testStation(10, 'ESPN', isFavorite: true);
final _news = testStation(20, 'City News', group: 'News');
final _movies = testStation(
  30,
  'Movie House Premiere East',
  others: ['Movie House Premiere East HD'],
);

/// More than fits on the screen, with a program every hour.
final _others = [
  for (var i = 4; i < 30; i++) testStation(10 * i, 'Station $i'),
];
final _stations = [_espn, _news, _movies, ..._others];

DateTime _at(int hour, [int minute = 0]) => DateTime(
      testNow.year,
      testNow.month,
      testNow.day,
      hour,
      minute,
    );

EpgProgram _program(
  GuideStation station,
  String title,
  DateTime start,
  DateTime end,
) =>
    testProgram(station.guideId, title, start: start, end: end);

Iterable<EpgProgram> _hourly(
  Iterable<GuideStation> stations, {
  required DateTime from,
  required int hours,
}) sync* {
  for (final station in stations) {
    for (var i = 0; i < hours; i++) {
      final start = from.add(Duration(hours: i));
      yield _program(
        station,
        'Show $i of ${station.name}',
        start,
        start.add(const Duration(hours: 1)),
      );
    }
  }
}

final _programs = [
  _program(_espn, 'Game Night', _at(18), _at(21)),
  _program(_espn, 'SportsCenter', _at(21), _at(22)),
  _program(_espn, 'Late Talk', _at(22), _at(23, 30)),
  _program(_news, 'Headlines', _at(19), _at(20)),
  _program(_news, 'City Report', _at(20), _at(20, 30)),
  _program(_news, 'Weather for the Week', _at(20, 30), _at(20, 40)),
  // Nothing from 8:40 to 10.
  _program(_news, 'Night News', _at(22), _at(24)),
  _program(_movies, 'The Long Movie', _at(14), _at(26)),
  ..._hourly(_others, from: _at(15), hours: 72),
];

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  double width = 1000,
  double height = 620,
  DateTime? now,
  List<GuideStation>? stations,
  List<EpgProgram>? programs,
  FakeEpgRepository? repository,
  List<SportEvent> events = const [],
  Duration length = const Duration(days: 3),
  double textScale = 1,
  ThemeData? theme,
  bool reduceMotion = false,
  TargetPlatform platform = TargetPlatform.android,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher
    ..textScaleFactorTestValue = textScale
    ..accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      watchControllerProvider.overrideWith(_FakeWatchController.new),
      playerControllerProvider.overrideWith(OnAirPlayer.new),
      nowProvider.overrideWith(() => _Clock(now ?? _now)),
      channelsProvider
          .overrideWith((ref) => Stream.value(channelsOf(stations ?? _stations))),
      sportEventsProvider.overrideWithValue(AsyncData(events)),
      _listed.overrideWith(() => _Listed(stations ?? _stations)),
      guideStationsProvider
          .overrideWith((ref) => AsyncData(ref.watch(_listed))),
      guideChangesProvider.overrideWith(FakeGuideChanges.new),
      epgRepositoryProvider.overrideWithValue(
        repository ?? FakeEpgRepository(programs ?? _programs),
      ),
      guideSpanProvider.overrideWith((ref) {
        final from = ref.watch(nowProvider.select((now) => now.subtract(
              Duration(minutes: now.minute % 30 + 30, seconds: now.second),
            )));
        return (from: from, to: from.add(length));
      }),
    ],
  );
  addTearDown(container.dispose);
  await _show(tester, container, const GuideGrid(),
      theme: theme, platform: platform);
  await tester.pump();
  return container;
}

Future<void> _show(
  WidgetTester tester,
  ProviderContainer container,
  Widget page, {
  ThemeData? theme,
  TargetPlatform platform = TargetPlatform.android,
}) =>
    tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: (theme ?? AppTheme.darkTheme).copyWith(platform: platform),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              // Where the toolbar is.
              TextButton(onPressed: () {}, child: const Text('Toolbar')),
              Expanded(child: page),
            ],
          ),
        ),
      ),
    ));

/// Until everything stands still.
Future<void> _settle(WidgetTester tester) =>
    tester.pumpAndSettle(const Duration(milliseconds: 20));

_Clock _clockOf(ProviderContainer container) =>
    container.read(nowProvider.notifier) as _Clock;

List<int> _watched(ProviderContainer container) =>
    (container.read(watchControllerProvider) as _FakeWatchController).watched;

Finder _block(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(GridBlock));

Finder _row(GuideStation station) => find.byKey(ValueKey(station.guideId));

final _infoButton = find.byTooltip('About this program');

/// The mouse, from outside of the table on.
Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  return mouse;
}

double _hourWidth(double width) => width < 900 ? 220 : 260;

double _stationWidth(double width) => width < 700 ? 112 : 188;

/// Where [time] is on the screen, going by the label of the current time.
double _xOf(
  WidgetTester tester,
  DateTime time, {
  DateTime? now,
  double width = 1000,
}) {
  final current = now ?? _now;
  final label = find.text(DateFormat.jm().format(current));
  return tester.getCenter(label).dx +
      time.difference(current).inSeconds / 3600 * _hourWidth(width);
}

/// The header and the rows show the same time at the same place, also in what
/// was painted. The texts are at the start of what can be seen of a program.
void _expectInStep(WidgetTester tester) {
  final label = tester.getTopLeft(find.text('8:30 PM')).dx - 8;
  final x = _xOf(tester, _at(20, 30));
  expect(label, moreOrLessEquals(x, epsilon: 0.1));

  for (final element in find.byType(GridBlock).evaluate()) {
    final block = element.renderObject! as RenderGridBlock;
    final entry = element.findAncestorWidgetOfExactType<GridProgram>()!.entry;
    final left = block.localToGlobal(Offset.zero).dx;
    expect(left, moreOrLessEquals(_xOf(tester, entry.start), epsilon: 0.1));

    // What is out of sight is not painted.
    if (left >= 1000 || left + block.size.width <= 188) continue;
    // ignore: invalid_use_of_protected_member
    final layer = block.layer! as OffsetLayer;
    expect(188 + layer.offset.dx, moreOrLessEquals(left, epsilon: 0.1));
    expect(
      block.child!.localToGlobal(Offset.zero).dx,
      moreOrLessEquals(max(left, 188), epsilon: 0.1),
    );
  }
}

void main() {
  group('Places', () {
    for (final width in [500.0, 700.0, 1000.0, 1600.0]) {
      testGuide('go by the clock at a width of $width', (tester) async {
        await _pump(tester, width: width);
        final stationWidth = _stationWidth(width);
        double xOf(DateTime time) => _xOf(tester, time, width: width);

        // The current time is close to the left, with the last hour.
        expect(xOf(_now), moreOrLessEquals(stationWidth + 80, epsilon: 0.1));
        for (final (title, start, end) in [
          ('Game Night', _at(18), _at(21)),
          ('City Report', _at(20), _at(20, 30)),
          ('Weather for the Week', _at(20, 30), _at(20, 40)),
          ('The Long Movie', _at(14), _at(26)),
        ]) {
          final block = tester.getRect(_block(title));
          expect(block.left, moreOrLessEquals(xOf(start), epsilon: 0.1));
          expect(block.right, moreOrLessEquals(xOf(end), epsilon: 0.1));
          expect(block.height, 64);
        }
        expect(tester.getSize(find.byType(GridStation).first),
            Size(stationWidth, 64));
        expect(
          tester.getTopLeft(find.text('8:30 PM')).dx,
          moreOrLessEquals(xOf(_at(20, 30)) + 8, epsilon: 0.1),
        );
        expect(find.text('Today'), findsOneWidget);
        // It would be below the current time.
        expect(find.text('8:00 PM'), findsNothing);
      });

      testGuide('have room for large texts at a width of $width',
          (tester) async {
        await _pump(tester, width: width, textScale: 1.5);
        final row = tester.getRect(_row(_espn));
        expect(row.height, greaterThan(64));
        for (final text in [
          find.text('Game Night'),
          find.text('6:00 PM to 9:00 PM'),
          find.descendant(of: _row(_espn), matching: find.text('ESPN')),
        ]) {
          final rect = tester.getRect(text);
          expect(rect.top, greaterThanOrEqualTo(row.top));
          expect(rect.bottom, lessThanOrEqualTo(row.bottom));
        }
      });
    }

    testGuide('a title stays in sight until its program is gone',
        (tester) async {
      await _pump(tester);
      final title = find.text('SportsCenter');
      final position = _timePosition(tester);
      final before = tester.getRect(title);
      expect(before.left,
          moreOrLessEquals(_xOf(tester, _at(21)) + 10, epsilon: 0.1));

      position.jumpTo(_offsetOf(tester, _at(21)) + 40);
      await tester.pump();
      expect(tester.getRect(title).left, 188 + 10);
      expect(tester.getRect(title).size, before.size);

      // 30 pixels of the program are left, and the title needs more.
      position.jumpTo(_offsetOf(tester, _at(22)) - 30);
      await tester.pump();
      expect(tester.getRect(title).left, 188 + 10);
      expect(tester.getRect(title).width, moreOrLessEquals(10, epsilon: 0.1));
      position.jumpTo(_offsetOf(tester, _at(22)) - 2);
      await tester.pump();

      position.jumpTo(_offsetOf(tester, _at(21)) - 20);
      await tester.pump();
      expect(tester.getRect(title).size, before.size);
      expect(tester.getRect(title).left,
          moreOrLessEquals(188 + 20 + 10, epsilon: 0.1));
    });

    testGuide('a program without room for its texts has them as a tooltip',
        (tester) async {
      await _pump(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(_block('Weather for the Week')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('Weather for the Week\n8:30 PM to 8:40 PM'),
        findsOneWidget,
      );
      await mouse.moveTo(tester.getCenter(find.text('The Long Movie')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('\n'), findsNothing);
      await mouse.removePointer();
    });

    testGuide('nor has one that the right edge cuts', (tester) async {
      // 504 pixels wide. There are 586 up to its end, and 438 up to the edge.
      const title = 'A title of thirty-six letters, yes!!';
      await _pump(tester, stations: [
        _espn
      ], programs: [
        _program(_espn, title, _at(21), _at(23, 30)),
      ]);
      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getTopLeft(_block(title)) + const Offset(9, 9));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('$title\n9:00 PM to 11:30 PM'), findsOneWidget);
    });

    for (final textScale in [1.0, 1.5]) {
      testGuide('names of one family can be told apart, texts x$textScale',
          (tester) async {
        // The font of the tests is much wider than any real one.
        final fonts = '${Platform.environment['FLUTTER_ROOT']}'
            '/bin/cache/artifacts/material_fonts';
        final font = File('$fonts/Roboto-Bold.ttf').readAsBytesSync();
        await (FontLoader('Real')
              ..addFont(Future.value(ByteData.sublistView(font))))
            .load();
        final theme = AppTheme.darkTheme;
        final stations = [
          for (final (i, name) in const [
            'NBC Sports Boston',
            'NBC Sports Chicago',
            'Sky Sports Main Event',
            'NFL Network',
          ].indexed)
            testStation(10 * i, name),
        ];
        await _pump(
          tester,
          width: 600,
          textScale: textScale,
          stations: stations,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Real'),
          ),
        );
        for (final station in stations) {
          final name = find.text(station.name);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: name, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: station.name);
          final row = tester.getRect(_row(station));
          expect(tester.getRect(name).bottom, lessThanOrEqualTo(row.bottom));
          expect(
            tester
                .getRect(find.descendant(
                  of: _row(station),
                  matching: find.byType(ChannelLogo),
                ))
                .top,
            greaterThanOrEqualTo(row.top),
          );
        }
      });
    }

    testGuide('the left edge does not make another time of one',
        (tester) async {
      await _pump(tester);
      final strip = find.ancestor(
        of: find.text('10:30 PM'),
        matching: find.byType(GridStrip),
      );
      bool isPainted(String label) =>
          tester.renderObject<RenderGridStrip>(strip).paintsChild(
                tester.renderObject(find.ancestor(
                  of: find.text(label),
                  matching: find.byType(GridSlot),
                )),
              );
      int painted() => find
          .descendant(of: strip, matching: find.byType(Text))
          .evaluate()
          .where((text) => isPainted((text.widget as Text).data!))
          .length;

      // Its text begins after 8 pixels.
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(20, 30)) + 7);
      await tester.pump();
      expect(isPainted('8:30 PM'), isTrue);
      expect(tester.renderObject(strip),
          paintsExactlyCountTimes(#drawParagraph, painted()));
      final before = painted();

      _timePosition(tester).jumpTo(_timePosition(tester).pixels + 2);
      await tester.pump();
      expect(isPainted('8:30 PM'), isFalse);
      expect(isPainted('9:00 PM'), isTrue);
      expect(painted(), before - 1);
      expect(tester.renderObject(strip),
          paintsExactlyCountTimes(#drawParagraph, painted()));

      // The current time as well.
      final label = tester.getRect(find.text('8:07 PM'));
      _timePosition(tester)
          .jumpTo(_timePosition(tester).pixels + label.left - 188 - 1);
      await tester.pump();
      expect(isPainted('8:07 PM'), isTrue);
      _timePosition(tester).jumpTo(_timePosition(tester).pixels + 3);
      await tester.pump();
      expect(isPainted('8:07 PM'), isFalse);
    });

    testGuide('24 hours', (tester) async {
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
      await _pump(tester);
      expect(find.text('20:07'), findsOneWidget);
      expect(find.text('20:30'), findsOneWidget);
      expect(find.text('18:00 to 21:00'), findsOneWidget);
      expect(find.textContaining('PM'), findsNothing);
    });

    testGuide('a game has the icon of its league', (tester) async {
      final channel = listedChannel(900, 'ESPN', epgId: _espn.guideId);
      final event = SportEvent(
        id: 'game',
        league: League.nfl,
        teams: const ['Buffalo Bills', 'New York Jets'],
        title: 'Bills at Jets',
        start: _at(18),
        end: _at(21),
        feeds: [EventFeed(channel: channel, label: 'ESPN', isNetwork: true)],
      );
      await _pump(tester, events: [
        event,
      ], programs: [
        _program(_espn, 'Football: Bills at Jets', _at(18), _at(21)),
        _program(_news, 'City Report', _at(20), _at(20, 30)),
      ]);
      Finder iconIn(String title) => find.descendant(
            of: _block(title),
            matching: find.byIcon(Icons.sports_football),
          );
      expect(iconIn('Bills at Jets'), findsOneWidget);
      expect(find.text('6:00 PM to 9:00 PM'), findsOneWidget);
      expect(iconIn('City Report'), findsNothing);

      // Almost nothing is left of it.
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(21)) - 4);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    for (final (season, hours) in [('spring', 23), ('autumn', 25)]) {
      testGuide('in the night the clocks change in $season', (tester) async {
        final days = [
          for (var i = 1; i <= 365; i++)
            if (DateTime(2027, 1, i + 1).difference(DateTime(2027, 1, i))
                case final length when length.inHours == hours)
              DateTime(2027, 1, i),
        ];
        if (days.isEmpty) {
          markTestSkipped('The clocks do not change in this time zone');
          return;
        }
        final midnight = days.first;
        final now = midnight.add(const Duration(minutes: 7));
        final programs = [
          for (var i = 0; i < 5; i++)
            _program(
              _espn,
              'Hour $i',
              midnight.add(Duration(hours: i)),
              midnight.add(Duration(hours: i + 1)),
            ),
        ];
        await _pump(tester, now: now, stations: [_espn], programs: programs);

        String clockAt(DateTime time) => DateFormat.jm().format(time);
        final labels = <String, List<double>>{};
        for (var i = 1; i < 6; i++) {
          final time = midnight.add(Duration(minutes: 30 * i));
          labels
              .putIfAbsent(clockAt(time), () => [])
              .add(_xOf(tester, time, now: now) + 8);
        }
        for (final MapEntry(key: label, value: places) in labels.entries) {
          final found = find.text(label).evaluate().map((element) =>
              tester.getTopLeft(find.byElementPredicate((e) => e == element)).dx);
          for (final place in places) {
            expect(found, contains(moreOrLessEquals(place, epsilon: 0.1)));
          }
        }
        for (final (i, program) in programs.take(3).indexed) {
          final block = tester.getRect(_block('Hour $i'));
          expect(
            block.left,
            moreOrLessEquals(_xOf(tester, program.startTime, now: now),
                epsilon: 0.1),
          );
          expect(block.width, moreOrLessEquals(260, epsilon: 0.1));
          expect(
            find.text(
                '${clockAt(program.startTime)} to ${clockAt(program.endTime)}'),
            findsOneWidget,
          );
        }
      });
    }
  });

  group('Looks', () {
    for (final (name, theme, colors) in [
      ('dark', AppTheme.darkTheme, FlowColors.dark),
      ('light', AppTheme.lightTheme, FlowColors.light),
    ]) {
      testGuide('of what is over, on now and later, $name', (tester) async {
        final container = await _pump(tester, theme: theme);
        final foreground = theme.colorScheme.onSurface;
        Color? colorOf(String text) =>
            tester.widget<Text>(find.text(text)).style?.color;
        GridBlock blockOf(String title) => tester.widget(_block(title));

        expect(blockOf('City Report').fill, colors.selected);
        expect(colorOf('City Report'), foreground);
        expect(colorOf('8:00 PM to 8:30 PM'), colors.onSelected);
        // Seven of 30 minutes, up to the line for now.
        expect(blockOf('City Report').now!.elapsed,
            moreOrLessEquals(130 * 7 / 30, epsilon: 0.1));
        expect(blockOf('City Report').now!.lineColor, colors.live);

        expect(blockOf('Headlines').fill, colors.card);
        expect(colorOf('Headlines'), colors.muted);
        expect(blockOf('SportsCenter').fill, colors.card);
        expect(blockOf('SportsCenter').now, isNull);
        expect(colorOf('SportsCenter'), foreground);
        expect(colorOf('8:07 PM'), colors.live);

        // The clock goes on, and nothing moves.
        final before = tester.getRect(_block('City Report'));
        _clockOf(container).set(_at(20, 31));
        await tester.pump();
        expect(tester.getRect(_block('City Report')), before);
        expect(colorOf('City Report'), colors.muted);
        expect(blockOf('City Report').now, isNull);
        expect(blockOf('Weather for the Week').fill, colors.selected);
        expect(
          tester.getCenter(find.text('8:31 PM')).dx,
          moreOrLessEquals(before.right + 260 / 60, epsilon: 0.1),
        );
        // The station next to it in the way now.
        expect(find.text('8:30 PM'), findsNothing);
      });
    }

    for (final textScale in [1.0, 1.5]) {
      testGuide('the line for now leaves the texts alone, texts x$textScale',
          (tester) async {
        await _pump(tester, textScale: textScale);
        final block = _block('City Report');
        final x = tester.widget<GridBlock>(block).now!.elapsed;
        final Size(:width, :height) = tester.getSize(block);
        final live = FlowColors.dark.live;
        expect(
          tester.renderObject(block),
          paints
            ..rrect()
            ..rect(rect: Rect.fromLTWH(x - 1, 1, 2, 8), color: live)
            ..rect(rect: Rect.fromLTWH(x - 1, height - 9, 2, 8), color: live)
            ..rect(rect: Rect.fromLTRB(1, height - 4, x, height - 1))
            ..rrect(),
        );
        expect(width, 130);
        final top = tester.getRect(block).top;
        expect(tester.getRect(find.text('City Report')).top,
            greaterThanOrEqualTo(top + 9));
        expect(tester.getRect(find.text('8:00 PM to 8:30 PM')).bottom,
            lessThanOrEqualTo(top + height - 9));
      });
    }

    testGuide('the station that is playing is marked', (tester) async {
      final container = await _pump(tester);
      Color? fillOf(GuideStation station) => tester
          .widget<Material>(find.descendant(
            of: find.descendant(
              of: _row(station),
              matching: find.byType(GridStation),
            ),
            matching: find.byType(Material),
          ))
          .color;
      expect(fillOf(_movies), Colors.transparent);
      // Its second channel.
      container
          .read(currentChannelProvider.notifier)
          .select(_movies.channels.last);
      await tester.pump();
      expect(fillOf(_movies), FlowColors.dark.selected);
      expect(fillOf(_espn), Colors.transparent);
    });

    testGuide('and so is its program that is on now', (tester) async {
      final container = await _pump(tester);
      List<String> marked() => [
            for (final element in find.byType(GridBlock).evaluate())
              if (element.widget case final GridBlock block
                  when block.border.color == FlowColors.dark.accent &&
                      block.border.width == 2)
                element
                    .findAncestorWidgetOfExactType<GridProgram>()!
                    .entry
                    .title,
          ];
      expect(marked(), isEmpty);
      container.read(currentChannelProvider.notifier).select(_espn.channel);
      await tester.pump();
      expect(marked(), ['Game Night']);
      _clockOf(container).set(_at(21, 1));
      await tester.pump();
      expect(marked(), ['SportsCenter']);

      // Where the keyboard is matters more.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(marked(), isEmpty);
    });

    testGuide('a short tap can be seen, and works at once', (tester) async {
      final container = await _pump(tester);
      Iterable<String> pressed() => tester
          .widgetList<GridProgram>(find.byType(GridProgram))
          .where((program) => program.isPressed)
          .map((program) => program.entry.title);

      final finger =
          await tester.startGesture(tester.getCenter(find.text('City Report')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(pressed(), isEmpty, reason: 'it may be a swipe');
      await finger.up();
      expect(_watched(container), [_news.channel.id]);
      await tester.pump();
      expect(pressed(), ['City Report']);
      await tester.pump(const Duration(milliseconds: 90));
      expect(pressed(), ['City Report']);
      await tester.pump(const Duration(milliseconds: 10));
      expect(pressed(), isEmpty);
    });
  });

  group('Thousands of stations', () {
    final stations = [
      for (var i = 1; i <= 5000; i++) testStation(10 * i, 'Station $i'),
    ];
    // Three days for the first ones, and the evening for all.
    final programs = [
      ..._hourly(stations.take(100), from: _at(15), hours: 72),
      ..._hourly(stations.skip(100), from: _at(18), hours: 10),
    ];

    testGuide('only what is near the visible part exists', (tester) async {
      await _pump(tester, stations: stations, programs: programs);
      void expectFew() {
        // Nine rows can be seen, and about 250 pixels more on both sides.
        final rows = _countOf<GridRow>();
        expect(rows, inInclusiveRange(9, 18));
        expect(_countOf<GridBlock>(), inInclusiveRange(rows * 4, rows * 8));
        expect(_countOf<GridStation>(), rows);
      }

      expectFew();
      await tester.flingFrom(
          const Offset(600, 500), const Offset(0, -400), 3000);
      await tester.pump(const Duration(milliseconds: 300));
      expectFew();
      await _settle(tester);
      _rowPosition(tester).jumpTo(4000 * 64);
      await tester.pump();
      expectFew();
      expect(find.text('Station 4003'), findsOneWidget);

      await tester.flingFrom(
          const Offset(900, 300), const Offset(-400, 0), 2000);
      await _settle(tester);
      expect(_timePosition(tester).pixels, greaterThan(400));
      expectFew();
    });

    testGuide('moving the table builds only what is new', (tester) async {
      await _pump(tester, stations: stations, programs: programs);
      final position = _timePosition(tester);
      position.jumpTo((position.pixels / 260).ceil() * 260 + 5);
      await tester.pump();

      // By an hour, in 26 steps.
      final rows = _countOf<GridRow>();
      final all = <Widget>[];
      var quietSteps = 0;
      for (var i = 0; i < 26; i++) {
        final built = <Widget>[];
        debugOnRebuildDirtyWidget = (element, _) => built.add(element.widget);
        try {
          position.jumpTo(position.pixels + 10);
          await tester.pump();
        } finally {
          debugOnRebuildDirtyWidget = null;
        }
        if (built.isEmpty) quietSteps++;
        // The rows take turns.
        expect(built.whereType<GridRow>().length,
            lessThanOrEqualTo((rows / 4).ceil()));
        all.addAll(built);
      }
      expect(quietSteps, greaterThanOrEqualTo(20));
      // Each row gets one program, and the others stay as they are.
      expect(all.whereType<GridRow>(), hasLength(rows));
      expect(all.whereType<GridProgram>(), hasLength(rows));
      expect(all.whereType<GridStation>(), isEmpty);
    });
  });

  group('Scrolling', () {
    testGuide('keeps header, stations and programs in step', (tester) async {
      await _pump(tester);
      _expectInStep(tester);
      final top = tester.getRect(_row(_espn)).top;

      await tester.flingFrom(
          const Offset(900, 300), const Offset(-200, 0), 1500);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        _expectInStep(tester);
      }
      expect(_timePosition(tester).pixels, greaterThan(300));
      expect(tester.getRect(_row(_espn)).top, top);
      expect(tester.getTopLeft(find.byType(GridStation).first).dx, 0);
      await _settle(tester);

      await tester.flingFrom(
          const Offset(600, 500), const Offset(0, -200), 1500);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        _expectInStep(tester);
        for (final row in find.byType(GridRow).evaluate()) {
          final rect = tester.getRect(find.byWidget(row.widget));
          final parts = find.descendant(
            of: find.byWidget(row.widget),
            matching: find.byWidgetPredicate(
              (widget) => widget is GridStation || widget is GridBlock,
            ),
          );
          for (final part in parts.evaluate()) {
            expect(tester.getRect(find.byWidget(part.widget)).top, rect.top);
          }
        }
      }
      expect(_rowPosition(tester).pixels, greaterThan(300));
      await _settle(tester);
    });

    testGuide('a swipe down works while the table still goes sideways',
        (tester) async {
      await _pump(tester);
      await tester.flingFrom(
          const Offset(900, 300), const Offset(-300, 0), 4000);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_timePosition(tester).isScrollingNotifier.value, isTrue);
      await tester.timedDragFrom(
        const Offset(600, 500),
        const Offset(0, -200),
        const Duration(milliseconds: 100),
      );
      expect(_rowPosition(tester).pixels, greaterThan(150));
      expect(_timePosition(tester).isScrollingNotifier.value, isFalse);
      await _settle(tester);
    });

    testGuide('with a mouse, in both directions at once', (tester) async {
      final container = await _pump(tester);
      final x = _timePosition(tester).pixels;
      final mouse = await tester.startGesture(
        const Offset(800, 500),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(-10, -10));
      await mouse.moveBy(const Offset(-150, -90));
      await tester.pump();
      expect(_timePosition(tester).pixels, moreOrLessEquals(x + 150, epsilon: 1));
      expect(_rowPosition(tester).pixels, moreOrLessEquals(90, epsilon: 1));
      _expectInStep(tester);
      await tester.pump(const Duration(seconds: 1));
      await mouse.up();
      await _settle(tester);
      expect(_watched(container), isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    testGuide('a click with a hand that is not still is a click',
        (tester) async {
      final container = await _pump(tester);
      final x = _timePosition(tester).pixels;
      final mouse = await tester.startGesture(
        tester.getCenter(find.text('City Report')),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(2, 1));
      await mouse.moveBy(const Offset(1, 1));
      await mouse.up();
      await tester.pump();
      expect(_watched(container), [20]);
      expect(_timePosition(tester).pixels, x);
    });

    testGuide('with the wheel, sideways with Shift', (tester) async {
      await _pump(tester, platform: TargetPlatform.windows);
      final x = _timePosition(tester).pixels;
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(const Offset(600, 300)));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await _settle(tester);
      expect(_rowPosition(tester).pixels, 120);
      expect(_timePosition(tester).pixels, x);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester);
      expect(_rowPosition(tester).pixels, 120);
      expect(_timePosition(tester).pixels, x + 100);
      _expectInStep(tester);
    });

    testGuide('with a trackpad', (tester) async {
      await _pump(tester, platform: TargetPlatform.windows);
      final x = _timePosition(tester).pixels;
      await tester.trackpadFling(
          find.byType(GuideGrid), const Offset(-300, 0), 1000);
      await _settle(tester);
      expect(_timePosition(tester).pixels, greaterThan(x + 200));
      expect(_rowPosition(tester).pixels, 0);
      await tester.trackpadFling(
          find.byType(GuideGrid), const Offset(0, -200), 1000);
      await _settle(tester);
      expect(_rowPosition(tester).pixels, greaterThan(150));
    });

    testGuide('ends where the guide does', (tester) async {
      await _pump(tester, length: const Duration(hours: 6));
      _timePosition(tester).jumpTo(-1000);
      await _settle(tester);
      // Half an hour before the last half hour.
      expect(_xOf(tester, _at(19, 30)), moreOrLessEquals(188, epsilon: 0.1));
      for (var i = 0; i < 4; i++) {
        await tester.dragFrom(const Offset(900, 300), const Offset(-600, 0));
        await tester.pump();
      }
      await _settle(tester);
      expect(_xOf(tester, _at(25, 30)), moreOrLessEquals(1000, epsilon: 0.1));
    });
  });

  group('Pressing', () {
    testGuide('what is on now plays it, the rest tells more', (tester) async {
      final container = await _pump(tester);
      await tester.tap(find.text('Game Night'));
      await tester.pump(const Duration(seconds: 1));
      expect(_watched(container), [10]);

      await tester.tap(find.text('SportsCenter'));
      await _settle(tester);
      expect(_watched(container), [10]);
      expect(_inDetails('SportsCenter'), findsOneWidget);
    });

    testGuide('the right program after scrolling both ways', (tester) async {
      final container = await _pump(tester);
      await tester.timedDragFrom(const Offset(900, 300), const Offset(-600, 0),
          const Duration(seconds: 1));
      await _settle(tester);
      await tester.timedDragFrom(const Offset(600, 500), const Offset(0, -400),
          const Duration(seconds: 1));
      await _settle(tester);

      // Everywhere on the screen: what is shown there is what gets opened.
      for (final place in const [
        Offset(200, 150),
        Offset(420, 300),
        Offset(700, 420),
        Offset(980, 600),
      ]) {
        final shown = find.byType(GridBlock).evaluate().singleWhere((element) =>
            tester.getRect(find.byWidget(element.widget)).contains(place));
        final title = shown
            .findAncestorWidgetOfExactType<GridProgram>()!
            .entry
            .title;
        await tester.tapAt(place);
        await _settle(tester);
        expect(_inDetails(title), findsOneWidget, reason: '$place');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(_watched(container), isEmpty);
    });

    testGuide('a time without a program does nothing', (tester) async {
      final container = await _pump(tester);
      final place = Offset(
        _xOf(tester, _at(21, 15)),
        tester.getCenter(_row(_news)).dy,
      );
      await tester.tapAt(place);
      await _settle(tester);
      await tester.longPressAt(place);
      await _settle(tester);
      expect(_watched(container), isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    testGuide('a station plays it', (tester) async {
      final container = await _pump(tester);
      await tester.tap(find.descendant(
          of: _row(_news), matching: find.byType(GridStation)));
      await tester.pump();
      expect(_watched(container), [20]);
      expect(find.byTooltip('Watch City News'), findsOneWidget);
    });

    testGuide('long, or with the right button, always tells more',
        (tester) async {
      final container = await _pump(tester);
      await tester.longPress(find.text('Game Night'));
      await _settle(tester);
      expect(_inDetails('Game Night'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('City Report'),
          buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
      await _settle(tester);
      expect(_inDetails('City Report'), findsOneWidget);
      expect(_watched(container), isEmpty);
    });

    testGuide('a program below the mouse has a button that tells more',
        (tester) async {
      final container = await _pump(tester);
      final button = find.byTooltip('About this program');
      expect(button, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Game Night')));
      await tester.pump();
      expect(find.descendant(of: _block('Game Night'), matching: button),
          findsOneWidget);

      // It goes along when the table moves below the mouse.
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(21)));
      await tester.pump();
      expect(find.descendant(of: _block('SportsCenter'), matching: button),
          findsOneWidget);
      expect(button, findsOneWidget);
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(20)));
      await tester.pump();

      await tester.tap(button);
      await _settle(tester);
      expect(_inDetails('Game Night'), findsOneWidget);
      expect(_watched(container), isEmpty);
      await mouse.removePointer();
    });

    for (final width in [760.0, 1000.0]) {
      testGuide('it is in sight if the program is not, at a width of $width',
          (tester) async {
        final container = await _pump(tester, width: width);
        final mouse = await _mouse(tester);
        await mouse.moveTo(tester.getCenter(find.text('The Long Movie')));
        await tester.pump();
        expect(tester.getRect(_block('The Long Movie')).right,
            greaterThan(width + 500));
        expect(tester.getRect(_infoButton).right,
            moreOrLessEquals(width, epsilon: 0.1));

        // It stays there, and does not go further than the program.
        final position = _timePosition(tester);
        final start = position.pixels;
        position.jumpTo(start + 100);
        await tester.pump();
        expect(tester.getRect(_infoButton).right,
            moreOrLessEquals(width, epsilon: 0.1));
        final end = tester.getRect(_block('The Long Movie')).right;
        position.jumpTo(position.pixels + end - width + 200);
        await tester.pump();
        expect(tester.getRect(_infoButton).right,
            moreOrLessEquals(width - 200, epsilon: 0.1));
        position.jumpTo(start);
        await tester.pump();

        await tester.tap(_infoButton);
        await _settle(tester);
        expect(_inDetails('The Long Movie'), findsOneWidget);
        expect(_watched(container), isEmpty);
      });
    }
  });

  testGuide('only a mouse highlights programs, not a finger', (tester) async {
    await _pump(tester);
    Iterable<GridProgram> highlighted() => tester
        .widgetList<GridProgram>(find.byType(GridProgram))
        .where((block) => block.isHovered);
    final place = tester.getCenter(find.text('SportsCenter'));
    // The engine reports this before a finger comes down in another place.
    await tester.sendEventToBinding(PointerHoverEvent(position: place));
    await tester.pump();
    expect(highlighted(), isEmpty);

    final mouse = await _mouse(tester);
    await mouse.moveTo(place);
    await tester.pump();
    expect(highlighted(), hasLength(1));
  });

  group('Times', () {
    testGuide('go to one, and back to now', (tester) async {
      final repository = _Repository(_programs);
      final container =
          await _pump(tester, repository: repository, height: 500);
      final before = _timePosition(tester).pixels;
      final asked = repository.asked.length;

      final monday = _at(20).add(const Duration(days: 2));
      container.read(guideTimeProvider.notifier).goTo(monday);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_timePosition(tester).isScrollingNotifier.value, isTrue);
      await _settle(tester);
      expect(_offsetOf(tester, monday),
          moreOrLessEquals(_timePosition(tester).pixels, epsilon: 0.1));
      expect(find.text('Mon, Dec 28'), findsOneWidget);
      expect(find.text('Today'), findsNothing);
      expect(find.text('Show 53 of Station 4'), findsOneWidget);
      // Not all the days in between.
      expect(repository.asked.length - asked, lessThanOrEqualTo(4));

      container.read(guideTimeProvider.notifier).goTo(null);
      await _settle(tester);
      expect(_timePosition(tester).pixels, moreOrLessEquals(before, epsilon: 0.1));
      expect(find.text('Today'), findsOneWidget);
    });

    testGuide('without a movement if the user wants none', (tester) async {
      final container = await _pump(tester, reduceMotion: true);
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await tester.pump();
      expect(_xOf(tester, _at(22)), moreOrLessEquals(188, epsilon: 0.1));
      container.read(guideStepProvider.notifier).later();
      await tester.pump();
      expect(_xOf(tester, _at(22)),
          moreOrLessEquals(188 - (1000 - 188 - 260), epsilon: 0.1));
    });

    testGuide('the chosen one can be chosen again', (tester) async {
      final container = await _pump(tester);
      final before = _timePosition(tester).pixels;
      await tester.dragFrom(const Offset(900, 300), const Offset(-500, 0));
      await _settle(tester);
      expect(container.read(guideTimeProvider), isNull);

      // As the toolbar does it.
      container.read(guideTimeProvider.notifier)
        ..goTo(_now)
        ..goTo(null);
      await _settle(tester);
      expect(_timePosition(tester).pixels, moreOrLessEquals(before, epsilon: 0.1));

      final guide = container.read(guideTimeProvider.notifier)..goTo(_at(22));
      await _settle(tester);
      await tester.dragFrom(const Offset(900, 300), const Offset(-100, 0));
      await _settle(tester);
      guide
        ..goTo(null)
        ..goTo(_at(22));
      await _settle(tester);
      expect(_xOf(tester, _at(22)), moreOrLessEquals(188, epsilon: 0.1));
    });

    testGuide('earlier and later', (tester) async {
      final container = await _pump(tester);
      final before = _timePosition(tester).pixels;
      const step = 1000 - 188 - 260;
      final steps = container.read(guideStepProvider.notifier)..later();
      await _settle(tester);
      expect(_timePosition(tester).pixels,
          moreOrLessEquals(before + step, epsilon: 0.1));

      // Twice before the first one has ended.
      steps.later();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      steps.later();
      await _settle(tester);
      expect(_timePosition(tester).pixels,
          moreOrLessEquals(before + 3 * step, epsilon: 0.1));

      for (var i = 0; i < 5; i++) {
        steps.earlier();
      }
      await _settle(tester);
      expect(_timePosition(tester).pixels,
          _timePosition(tester).minScrollExtent);
    });

    testGuide('nothing moves when the clock reaches the chosen one',
        (tester) async {
      final container = await _pump(tester);
      container.read(guideTimeProvider.notifier).goTo(_at(20, 45));
      await _settle(tester);
      await tester.dragFrom(const Offset(500, 300), const Offset(-200, 0));
      await _settle(tester);
      final before = tester.getRect(_block('SportsCenter'));
      _clockOf(container).set(_at(20, 45));
      await _settle(tester);
      expect(container.read(guideTimeProvider), isNull);
      expect(tester.getRect(_block('SportsCenter')), before);
    });

    testGuide('nothing moves when the half hour changes', (tester) async {
      final container = await _pump(tester);
      final before = tester.getRect(_block('SportsCenter'));
      final movie = tester.getRect(find.text('The Long Movie'));
      // Now the guide starts at 8 o'clock, which is to the right of the edge.
      _clockOf(container).set(_at(20, 31));
      await _settle(tester);
      expect(container.read(guideSpanProvider).from, _at(20));
      expect(_xOf(tester, _at(20), now: _at(20, 31)), greaterThan(188));
      expect(tester.getRect(_block('SportsCenter')), before);
      expect(tester.getRect(find.text('The Long Movie')), movie);

      // The rest of what is over goes away when nobody is looking.
      await tester.dragFrom(const Offset(900, 300), const Offset(-600, 0));
      await _settle(tester);
      await tester.dragFrom(const Offset(200, 300), const Offset(780, 0));
      await _settle(tester);
      expect(_xOf(tester, _at(20), now: _at(20, 31)),
          moreOrLessEquals(188, epsilon: 0.1));
    });

    testGuide('nor while the table is moving', (tester) async {
      final container = await _pump(tester, now: _at(20, 29));
      await tester.flingFrom(
          const Offset(900, 300), const Offset(-200, 0), 1500);
      await tester.pump(const Duration(milliseconds: 50));
      final before = tester.getRect(_block('SportsCenter')).left;
      _clockOf(container).set(_at(20, 31));
      await tester.pump();
      expect(tester.getRect(_block('SportsCenter')).left,
          moreOrLessEquals(before, epsilon: 0.1));
      expect(_timePosition(tester).isScrollingNotifier.value, isTrue);
      await _settle(tester);
      expect(tester.getRect(_block('SportsCenter')).left, lessThan(before - 20));
    });
  });

  group('The clock', () {
    /// The table stands where it does at first.
    void expectAtNow(WidgetTester tester, DateTime now) {
      final label = find.text(DateFormat.jm().format(now));
      expect(tester.getCenter(label).dx, moreOrLessEquals(268, epsilon: 0.1));
    }

    Future<void> goTo(
      WidgetTester tester,
      ProviderContainer container,
      DateTime time,
    ) async {
      _clockOf(container).set(time);
      await _settle(tester);
    }

    testGuide('takes the table along before it is out of sight',
        (tester) async {
      final container = await _pump(tester, width: 800);
      final x = _timePosition(tester).pixels;
      await goTo(tester, container, _at(21, 55));
      expect(_timePosition(tester).pixels, x);

      _clockOf(container).set(_at(22, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_timePosition(tester).isScrollingNotifier.value, isTrue);
      await _settle(tester);
      expectAtNow(tester, _at(22, 5));

      // After a night, and again and again.
      await goTo(tester, container, _at(32, 5));
      expectAtNow(tester, _at(32, 5));
      expect(
        find.byWidgetPredicate(
            (widget) => widget is GridBlock && widget.now != null),
        findsWidgets,
      );
      await goTo(tester, container, _at(34, 5));
      expectAtNow(tester, _at(34, 5));
    });

    testGuide('takes it along at once if the user wants no movement',
        (tester) async {
      final container = await _pump(tester, width: 800, reduceMotion: true);
      _clockOf(container).set(_at(22, 5));
      await tester.pump();
      expect(_timePosition(tester).isScrollingNotifier.value, isFalse);
      await tester.pump();
      expectAtNow(tester, _at(22, 5));
    });

    testGuide('also after it has reached the time that was chosen',
        (tester) async {
      final container = await _pump(tester, width: 800);
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await _settle(tester);
      final x = _timePosition(tester).pixels;
      await goTo(tester, container, _at(21, 59));
      await goTo(tester, container, _at(22));
      expect(container.read(guideTimeProvider), isNull);
      await goTo(tester, container, _at(24));
      expect(_timePosition(tester).pixels, x);
      await goTo(tester, container, _at(24, 30));
      expectAtNow(tester, _at(24, 30));
    });

    testGuide('leaves it where the user has moved it', (tester) async {
      final container = await _pump(tester, width: 800);
      await tester.dragFrom(const Offset(700, 300), const Offset(-60, 0));
      await _settle(tester);
      final x = _timePosition(tester).pixels;
      await goTo(tester, container, _at(22, 30));
      await goTo(tester, container, _at(23, 30));
      expect(_timePosition(tester).pixels, x);

      // Until the user goes back to now.
      container.read(guideTimeProvider.notifier)
        ..goTo(_at(23, 30))
        ..goTo(null);
      await _settle(tester);
      await goTo(tester, container, _at(25, 30));
      expectAtNow(tester, _at(25, 30));
    });

    testGuide('waits for a finger', (tester) async {
      final container = await _pump(tester, width: 800);
      final x = _timePosition(tester).pixels;
      // On the times above the programs.
      final finger = await tester.startGesture(
          tester.getTopLeft(find.byType(GuideGrid)) + const Offset(500, 18));
      await goTo(tester, container, _at(22, 30));
      expect(_timePosition(tester).pixels, x);
      await finger.up();
      await goTo(tester, container, _at(22, 31));
      expectAtNow(tester, _at(22, 31));
    });

    testGuide('waits for the mouse on a program', (tester) async {
      final container = await _pump(tester, width: 800);
      final x = _timePosition(tester).pixels;
      final mouse = await _mouse(tester);
      await goTo(tester, container, _at(22));
      await mouse.moveTo(tester.getCenter(find.text('SportsCenter')));
      await goTo(tester, container, _at(22, 2));
      expect(_timePosition(tester).pixels, x);

      // Here is nothing.
      await mouse.moveTo(Offset(
        tester.getCenter(find.text('SportsCenter')).dx,
        tester.getCenter(_row(_news)).dy,
      ));
      await goTo(tester, container, _at(22, 31));
      expectAtNow(tester, _at(22, 31));
    });

    testGuide('does not wait for a mouse that nobody moves', (tester) async {
      final container = await _pump(tester, width: 800);
      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(find.text('SportsCenter')));
      await goTo(tester, container, _at(22, 30));
      expectAtNow(tester, _at(22, 30));
    });

    testGuide('is followed below another page as well', (tester) async {
      final container = await _pump(tester, width: 800);
      final page = MaterialPageRoute<void>(builder: (_) => const Scaffold());
      tester.state<NavigatorState>(find.byType(Navigator)).push(page);
      await _settle(tester);
      for (var minutes = 0; minutes <= 180; minutes += 15) {
        await goTo(tester, container, _at(20, 15 + minutes));
      }
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await _settle(tester);
      expect(container.read(guideStandProvider).isAtChosenTime, isTrue);
      // And it goes on.
      await goTo(tester, container, _at(27));
      expectAtNow(tester, _at(27));
    });

    testGuide('is still in sight when the table gets narrower', (tester) async {
      final container = await _pump(tester, width: 1300);
      final x = _timePosition(tester).pixels;
      await goTo(tester, container, _at(22, 30));
      expect(_timePosition(tester).pixels, x);

      tester.view.physicalSize = const Size(800, 620);
      await tester.pump();
      await tester.pump();
      expectAtNow(tester, _at(22, 30));
    });

    testGuide('waits for the keyboard on a program', (tester) async {
      final container = await _pump(tester, width: 800);
      final x = _timePosition(tester).pixels;
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await goTo(tester, container, _at(22, 30));
      expect(_timePosition(tester).pixels, x);
      // Also on the button of the program.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await goTo(tester, container, _at(22, 31));
      expect(_timePosition(tester).pixels, x);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await goTo(tester, container, _at(22, 32));
      expectAtNow(tester, _at(22, 32));
    });

    testGuide('waits while the rows are moving', (tester) async {
      final container = await _pump(tester, width: 800);
      final x = _timePosition(tester).pixels;
      await tester.flingFrom(
          const Offset(600, 500), const Offset(0, -200), 1500);
      await tester.pump(const Duration(milliseconds: 50));
      _clockOf(container).set(_at(22, 30));
      await _settle(tester);
      expect(_timePosition(tester).pixels, x);
      await goTo(tester, container, _at(22, 31));
      expectAtNow(tester, _at(22, 31));
    });

    Future<void> sleepUntil(
      WidgetTester tester,
      ProviderContainer container,
      DateTime time,
    ) async {
      const away = [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ];
      away.forEach(tester.binding.handleAppLifecycleStateChanged);
      for (final state in [
        ...away.reversed.skip(1),
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      _clockOf(container).set(time);
      await _settle(tester);
    }

    testGuide('takes it along when the app was away for long', (tester) async {
      final container = await _pump(tester, width: 1600);
      final x = _timePosition(tester).pixels;
      await sleepUntil(tester, container, _at(20, 50));
      expect(_timePosition(tester).pixels, x);

      // It is still in sight, but it would not be for long.
      await sleepUntil(tester, container, _at(23));
      expectAtNow(tester, _at(23));

      await tester.dragFrom(const Offset(900, 300), const Offset(-60, 0));
      await _settle(tester);
      final moved = _timePosition(tester).pixels;
      await sleepUntil(tester, container, _at(25));
      expect(_timePosition(tester).pixels, moved);
    });
  });

  group('Where it stands', () {
    const atChosen =
        (isAtChosenTime: true, canGoEarlier: true, canGoLater: true);

    testGuide('is known to the buttons that move it', (tester) async {
      final container = await _pump(tester);
      final told = <GuideStand>[];
      container.listen(guideStandProvider, (_, stand) => told.add(stand));
      GuideStand stand() => container.read(guideStandProvider);
      await tester.pump();
      expect(stand(), atChosen);

      final steps = container.read(guideStepProvider.notifier)..earlier();
      await _settle(tester);
      expect(stand(),
          (isAtChosenTime: false, canGoEarlier: false, canGoLater: true));
      steps.later();
      await _settle(tester);
      expect(stand(),
          (isAtChosenTime: false, canGoEarlier: true, canGoLater: true));

      // As soon as it is on the way.
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_timePosition(tester).isScrollingNotifier.value, isTrue);
      expect(stand(), atChosen);
      await _settle(tester);
      expect(stand(), atChosen);

      told.clear();
      for (var i = 0; i < 20; i++) {
        _timePosition(tester).jumpTo(_timePosition(tester).pixels + 10);
        await tester.pump();
      }
      _timePosition(tester).jumpTo(_timePosition(tester).maxScrollExtent);
      await tester.pump();
      expect(told, [
        (isAtChosenTime: false, canGoEarlier: true, canGoLater: true),
        (isAtChosenTime: false, canGoEarlier: true, canGoLater: false),
      ]);

      // Nothing is left of it without a table.
      await _show(tester, container, const SizedBox());
      expect(stand(), atChosen);
    });

    testGuide('counts as moved when the user stops it on the way',
        (tester) async {
      final container = await _pump(tester);
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final finger = await tester.startGesture(
          tester.getTopLeft(find.byType(GuideGrid)) + const Offset(500, 18));
      await finger.up();
      await _settle(tester);
      expect(_xOf(tester, _at(22)), greaterThan(200));
      expect(container.read(guideStandProvider).isAtChosenTime, isFalse);
    });

    testGuide('is at a time that was chosen while there was no table',
        (tester) async {
      final container = await _pump(tester);
      await tester.dragFrom(const Offset(900, 300), const Offset(-300, 0));
      await _settle(tester);
      expect(container.read(guideStandProvider).isAtChosenTime, isFalse);
      await _show(tester, container, const SizedBox());
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await _show(tester, container, const GuideGrid());
      await tester.pump();
      expect(container.read(guideStandProvider).isAtChosenTime, isTrue);
    });
  });

  group('What is shown', () {
    testGuide('starts at the top for another playlist', (tester) async {
      final container = await _pump(tester);
      final stations = container.read(_listed.notifier);
      List<GuideStation> ofPlaylist(int id) => [
            for (final station in _stations)
              GuideStation(guideId: station.guideId, channels: [
                for (final channel in station.channels)
                  channel.copyWith(playlistId: id),
              ]),
          ];
      _rowPosition(tester).jumpTo(640);
      await tester.pump();
      // The same ones after a refresh.
      stations.set([..._stations.reversed]);
      await tester.pump();
      await tester.pump();
      expect(_rowPosition(tester).pixels, 640);

      stations.set(ofPlaylist(2));
      await tester.pump();
      await tester.pump();
      expect(_rowPosition(tester).pixels, 0);

      // Also if it was changed on another page.
      _rowPosition(tester).jumpTo(640);
      await tester.pump();
      await _show(tester, container, const SizedBox());
      stations.set(ofPlaylist(3));
      await _show(tester, container, const GuideGrid());
      expect(_rowPosition(tester).pixels, 0);
    });

    testGuide('are placeholders until the guide has been read', (tester) async {
      final repository = FakeEpgRepository(_programs)..gate = Completer();
      final container = await _pump(tester, repository: repository);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(find.byType(GridBlock), findsNothing);
      expect(find.byType(ShimmerBox), findsNothing);
      // An hour each, all the way to the right.
      final boxes = find.descendant(
          of: _row(_espn), matching: find.byType(DecoratedBox));
      Iterable<Rect> places() => [
            for (final box in boxes.evaluate())
              if (tester.getRect(find.byWidget(box.widget))
                  case final place when place.width > 200)
                place,
          ];
      final before = places();
      expect(before.first.left, lessThanOrEqualTo(188));
      expect(before.last.right, greaterThanOrEqualTo(1000));
      expect(before.first.width, 258);
      expect(before.first.height, 62);
      expect(find.text('ESPN'), findsOneWidget);
      // They go sideways with the header.
      final label = tester.getTopLeft(find.text('9:00 PM')).dx;
      _timePosition(tester).jumpTo(_timePosition(tester).pixels + 30);
      await tester.pump();
      expect(tester.getTopLeft(find.text('9:00 PM')).dx, label - 30);
      expect(places().first.left, before.first.left - 30);
      // There is nothing to open, and nothing breaks.
      expect(
        find.semantics.byPredicate((node) =>
            node.label.isNotEmpty && node.flagsCollection.isButton),
        // The toolbar as well.
        findsExactly(_countOf<GridStation>() + 1),
      );
      await tester.tapAt(tester.getCenter(_row(_news)));
      await _settle(tester);
      expect(_watched(container), isEmpty);
      semantics.dispose();

      repository.gate!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byType(GridBlock), findsWidgets);
    });

    testGuide('starts at the top for another filter', (tester) async {
      final container = await _pump(tester);
      _rowPosition(tester).jumpTo(640);
      await tester.pump();
      final x = _timePosition(tester).pixels;
      container.read(guideFilterProvider.notifier).select('US Sports');
      await tester.pump();
      await tester.pump();
      expect(_rowPosition(tester).pixels, 0);
      expect(_timePosition(tester).pixels, x);
      expect(_row(_news), findsNothing);
      expect(_row(_espn), findsOneWidget);
    });

    testGuide('is the same after the video was in fullscreen', (tester) async {
      final container = await _pump(tester);
      _rowPosition(tester).jumpTo(100);
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(21, 40)));
      await tester.pump();
      final before = tester.getRect(_block('The Long Movie'));

      await _show(tester, container, const SizedBox());
      await tester.pump();
      await _show(tester, container, const GuideGrid());
      await tester.pump();
      expect(tester.getRect(_block('The Long Movie')),
          rectMoreOrLessEquals(before, epsilon: 0.1));
      expect(_rowPosition(tester).pixels, 100);

      // All of that is over three hours later.
      await _show(tester, container, const SizedBox());
      _clockOf(container).set(_at(23, 7));
      await _show(tester, container, const GuideGrid());
      await tester.pump();
      expect(_xOf(tester, _at(23, 7), now: _at(23, 7)),
          moreOrLessEquals(268, epsilon: 0.1));
    });

    testGuide('is now again, unless the user has left it', (tester) async {
      final container = await _pump(tester);
      await _show(tester, container, const SizedBox());
      _clockOf(container).set(_at(20, 27));
      await _show(tester, container, const GuideGrid());
      await tester.pump();
      expect(_xOf(tester, _at(20, 27), now: _at(20, 27)),
          moreOrLessEquals(268, epsilon: 0.1));

      // A time that was chosen in the meantime comes first.
      await tester.dragFrom(const Offset(900, 300), const Offset(-300, 0));
      await _settle(tester);
      await _show(tester, container, const SizedBox());
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      await _show(tester, container, const GuideGrid());
      await tester.pump();
      expect(_xOf(tester, _at(22), now: _at(20, 27)),
          moreOrLessEquals(188, epsilon: 0.1));
    });

    testGuide('is the same time when the player takes a part of the width',
        (tester) async {
      await _pump(tester);
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(21, 40)));
      await tester.pump();
      for (final width in [880.0, 620.0, 1000.0]) {
        tester.view.physicalSize = Size(width, 620);
        await tester.pump();
        expect(
          _xOf(tester, _at(21, 40), width: width),
          moreOrLessEquals(_stationWidth(width), epsilon: 0.1),
        );
        final title = tester.getRect(find.text('The Long Movie'));
        expect(title.left, _stationWidth(width) + 10);
      }
    });

    testGuide('stays while more is loaded', (tester) async {
      final repository = _Repository(_programs);
      await _pump(tester, repository: repository);
      repository.gate = Completer();
      final position = _timePosition(tester);
      final pieces = repository.asked.length;
      while (repository.asked.length == pieces) {
        position.jumpTo(position.pixels + 130);
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
      final shown = find.byType(GridBlock).evaluate().length;
      expect(shown, greaterThan(20));
      repository.gate!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byType(GridBlock).evaluate().length,
          greaterThanOrEqualTo(shown));

      // It is asked for before it can be seen.
      final loadedTo = repository.asked.reduce((a, b) => a.isAfter(b) ? a : b);
      expect(_xOf(tester, loadedTo), greaterThan(1000));
    });

    testGuide('is an error with a way to try again', (tester) async {
      final repository = FakeEpgRepository(_programs)..isBroken = true;
      final container = await _pump(tester, repository: repository);
      await tester.pump();
      expect(find.byType(AppErrorView), findsOneWidget);

      // Nothing of this has a table to work on.
      container.read(guideStepProvider.notifier).later();
      container.read(guideTimeProvider.notifier).goTo(_at(22));
      container.read(guideFilterProvider.notifier).select('US Sports');
      await tester.pump();

      repository.isBroken = false;
      container.read(guideChangesProvider.notifier).reload();
      await tester.pump();
      await tester.pump();
      expect(find.byType(AppErrorView), findsNothing);
      expect(_xOf(tester, _at(22)), moreOrLessEquals(188, epsilon: 0.1));
    });
  });

  group('Keyboard', () {
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await _settle(tester);
    }

    /// The titles of the programs, or the name of the station, with the focus.
    List<String> focused(WidgetTester tester) => [
          for (final block in tester.widgetList<GridBlock>(find.byType(GridBlock)))
            if (block.isFocused) block.label.split(',').first,
          for (final station
              in tester.widgetList<GridStation>(find.byType(GridStation)))
            if (station.isFocused) station.station.name,
        ];

    testGuide('Tab goes to the stations, the programs, and out again',
        (tester) async {
      await _pump(tester);
      expect(focused(tester), isEmpty);
      await press(tester, LogicalKeyboardKey.tab);
      expect(find.text('Toolbar'), findsOneWidget);
      expect(focused(tester), isEmpty);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(tester), ['ESPN']);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(tester), ['Game Night']);
      expect(tester.widget<GridBlock>(_block('Game Night')).border.width, 2);

      // The button that tells more.
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(tester), isEmpty);
      final button = find.descendant(
        of: _block('Game Night'),
        matching: find.byTooltip('About this program'),
      );
      expect(button, findsOneWidget);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_inDetails('Game Night'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(Dialog), findsNothing);

      // From there on to a program, and out.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), ['SportsCenter']);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(tester), isEmpty);
      expect(button, findsNothing);
    });

    testGuide('the arrow keys go to the neighbors', (tester) async {
      await _pump(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['City News']);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), ['City Report']);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), ['Weather for the Week']);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), ['Night News']);
      // At the same time in the other rows.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), ['Late Talk']);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['Night News']);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['The Long Movie']);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), ['Night News']);
      for (final title in [
        'Weather for the Week',
        'City Report',
        'Headlines',
        'City News',
      ]) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
        expect(focused(tester), [title]);
      }
      // Up from the first station leads out.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), ['ESPN']);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), isEmpty);
    });

    testGuide('the button of a program is in sight', (tester) async {
      await _pump(tester);
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['The Long Movie']);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(tester), isEmpty);
      expect(tester.getRect(_infoButton).right, lessThanOrEqualTo(1000.1));
      await press(tester, LogicalKeyboardKey.enter);
      expect(_inDetails('The Long Movie'), findsOneWidget);
    });

    testGuide('a program without room for its texts tells them',
        (tester) async {
      await _pump(tester);
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['The Long Movie']);
      expect(find.textContaining('\n'), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(tester), ['Weather for the Week']);
      final texts = find.text('Weather for the Week\n8:30 PM to 8:40 PM');
      expect(texts, findsOneWidget);
      // Below the program, also after the table has moved.
      final before = tester.getRect(texts);
      _timePosition(tester).jumpTo(_timePosition(tester).pixels - 50);
      await tester.pump();
      await tester.pump();
      expect(tester.getRect(texts).left,
          moreOrLessEquals(before.left + 50, epsilon: 0.1));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['The Long Movie']);
      expect(texts, findsNothing);

      // The wheel moves the program away from it.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(texts, findsOneWidget);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      // Where nothing is that has a tooltip of its own.
      await tester.sendEventToBinding(
          mouse.hover(Offset(600, tester.getCenter(_row(_news)).dy)));
      expect(texts, findsOneWidget);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
      await _settle(tester);
      expect(focused(tester), ['Weather for the Week']);
      expect(texts, findsNothing);
    });

    testGuide('from a time with nothing on to the next program',
        (tester) async {
      final programs = [
        _program(_espn, 'First', _at(20), _at(21)),
        _program(_espn, 'Second', _at(21), _at(22)),
        _program(_espn, 'Third', _at(22), _at(23)),
        _program(_espn, 'Next day', _at(24 + 23), _at(24 + 24)),
      ];
      final container =
          await _pump(tester, stations: [_espn], programs: programs);
      container.read(guideTimeProvider.notifier).goTo(_at(24 + 12));
      await _settle(tester);
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(focused(tester), isEmpty);

      var presses = 0;
      while (focused(tester).isEmpty && presses < 12) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
        presses++;
      }
      expect(focused(tester), ['Third']);
      final third = tester.getRect(_block('Third'));
      expect(third.right, greaterThan(188));
      expect(third.left, lessThan(1000));
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focused(tester), ['Second']);

      // And to the other side.
      container.read(guideFilterProvider.notifier).select('US Sports');
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(24 + 12)));
      await _settle(tester);
      expect(focused(tester), isEmpty);
      presses = 0;
      while (focused(tester).isEmpty && presses < 12) {
        await press(tester, LogicalKeyboardKey.arrowRight);
        presses++;
      }
      expect(focused(tester), ['Next day']);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_inDetails('Next day'), findsOneWidget);
    });

    testGuide('on a program as soon as there is one', (tester) async {
      final repository = FakeEpgRepository(_programs)..gate = Completer();
      await _pump(tester, repository: repository);
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(focused(tester), isEmpty);
      repository.gate!.complete();
      await _settle(tester);
      expect(focused(tester), ['Game Night']);
    });

    testGuide('a row with nothing in sight is left out', (tester) async {
      await _pump(tester);
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(24)));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      // ESPN and City News have nothing after midnight.
      expect(focused(tester), ['The Long Movie']);
      final x = _timePosition(tester).pixels;
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester), ['Show 9 of Station 4']);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(focused(tester), ['The Long Movie']);
      expect(_timePosition(tester).pixels, x);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), isEmpty);
    });

    testGuide('what has the focus is in sight', (tester) async {
      await _pump(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      void expectInSight() {
        final block = find.byWidgetPredicate(
            (widget) => widget is GridBlock && widget.isFocused);
        final rect = tester.getRect(block);
        final table = tester.getRect(find.byType(GuideGrid));
        expect(rect.top, greaterThanOrEqualTo(table.top + 36 - 0.1));
        expect(rect.bottom, lessThanOrEqualTo(table.bottom + 0.1));
        expect(min(rect.right, 1000) - max(rect.left, 188), greaterThan(40),
            reason: '${focused(tester)}');
      }

      for (var i = 0; i < 14; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
        expectInSight();
      }
      expect(_rowPosition(tester).pixels, greaterThan(0));
      for (var i = 0; i < 12; i++) {
        await press(tester, LogicalKeyboardKey.arrowRight);
        expectInSight();
      }
      expect(focused(tester), ['Show 17 of Station 15']);
      await press(tester, LogicalKeyboardKey.pageUp);
      expectInSight();
      await press(tester, LogicalKeyboardKey.pageUp);
      await press(tester, LogicalKeyboardKey.pageUp);
      expectInSight();
      expect(_rowPosition(tester).pixels, lessThan(200));

      // Also while the key is held.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 30));
        expectInSight();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await _settle(tester);

      // After the user has moved on, it starts there.
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      _rowPosition(tester).jumpTo(0);
      _timePosition(tester).jumpTo(_offsetOf(tester, _at(20)));
      await tester.pump();
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      expectInSight();
      expect(focused(tester), ['Game Night']);
    });

    testGuide('Enter and Space press', (tester) async {
      final container = await _pump(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_watched(container), [20]);
      await tester.pump(const Duration(seconds: 1));

      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester), ['Game Night']);
      await press(tester, LogicalKeyboardKey.space);
      expect(_watched(container), [20, 10]);
      await tester.pump(const Duration(seconds: 1));

      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(_inDetails('Game Night'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      await tester.pump(const Duration(seconds: 1));
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_inDetails('SportsCenter'), findsOneWidget);
      expect(_watched(container), [20, 10]);
    });
  });

  group('Screen readers', () {
    testGuide('get one button for each program', (tester) async {
      final semantics = tester.ensureSemantics();
      final container = await _pump(tester);
      expect(
        tester.getSemantics(_block('Game Night')),
        isSemantics(
          label: 'Game Night, 6:00 PM to 9:00 PM, ESPN, On now',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      final later = tester.getSemantics(_block('SportsCenter'));
      expect(later.label, 'SportsCenter, 9:00 PM to 10:00 PM, ESPN');
      expect(later.childrenCount, 0);
      expect(find.semantics.byLabel('Watch ESPN'), findsOne);

      // Only what can be seen of a program that has begun long ago.
      final node = tester.getSemantics(_block('The Long Movie'));
      expect(node.rect.width, moreOrLessEquals(1000 - 188, epsilon: 0.1));

      tester.semantics.tap(find.semantics.byLabel(RegExp('^City Report')));
      await tester.pump();
      expect(_watched(container), [20]);
      semantics.dispose();
    });

    testGuide('can go on to what is out of sight', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      final x = _timePosition(tester).pixels;
      final next = tester.getRect(_block('Late Talk'));
      expect(next.right, greaterThan(1000));
      tester.semantics.showOnScreen(find.semantics.byLabel(RegExp('^Late Talk')));
      await tester.pump();
      expect(_timePosition(tester).pixels, greaterThan(x));
      expect(tester.getRect(_block('Late Talk')).right,
          moreOrLessEquals(1000, epsilon: 0.1));
      semantics.dispose();
    });
  });
}

/// Also those that are just out of sight.
int _countOf<T extends Widget>() =>
    find.byType(T, skipOffstage: false).evaluate().length;

Finder _inDetails(String title) =>
    find.descendant(of: find.byType(Dialog), matching: find.text(title));

ScrollPosition _positionOf(WidgetTester tester, Axis axis) => tester
    .stateList<ScrollableState>(find.descendant(
      of: find.byType(GuideGrid),
      matching: find.byType(Scrollable),
    ))
    .firstWhere((state) => axisDirectionToAxis(state.axisDirection) == axis)
    .position;

ScrollPosition _timePosition(WidgetTester tester) =>
    _positionOf(tester, Axis.horizontal);

ScrollPosition _rowPosition(WidgetTester tester) =>
    _positionOf(tester, Axis.vertical);

/// How far the table has to be scrolled for [time] to be at the left edge.
double _offsetOf(WidgetTester tester, DateTime time) =>
    _timePosition(tester).pixels + _xOf(tester, time) - 188;
