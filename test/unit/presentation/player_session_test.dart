import 'dart:math';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show Media;

import '../../helpers/fake_player.dart';
import '../../helpers/test_database.dart';

/// Notes how many streams had been opened when it was asked to let go of the TV.
class _FakeCast extends CastControllerNotifier {
  static late FakePlayers players;
  static final openedBefore = <int>[];

  @override
  CastState build() => const CastState();

  @override
  Future<void> releaseStream() async =>
      openedBefore.add(players.created.first.opened.length);
}

/// Drives the real player controller against a fake native player.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(mockWakelock);

  final a = testChannel(1);
  final b = testChannel(2);

  late FakeGate gate;

  void run(
    void Function(FakeAsync async, PlayerControllerNotifier controller,
            FakePlayer player, PlayerState Function() state)
        body, {
    void Function(ProviderContainer container)? prepare,
  }) {
    fakeAsync((async) {
      final players = _FakeCast.players = FakePlayers();
      _FakeCast.openedBefore.clear();
      final container = ProviderContainer(overrides: [
        ...players.overrides,
        castControllerProvider.overrideWith(_FakeCast.new),
      ]);
      gate = players.gate;
      container.listen(playerControllerProvider, (_, _) {});
      prepare?.call(container);
      final controller = container.read(playerControllerProvider.notifier);
      final player = players.created.single
        ..alive.addAll([a.streamUrl, b.streamUrl]);

      body(async, controller, player,
          () => container.read(playerControllerProvider));

      container.dispose();
      async.elapse(const Duration(minutes: 1));
    });
  }

  test('plays a channel', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 8));
      expect(player.isAudible, isTrue);
      expect(state().error, isNull);
    });
  });

  group('when all connections are in use', () {
    test('closes its own before it asks, and opens when one is free', () {
      run((async, controller, player, state) {
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 6));
        gate.isBusy = true;
        controller.playChannel(b);
        async.elapse(const Duration(seconds: 8));
        expect(gate.asked, [(channel: '1', open: 0), (channel: '2', open: 0)]);
        expect(player.opened, ['1']);
        expect(state().isWaitingForConnection, isTrue);
        expect(state().isBuffering, isTrue);
        expect(state().error, isNull, reason: 'nobody has failed yet');

        gate.isBusy = false;
        async.elapse(const Duration(seconds: 2));
        expect(player.opened, ['1', '2']);
        expect(player.isAudible, isTrue);
        expect(state().isWaitingForConnection, isFalse);
        expect(state().isOpening, isFalse);
      });
    });

    test('only the last of several channels is opened', () {
      run((async, controller, player, state) {
        gate.isBusy = true;
        for (final channel in [a, b, a, b]) {
          controller.playChannel(channel);
          async.elapse(const Duration(milliseconds: 300));
        }
        gate.isBusy = false;
        async.elapse(const Duration(seconds: 6));
        expect(player.opened, ['2']);
      });
    });

    test('closing the player ends the wait', () {
      run((async, controller, player, state) {
        gate.isBusy = true;
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 1));
        controller.stop();
        gate.isBusy = false;
        async.elapse(const Duration(seconds: 6));
        expect(player.opened, isEmpty);
        expect(state().isActive, isFalse);
        expect(state().isWaitingForConnection, isFalse);
        expect(state().isBuffering, isFalse);
      });
    });

    test('pausing, or leaving the app, means it does not start later', () {
      run((async, controller, player, state) {
        gate.isBusy = true;
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 1));
        expect(state().isActive, isTrue, reason: 'or the app would not pause');
        controller.playPause();
        async.elapse(const Duration(seconds: 1));
        expect(state().isActive, isFalse);
        gate.isBusy = false;
        async.elapse(const Duration(seconds: 6));
        expect(player.opened, isEmpty);
        expect(state().isBuffering, isFalse);

        controller.playPause();
        async.elapse(const Duration(seconds: 6));
        expect(player.opened, ['1']);
        expect(player.isAudible, isTrue);
      });
    });

    test('a reconnect waits too, without using up its attempts', () {
      run((async, controller, player, state) {
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 12));
        gate.isBusy = true;
        player.drop();
        async.elapse(const Duration(seconds: 9));
        expect(player.opened, ['1']);
        expect(state().isReconnecting, isTrue);
        gate.isBusy = false;
        async.elapse(const Duration(seconds: 3));
        expect(player.opened, ['1', '1']);
        expect(player.isAudible, isTrue);
        expect(state().isReconnecting, isFalse);
      });
    });
  });

  test('closing the player during a reconnect stays silent', () {
    for (var ms = 0; ms < 10000; ms += 250) {
      run((async, controller, player, state) {
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 6));
        player.drop();
        async.elapse(Duration(milliseconds: ms));

        controller.stop();
        async.elapse(const Duration(minutes: 1));
        expect(player.isAudible, isFalse, reason: 'closed after $ms ms');
        expect(player.current, isNull, reason: 'closed after $ms ms');
      });
    }
  });

  test('switching channel during a reconnect keeps the new channel', () {
    for (var ms = 0; ms < 10000; ms += 250) {
      run((async, controller, player, state) {
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 6));
        player.drop();
        async.elapse(Duration(milliseconds: ms));

        controller.playChannel(b);
        async.elapse(const Duration(minutes: 1));
        expect(player.current, b.streamUrl, reason: 'switched after $ms ms');
        expect(player.isAudible, isTrue, reason: 'switched after $ms ms');
        expect(state().isReconnecting, isFalse);
      });
    }
  });

  test('switching channel right after pressing refresh keeps the new one', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      controller.refreshChannel(a);
      async.elapse(const Duration(milliseconds: 100));
      controller.playChannel(b);
      async.elapse(const Duration(seconds: 10));
      expect(player.current, b.streamUrl);
    });
  });

  test('refresh answers at once, also on a server that hangs', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      expect(state().isBuffering, isFalse);
      player.hangsOnStop = true;
      controller.refreshChannel(a);
      expect(state().isBuffering, isTrue);
      expect(state().isActive, isTrue);
      async.elapse(const Duration(milliseconds: 2900));
      expect(player.opened, ['1']);
      async.elapse(const Duration(milliseconds: 200));
      expect(player.opened, ['1', '1']);
    });
  });

  test('knows whether there was a picture', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(milliseconds: 400));
      expect(state().hasNoPicture, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(state().hasNoPicture, isFalse);

      player.freeze();
      expect(state().isBuffering, isTrue);
      expect(state().hasNoPicture, isFalse, reason: 'only a stall');

      player.alive.clear();
      player.drop();
      async.elapse(const Duration(milliseconds: 100));
      expect(state().hasNoPicture, isTrue);
      expect(state().hadPicture, isTrue);
      async.elapse(const Duration(minutes: 2));
      expect(state().error, isNotNull);
      expect(state().hadPicture, isTrue);

      controller.playChannel(b);
      expect(state().hadPicture, isFalse);
      async.elapse(const Duration(seconds: 6));
      expect(state().error, isNotNull);
      expect(state().hadPicture, isFalse);
    });
  });

  test('what is left of the stream before is not a picture', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.alive.clear();
      // The server does not close it, so it goes on for a while.
      player.hangsOnStop = true;
      controller.playChannel(b);
      async.elapse(const Duration(seconds: 2));
      expect(player.opened, ['1']);
      async.elapse(const Duration(seconds: 2));
      expect(player.opened, ['1', '2']);
      expect(state().hadPicture, isFalse);
      expect(state().isBuffering, isTrue);
      async.elapse(const Duration(seconds: 6));
      expect(state().error, isNotNull);
      expect(state().hadPicture, isFalse);
    });
  });

  test('the volume is shown before the player answers', () {
    run((async, controller, player, state) {
      controller.setVolume(0.4);
      expect(state().volume, 0.4);
      async.flushMicrotasks();
      expect(player.volume, 40);
    });
  });

  test('sound comes back as loud as it was', () {
    for (final volume in [1.0, 0.4]) {
      run((async, controller, player, state) {
        controller.setVolume(volume);
        controller.keepVolume();
        controller.toggleMute();
        expect(player.volume, 0);
        expect(state().isMuted, isTrue);
        expect(state().volume, volume);
        controller.toggleMute();
        expect(player.volume, volume * 100);

        void expectBack() {
          expect(state().isSilent, isTrue);
          controller.toggleMute();
          expect(player.volume, volume * 100);
          expect(state().volume, volume);
          expect(state().isSilent, isFalse);
        }

        // Dragged to the end, over everything in between.
        async.elapse(const Duration(seconds: 2));
        controller.setVolume(0.1);
        controller.setVolume(0);
        controller.keepVolume();
        expectBack();

        // With the arrow keys, which let go of the slider after every step.
        async.elapse(const Duration(seconds: 2));
        for (var steps = (volume / 0.05).round(); steps > 0; steps--) {
          controller.setVolume(max(0, state().volume - 0.05));
          controller.keepVolume();
          async.elapse(const Duration(milliseconds: 300));
        }
        expectBack();
      });
    }
  });

  test('the volume is there again at the next start, but not silence',
      () async {
    final db = useTestDatabase();
    var now = DateTime(2026);
    Future<double> stored() async =>
        (await db.select(db.appSettingsTable).getSingle()).volume;
    (PlayerControllerNotifier, FakePlayer, PlayerState Function()) start() {
      final players = FakePlayers();
      final container = ProviderContainer(overrides: players.overrides);
      addTearDown(container.dispose);
      final controller = container.read(playerControllerProvider.notifier);
      return (
        controller,
        players.created.single,
        () => container.read(playerControllerProvider)
      );
    }

    final (controller, _, _) = start();
    await pumpEventQueue();
    Future<void> letGoAt(double volume) {
      now = now.add(const Duration(seconds: 2));
      return withClock(Clock.fixed(now), () async {
        await controller.setVolume(volume);
        await controller.keepVolume();
      });
    }

    await letGoAt(0.4);
    expect(await stored(), 0.4);
    controller.toggleMute();
    await controller.keepVolume();
    controller.toggleMute();
    // Close to the end there is nothing to hear either.
    for (final silence in [0.0, 0.004, 0.03]) {
      await letGoAt(silence);
      expect(await stored(), 0.4);
    }

    final (_, player, state) = start();
    await pumpEventQueue();
    expect(state().volume, 0.4);
    expect(player.volume, 40);
  });

  test('closing the player right after pressing refresh stays closed', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      controller.refreshChannel(a);
      async.elapse(const Duration(milliseconds: 100));
      controller.stop();
      async.elapse(const Duration(seconds: 10));
      expect(player.current, isNull);
    });
  });

  test('a stream that rebuffers 5s after opening is not declared dead', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(milliseconds: 4900));
      player.freeze();
      async.elapse(const Duration(seconds: 3));
      expect(player.current, a.streamUrl);
      expect(state().error, isNull);
    });
  });

  test('a silent channel shows an error and frees the connection', () {
    run((async, controller, player, state) {
      player.alive.clear();
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      expect(state().error, contains('not sending any data'));
      expect(player.current, isNull);
    });
  });

  test('a large buffer may take its time to fill', () {
    run((async, controller, player, state) {
      player.alive.clear();
      controller.playChannel(a);
      for (var s = 1; s <= 15; s++) {
        async.elapse(const Duration(seconds: 1));
        player.emitBuffered(Duration(seconds: s));
        expect(state().isBuffering, isTrue,
            reason: 'nothing to see yet after $s s');
        expect(state().error, isNull);
      }
      player.alive.add(a.streamUrl);
      player.open(Media(a.streamUrl));
      async.elapse(const Duration(seconds: 2));
      expect(state().isBuffering, isFalse);
      expect(player.isAudible, isTrue);
    });
  });

  test('a channel that goes silent before it has started shows an error', () {
    run((async, controller, player, state) {
      player.alive.clear();
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 1));
      player.emitBuffered(const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 10));
      expect(state().error, contains('not sending any data'));
      expect(state().isBuffering, isFalse);
      expect(player.current, isNull);
    });
  });

  test('nothing seems to load once the player is paused or closed', () {
    run((async, controller, player, state) {
      player.alive.clear();
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 1));
      controller.pause();
      async.elapse(const Duration(seconds: 1));
      expect(state().isBuffering, isFalse);
      controller.play();
      expect(state().isBuffering, isTrue);
      controller.stop();
      async.elapse(const Duration(seconds: 1));
      expect(state().isBuffering, isFalse);
    });
  });

  test('pausing right after opening does not count as a dead channel', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 1));
      controller.pause();
      async.elapse(const Duration(seconds: 30));
      expect(state().error, isNull);

      controller.play();
      async.elapse(const Duration(seconds: 6));
      expect(player.isAudible, isTrue);
      expect(state().error, isNull);
    });
  });

  test('pausing during a reconnect is respected, and play reopens', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.drop();
      async.elapse(const Duration(milliseconds: 300));
      expect(state().isActive, isTrue);

      controller.playPause();
      async.elapse(const Duration(minutes: 1));
      expect(player.isAudible, isFalse);
      expect(state().isActive, isFalse);

      controller.playPause();
      async.elapse(const Duration(seconds: 6));
      expect(player.isAudible, isTrue);
    });
  });

  test('damaged audio packets do not interrupt playback', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      for (var i = 0; i < 6; i++) {
        player.emitError('Error decoding audio.');
        async.elapse(const Duration(milliseconds: 200));
      }
      async.elapse(const Duration(seconds: 10));
      expect(player.opened, ['1']);
      expect(state().error, isNull);
    });
  });

  test('a network error on a stream that keeps playing is ignored', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.emitError('tcp: Connection to tcp://example.test:80 failed');
      async.elapse(const Duration(seconds: 10));
      expect(player.opened, ['1']);
    });
  });

  test('a network error on a stream that froze reconnects', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.freeze();
      player.emitError('tcp: Connection to tcp://example.test:80 failed');
      async.elapse(const Duration(seconds: 12));
      expect(player.opened, ['1', '1']);
      expect(player.isAudible, isTrue);
      expect(state().isReconnecting, isFalse);
    });
  });

  test('keeps trying while the server is silent and recovers when it is back',
      () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.alive.clear();
      player.drop();
      async.elapse(const Duration(seconds: 9));
      expect(player.isAudible, isFalse);
      expect(state().isReconnecting, isTrue);

      player.alive.add(a.streamUrl);
      async.elapse(const Duration(seconds: 15));
      expect(player.isAudible, isTrue);
      expect(state().isReconnecting, isFalse);
      expect(state().error, isNull);
    });
  });

  test('gives up for good when the provider cannot be reached', () {
    run((async, controller, player, state) {
      // What mpv reports for every attempt when the network is down.
      player.onDeadOpen = (_) {
        player.emitError('tcp: Failed to resolve hostname example.test');
        player.emitError('Failed to open x.');
      };
      player.alive.clear();
      controller.playChannel(a);
      async.elapse(const Duration(minutes: 2));
      expect(player.opened, hasLength(4), reason: 'one open, three retries');
      expect(state().error, contains('Connection lost'));
    });
  });

  test('a late error does not wipe the message about a silent channel', () {
    run((async, controller, player, state) {
      player.alive.clear();
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 4));
      player.emitError('tcp: Connection reset');
      async.elapse(const Duration(minutes: 1));
      expect(player.opened, hasLength(1));
      expect(state().error, contains('not sending any data'));
    });
  });

  test('a large buffer gets the time it needs to fill after a drop', () {
    run((async, controller, player, state) {
      controller.setBufferSize(BufferSize.large);
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      player.startDelay = const Duration(seconds: 14);
      player.drop();
      async.elapse(const Duration(seconds: 30));
      expect(player.opened, ['1', '1']);
      expect(player.isAudible, isTrue);
      expect(state().isReconnecting, isFalse);
    });
  });

  test('a stream that comes good between two attempts is kept', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      // The first attempt lasts 13s with the default buffer, and the second
      // one starts at least 1.5s after it.
      player.startDelay = const Duration(milliseconds: 13200);
      player.drop();
      async.elapse(const Duration(seconds: 40));
      expect(player.opened, ['1', '1']);
      expect(player.isAudible, isTrue);
    });
  });

  test('a track without a decoder does not stop the other one', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 1));
      player.emitError("Failed to initialize a decoder for codec 'x'.");
      async.elapse(const Duration(seconds: 20));
      expect(player.opened, ['1']);
      expect(player.isAudible, isTrue);
    });
  });

  test('an error while paused does not start playback', () {
    for (final error in ['tcp: timed out', 'Failed to open x.']) {
      run((async, controller, player, state) {
        controller.playChannel(a);
        async.elapse(const Duration(seconds: 6));
        controller.pause();
        async.elapse(const Duration(seconds: 1));
        player.emitError(error);
        async.elapse(const Duration(minutes: 1));
        expect(player.opened, ['1'], reason: error);
        expect(player.isAudible, isFalse, reason: error);

        controller.playPause();
        async.elapse(const Duration(seconds: 6));
        expect(player.isAudible, isTrue, reason: error);
      });
    }
  });

  test('a film that has ended stays ended until play is pressed', () {
    final film = testChannel(3, isVod: true);
    run((async, controller, player, state) {
      player.alive.add(film.streamUrl);
      controller.playChannel(film);
      player.emitDuration(const Duration(seconds: 20));
      async.elapse(const Duration(seconds: 20));
      player.drop();
      async.elapse(const Duration(minutes: 5));
      expect(player.opened, ['3']);
      expect(state().isActive, isFalse);

      controller.playPause();
      async.elapse(const Duration(seconds: 6));
      expect(player.opened, ['3', '3']);
      expect(player.isAudible, isTrue);
    });
  });

  test('lets go of a lost TV before opening anything here', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      expect(_FakeCast.openedBefore, [0]);

      controller.refreshChannel(a);
      async.elapse(const Duration(seconds: 6));
      expect(_FakeCast.openedBefore, [0, 1]);

      controller.stop();
      async.elapse(const Duration(seconds: 1));
      controller.playPause();
      async.elapse(const Duration(seconds: 6));
      expect(_FakeCast.openedBefore, [0, 1, 2]);
    },
        prepare: (container) =>
            container.read(currentChannelProvider.notifier).select(a));
  });

  test('a film that breaks off in the middle is reconnected', () {
    final film = testChannel(3, isVod: true);
    run((async, controller, player, state) {
      player.alive.add(film.streamUrl);
      controller.playChannel(film);
      player.emitDuration(const Duration(hours: 2));
      async.elapse(const Duration(seconds: 20));
      player.drop();
      async.elapse(const Duration(seconds: 10));
      expect(player.opened, ['3', '3']);
      expect(player.startedAt.last, greaterThan(const Duration(seconds: 15)),
          reason: 'there is no way to seek back to where it was');

      final position = state().position;
      controller.refreshChannel(film);
      async.elapse(const Duration(seconds: 10));
      expect(player.startedAt.last, position);
    });
  });

  test('a film starts at the beginning after it was closed or has ended', () {
    final film = testChannel(3, isVod: true);
    for (final ended in [false, true]) {
      run((async, controller, player, state) {
        player.alive.add(film.streamUrl);
        controller.playChannel(film);
        player.emitDuration(const Duration(seconds: 25));
        async.elapse(const Duration(seconds: 22));
        ended ? player.drop() : controller.stop();
        async.elapse(const Duration(seconds: 1));
        controller.playChannel(film);
        async.elapse(const Duration(seconds: 1));
        expect(player.startedAt, [Duration.zero, Duration.zero],
            reason: 'ended: $ended');
      });
    }
  });

  test('a live channel in a film group is never opened at a position', () {
    final live = testChannel(3, isVod: true);
    run((async, controller, player, state) {
      player.alive.add(live.streamUrl);
      controller.playChannel(live);
      async.elapse(const Duration(seconds: 20));
      player.drop();
      async.elapse(const Duration(seconds: 10));
      expect(player.startedAt, [Duration.zero, Duration.zero]);
    });
  });

  test('play opens the selected channel when nothing is loaded', () {
    run((async, controller, player, state) {
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 6));
      controller.stop();
      async.elapse(const Duration(seconds: 1));
      controller.playPause();
      async.elapse(const Duration(seconds: 6));
      expect(player.opened, ['1', '1']);
      expect(player.isAudible, isTrue);
    },
        prepare: (container) =>
            container.read(currentChannelProvider.notifier).select(a));
  });

  test('a channel that fails to open is retried', () {
    run((async, controller, player, state) {
      player.alive.clear();
      player.onDeadOpen = (_) => player.emitError('Failed to open x.');
      controller.playChannel(a);
      async.elapse(const Duration(seconds: 2));
      expect(state().isReconnecting, isTrue);

      player.alive.add(a.streamUrl);
      async.elapse(const Duration(seconds: 20));
      expect(player.isAudible, isTrue);
      expect(state().error, isNull);
    });
  });
}
