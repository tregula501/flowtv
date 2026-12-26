import 'package:clock/clock.dart';
import 'package:flowtv/presentation/providers/player/playback_progress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late PlaybackProgress progress;

  void at(int ms, int positionMs) {
    withClock(
      Clock.fixed(DateTime(2026).add(Duration(milliseconds: ms))),
      () => progress.onPosition(Duration(milliseconds: positionMs)),
    );
  }

  setUp(() => progress = PlaybackProgress());

  test('has not started before the position moves', () {
    expect(progress.started, isFalse);
    at(1000, 0);
    expect(progress.started, isFalse);
  });

  test('starts once the position has kept moving', () {
    at(0, 40);
    at(200, 240);
    expect(progress.started, isFalse);
    at(500, 540);
    expect(progress.started, isTrue);
  });

  test('a single frame that never advances is not a start', () {
    at(0, 40);
    at(2000, 40);
    expect(progress.started, isFalse);
  });

  test('a burst of late events from the previous stream is not a start', () {
    at(0, 100000);
    at(5, 100040);
    at(10, 100080);
    expect(progress.started, isFalse);
  });

  test('stays started through rebuffering and is cleared by a stop', () {
    at(0, 40);
    at(500, 540);
    at(9000, 540);
    expect(progress.started, isTrue);
    at(9100, 0);
    expect(progress.started, isFalse);
  });
}
