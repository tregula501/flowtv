import 'dart:async';

import 'package:flowtv/data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import 'package:flowtv/data/repositories/epg_repository.dart';
import 'package:flowtv/domain/entities/guide.dart';
import 'package:flowtv/presentation/providers/epg_provider.dart';
import 'package:flowtv/presentation/providers/guide_provider.dart';
import 'package:flowtv/presentation/providers/today_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'today_fixtures.dart';

/// Reads programs from a list instead of the database.
class FakeEpgRepository extends Fake implements EpgRepository {
  FakeEpgRepository(this.programs);

  List<EpgProgram> programs;

  /// Reading takes until this is done.
  Completer<void>? gate;
  bool isBroken = false;

  @override
  Future<Map<String, List<EpgProgram>>> getProgramsForTimeRange(
    DateTime from,
    DateTime to, {
    Duration atLeast = Duration.zero,
  }) async {
    await gate?.future;
    if (isBroken) throw Exception('The database is locked');
    final found = <String, List<EpgProgram>>{};
    for (final program in programs) {
      if (program.startTime.isBefore(to) && program.endTime.isAfter(from)) {
        found.putIfAbsent(program.channelId, () => []).add(program);
      }
    }
    return found;
  }

  @override
  Future<EpgCoverage> getCoverage(DateTime time) async => {
        for (final program in programs)
          if (program.endTime.isAfter(time))
            program.channelId: (
              times: program.channelId.hashCode,
              until: program.endTime,
            ),
      };
}

/// Does not listen to the database.
class FakeGuideChanges extends GuideChangesNotifier {
  int reloads = 0;

  @override
  int build() => 0;

  @override
  void reload() {
    reloads++;
    state++;
  }
}

GuideStation testStation(
  int id,
  String name, {
  String group = 'US Sports',
  bool isFavorite = false,
  List<String> others = const [],
}) =>
    GuideStation(guideId: 'station$id', channels: [
      for (final (i, channelName) in [name, ...others].indexed)
        listedChannel(
          id + i,
          channelName,
          group: group,
          epgId: 'station$id',
          isFavorite: isFavorite && i == 0,
        ),
    ]);

/// Channels of [stations], for a list of all channels.
List<Channel> channelsOf(List<GuideStation> stations) =>
    [for (final station in stations) ...station.channels];

/// A test of something that shows the guide. What it has read stays in memory for
/// half a minute, on a timer that must not outlive the test.
void testGuide(String description, Future<void> Function(WidgetTester) body) =>
    testWidgets(description, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

/// What the TV guide reads, without a database. The clock and the channels come
/// from elsewhere.
List<Override> guideOverrides({
  AsyncValue<List<GuideStation>> stations = const AsyncData([]),
  List<EpgProgram> programs = const [],
  FakeEpgRepository? repository,
  DateTime? from,
  Duration length = const Duration(days: 3),
}) {
  final start = (from ?? testNow).subtract(const Duration(minutes: 30));
  // The table is never shorter, as in the real provider.
  const least = Duration(hours: 6);
  return [
    guideStationsProvider.overrideWithValue(stations),
    guideSpanProvider.overrideWithValue(
        (from: start, to: start.add(length < least ? least : length))),
    guideEndProvider.overrideWithValue(start.add(length)),
    guideChangesProvider.overrideWith(FakeGuideChanges.new),
    epgRepositoryProvider
        .overrideWithValue(repository ?? FakeEpgRepository(programs)),
  ];
}
