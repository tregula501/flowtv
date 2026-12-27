import 'package:fake_async/fake_async.dart';
import 'package:flowtv/presentation/providers/player/retry_controller.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_player.dart';

void main() {
  late RetryController controller;
  late FakePlayer player;
  late PlayerState state;
  final channel = testChannel(1);

  void update(PlayerState Function(PlayerState) transform) {
    state = transform(state);
  }

  void fail([String error = 'Stream ended']) => controller.handleStreamError(
        error,
        player: player,
        channel: channel,
        updateState: update,
      );

  setUp(() {
    controller = RetryController();
    player = FakePlayer();
    state = const PlayerState();
    controller.hasPlaybackStarted = () => player.isAudible;
  });

  tearDown(() => controller.dispose());

  test('reconnects to a channel that comes back', () {
    fakeAsync((async) {
      player.alive.add(channel.streamUrl);
      fail();
      expect(state.isReconnecting, isTrue);
      expect(state.retryAttempt, 1);

      async.elapse(const Duration(seconds: 5));
      expect(player.opened, ['1']);
      expect(player.isAudible, isTrue);
      expect(state.isReconnecting, isFalse);
      expect(state.error, isNull);
    });
  });

  test('tries three times before giving up on a silent channel', () {
    fakeAsync((async) {
      fail();
      async.elapse(const Duration(minutes: 1));

      expect(player.opened, ['1', '1', '1']);
      expect(state.isReconnecting, isFalse);
      expect(state.isBuffering, isFalse);
      expect(state.error, contains('after 3 retry attempts'));
      expect(player.calls.last, 'stop', reason: 'must free the connection');
    });
  });

  test('a refused connection fails the attempt without waiting it out', () {
    fakeAsync((async) {
      player.onDeadOpen = (_) => fail('Failed to open');
      fail();
      // 1s + 2s + 4s of backoff, each up to 25% longer, and 1s per attempt.
      async.elapse(const Duration(seconds: 12));

      expect(player.opened, ['1', '1', '1']);
      expect(state.error, contains('Failed to open'));
    });
  });

  test('several reports of one failure use up one attempt', () {
    fakeAsync((async) {
      fail('tcp: Connection failed');
      fail('Failed to open');
      fail('Stream ended');
      fail('Stream ended');

      expect(controller.retryAttempt, 1);
      expect(state.error, isNull);
      expect(state.isReconnecting, isTrue);
    });
  });

  test('cancelling while waiting to retry never reopens the channel', () {
    fakeAsync((async) {
      fail();
      controller.cancelRetry(update);
      async.elapse(const Duration(minutes: 1));

      expect(player.opened, isEmpty);
      expect(state.isReconnecting, isFalse);
    });
  });

  test('cancelling at any moment of a running attempt stops it for good', () {
    // Attempts start after 0.75s to 1.25s. Cover the whole attempt.
    for (var ms = 1300; ms < 9000; ms += 100) {
      fakeAsync((async) {
        controller = RetryController()..hasPlaybackStarted = () => false;
        player = FakePlayer();
        state = const PlayerState();

        fail();
        async.elapse(Duration(milliseconds: ms));
        controller.cancelRetry(update);
        final openedBefore = player.opened.length;
        async.elapse(const Duration(minutes: 1));

        expect(player.opened.length, openedBefore, reason: 'cancelled at $ms');
        expect(state.isReconnecting, isFalse, reason: 'cancelled at $ms');
        expect(state.error, isNull, reason: 'cancelled at $ms');
      });
    }
  });

  test('a stream that dies right after every reconnect is given up', () {
    fakeAsync((async) {
      player.alive.add(channel.streamUrl);
      fail();
      for (var i = 0; i < 3; i++) {
        while (!player.isAudible) {
          async.elapse(const Duration(milliseconds: 100));
        }
        async.elapse(const Duration(seconds: 3));
        player.drop();
        fail();
      }
      expect(state.error, contains('after 3 retry attempts'));
    });
  });

  test('a stream that recovered properly gets its attempts back', () {
    fakeAsync((async) {
      player.alive.add(channel.streamUrl);
      for (var i = 0; i < 5; i++) {
        fail();
        async.elapse(const Duration(seconds: 25));
        expect(player.isAudible, isTrue, reason: 'drop $i');
        player.drop();
      }
      expect(state.error, isNull);
    });
  });

  test('does nothing without a channel or with auto-retry off', () {
    fakeAsync((async) {
      controller.handleStreamError('x',
          player: player, channel: null, updateState: update);
      controller.autoRetryEnabled = false;
      fail();
      async.elapse(const Duration(minutes: 1));

      expect(player.calls, isEmpty);
      expect(state.isReconnecting, isFalse);
    });
  });
}
