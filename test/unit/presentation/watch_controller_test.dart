import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_player.dart';

Channel _channel(int id) => Channel(
      id: id,
      playlistId: 1,
      name: 'C$id',
      streamUrl: 'http://example.test/$id',
      isFavorite: false,
      isLocked: false,
      sortOrder: 0,
      isVod: false,
    );

/// Everything that happened to the player and the TV, in order.
late List<String> log;

class _FakePlayer extends PlayerControllerNotifier {
  @override
  PlayerState build() => const PlayerState();

  Channel? _channel;
  DateTime? _releasedAt;

  @override
  Channel? get currentChannel => _channel;

  @override
  DateTime? get releasedAt => _releasedAt;

  @override
  bool get isPlaybackWanted => _channel != null;

  @override
  Future<void> playChannel(
    Channel channel, {
    Duration startAt = Duration.zero,
  }) async {
    log.add('play ${channel.name}');
    _channel = channel;
  }

  @override
  void holdChannel(Channel channel, {Duration startAt = Duration.zero}) =>
      log.add('hold ${channel.name}');

  @override
  Future<void> stop() async {
    log.add('stop');
    if (_channel != null) _releasedAt = clock.now();
    _channel = null;
  }
}

class _FakeCast extends CastControllerNotifier {
  @override
  CastState build() => const CastState(isSupported: true);

  void setConnected(bool connected) => state = state.copyWith(
      sessionState: CastSessionState(isConnected: connected));

  /// Whether the TV answers, once it does.
  Completer<bool>? answer;

  @override
  Future<bool> connect(CastDeviceInfo device) async {
    final connected = await (answer = Completer()).future;
    if (connected) setConnected(true);
    return connected;
  }

  /// How long the TV takes to let go.
  Duration endDelay = Duration.zero;

  @override
  Future<void> disconnect() async {
    log.add('disconnect');
    if (endDelay > Duration.zero) await Future<void>.delayed(endDelay);
    setConnected(false);
  }

  @override
  Future<void> releaseStream() async => log.add('release');

  @override
  Future<bool> castMedia({
    required String url,
    required String title,
    String? subtitle,
    String? imageUrl,
    String contentType = 'application/x-mpegurl',
  }) async {
    log.add('cast $title');
    state = state.copyWith(
        sessionState: const CastSessionState(
            isConnected: true, playbackState: CastPlaybackState.playing));
    return true;
  }
}

class _FakeChannels extends ChannelManager {
  @override
  Future<void> markAsWatched(int channelId) async {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(mockWakelock);
  final a = _channel(1);
  final b = _channel(2);

  late FakePlayers players;

  void run(
    void Function(FakeAsync async, WatchController watch, _FakeCast tv,
            ProviderContainer container)
        body, {
    bool hasRealPlayer = false,
  }) {
    fakeAsync((async) {
      log = [];
      players = FakePlayers();
      final container = ProviderContainer(overrides: [
        ...players.overrides,
        if (!hasRealPlayer)
          playerControllerProvider.overrideWith(_FakePlayer.new),
        castControllerProvider.overrideWith(_FakeCast.new),
        channelManagerProvider.overrideWithValue(_FakeChannels()),
      ]);
      body(
        async,
        container.read(watchControllerProvider),
        container.read(castControllerProvider.notifier) as _FakeCast,
        container,
      );
      async.elapse(const Duration(minutes: 1));
      container.dispose();
    });
  }

  test('plays here when no TV is connected', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      expect(log, ['release', 'play C1']);
      expect(container.read(currentChannelProvider), a);
    });
  });

  test('a channel picked while casting goes to the TV, not to this device', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(b);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['cast C2']);
      expect(container.read(currentChannelProvider), b);
    });
  });

  test('moving to the TV frees the connection first', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      log.clear();
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(milliseconds: 3900));
      expect(log, ['stop']);
      expect(container.read(castControllerProvider).isCasting, isTrue,
          reason: 'the player must show that something is happening');

      async.elapse(const Duration(milliseconds: 200));
      expect(log, ['stop', 'cast C1']);
    });
  });

  test('picking another channel while moving casts only the new one', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      log.clear();
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 2));
      watch.watch(b);
      async.elapse(const Duration(milliseconds: 1900));
      expect(log, ['stop'], reason: 'the provider still needs its 4 s');
      async.elapse(const Duration(seconds: 10));
      expect(log, ['stop', 'cast C2']);
    });
  });

  test('stops what plays here when a TV has connected by itself', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      log.clear();
      tv.setConnected(true);
      watch.watch(b);
      async.elapse(const Duration(milliseconds: 3900));
      expect(log, ['stop']);
      async.elapse(const Duration(seconds: 1));
      expect(log, ['stop', 'cast C2']);
    });
  });

  test('waits for the connection of a player that was just closed', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      container.read(currentChannelProvider.notifier).select(null);
      container.read(playerControllerProvider.notifier).stop();
      async.elapse(const Duration(seconds: 1));
      log.clear();

      tv.setConnected(true);
      watch.watch(b);
      async.elapse(const Duration(milliseconds: 2900));
      expect(log, isEmpty);
      async.elapse(const Duration(milliseconds: 200));
      expect(log, ['cast C2']);
    });
  });

  test('closing the player while moving does not start the TV', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      log.clear();
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 1));
      container.read(currentChannelProvider.notifier).select(null);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['stop']);
      expect(container.read(castControllerProvider).isPreparing, isFalse);
    });
  });

  test('picking the channel that is on the TV leaves it alone', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(a);
      async.elapse(const Duration(seconds: 1));
      watch.watch(a);
      async.elapse(const Duration(seconds: 1));
      expect(log, ['cast C1']);

      tv.state = tv.state.copyWith(
          sessionState: const CastSessionState(
              isConnected: true, failure: CastFailure.notPlaying));
      watch.watch(a);
      async.elapse(const Duration(seconds: 1));
      expect(log, ['cast C1', 'cast C1'], reason: 'Retry has to work');
    });
  });

  group('connecting', () {
    final device = CastDeviceInfo(id: 'tv', name: 'TV');

    test('moves what is being watched by then', () {
      run((async, watch, tv, container) {
        watch.watch(a);
        async.flushMicrotasks();
        final results = <bool>[];
        var connected = 0;
        watch
            .connect(device, onConnected: () => connected++)
            .then(results.add);
        async.elapse(const Duration(seconds: 10));
        watch.watch(b);
        async.flushMicrotasks();
        log.clear();

        tv.answer!.complete(true);
        async.elapse(const Duration(seconds: 10));
        expect(log, ['stop', 'cast C2']);
        expect(container.read(currentChannelProvider), b);
        expect(results, [true]);
        expect(connected, 1);
      });
    });

    test('does not open a player that was closed meanwhile', () {
      run((async, watch, tv, container) {
        watch.watch(a);
        async.flushMicrotasks();
        watch.connect(device);
        async.elapse(const Duration(seconds: 10));
        container.read(currentChannelProvider.notifier).select(null);
        container.read(playerControllerProvider.notifier).stop();
        async.flushMicrotasks();
        log.clear();

        tv.answer!.complete(true);
        async.elapse(const Duration(seconds: 10));
        expect(log, isEmpty);
        expect(container.read(currentChannelProvider), isNull);
      });
    });

    test('leaves the player alone when the TV does not answer', () {
      run((async, watch, tv, container) {
        watch.watch(a);
        async.flushMicrotasks();
        log.clear();
        final results = <bool>[];
        watch.connect(device).then(results.add);
        async.flushMicrotasks();
        tv.answer!.complete(false);
        async.elapse(const Duration(seconds: 10));
        expect(results, [false]);
        expect(log, isEmpty);
      });
    });
  });

  group('multi-view', () {
    for (final isOpen in [true, false]) {
      test(
          'a TV that answers late waits for the tile '
          '${isOpen ? 'it takes over' : 'that was just closed'}', () {
        run(hasRealPlayer: true, (async, watch, tv, container) {
          players.alive.add(a.streamUrl);
          watch.watch(a);
          async.elapse(const Duration(seconds: 1));
          watch.connect(CastDeviceInfo(id: 'tv', name: 'TV'));
          final multiView =
              container.read(multiViewControllerProvider.notifier)..enter();
          async.elapse(const Duration(seconds: 20));
          expect(players.created.last.isAudible, isTrue);

          if (!isOpen) multiView.clearSlot(0);
          tv.answer!.complete(true);
          async.elapse(const Duration(milliseconds: 3900));
          expect(players.gate.countOpen(), 0);
          expect(log, isNot(contains('cast C1')));
          expect(container.read(castControllerProvider).isPreparing, isTrue);

          async.elapse(const Duration(milliseconds: 200));
          expect(log.last, 'cast C1');
          expect(players.gate.countOpen(), 0);
        });
      });
    }

    test('a TV that answers leaves the tiles of other channels alone', () {
      run(hasRealPlayer: true, (async, watch, tv, container) {
        players.alive.addAll([a.streamUrl, b.streamUrl]);
        watch.watch(a);
        async.elapse(const Duration(seconds: 1));
        watch.connect(CastDeviceInfo(id: 'tv', name: 'TV'));
        final multiView =
            container.read(multiViewControllerProvider.notifier)..enter();
        async.elapse(const Duration(seconds: 1));
        multiView.setChannelInSlot(1, b);
        async.elapse(const Duration(seconds: 1));
        tv.answer!.complete(true);
        async.elapse(const Duration(seconds: 10));
        final slots = container.read(multiViewControllerProvider).slots;
        expect(slots.map((slot) => slot.channel), [null, b, null, null]);
        expect(log.last, 'cast C1');
      });
    });

    test('keeps the channel for later when the cast is stopped', () {
      run((async, watch, tv, container) {
        tv.setConnected(true);
        watch.watch(a);
        async.elapse(const Duration(seconds: 1));
        final multiView =
            container.read(multiViewControllerProvider.notifier)..enter();
        async.flushMicrotasks();
        expect(log, ['cast C1', 'release'],
            reason: 'a TV that is gone would use up a connection');
        watch.bringBack();
        async.elapse(const Duration(seconds: 10));
        expect(log, ['cast C1', 'release', 'disconnect', 'release'],
            reason: 'nothing may sound underneath');

        multiView.leave();
        async.elapse(const Duration(seconds: 10));
        expect(log.last, 'play C1');
      });
    });

    test('does not play here on closing while a TV is connected', () {
      run((async, watch, tv, container) {
        watch.watch(a);
        async.flushMicrotasks();
        final multiView =
            container.read(multiViewControllerProvider.notifier)..enter();
        async.flushMicrotasks();
        log.clear();
        tv.setConnected(true);
        multiView.leave();
        async.elapse(const Duration(seconds: 10));
        expect(log, isEmpty);
      });
    });
  });

  test('plays here again if the TV is lost while moving', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      log.clear();
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 2));
      tv.setConnected(false);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['stop', 'release', 'play C1']);
      expect(container.read(castControllerProvider).isPreparing, isFalse);
    });
  });

  test('stopping the cast brings the channel back', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(a);
      async.flushMicrotasks();
      watch.bringBack();
      async.elapse(const Duration(milliseconds: 1900));
      expect(log, ['cast C1', 'disconnect']);
      async.elapse(const Duration(milliseconds: 200));
      expect(log, ['cast C1', 'disconnect', 'release', 'play C1']);
    });
  });

  test('the cast shows that it is being stopped until the TV lets go', () {
    run((async, watch, tv, container) {
      CastState cast() => container.read(castControllerProvider);
      tv
        ..setConnected(true)
        ..endDelay = const Duration(seconds: 3);
      watch.watch(a);
      async.elapse(const Duration(seconds: 1));
      expect(cast().playbackState, CastPlaybackState.playing);

      watch.bringBack();
      async.elapse(const Duration(milliseconds: 2900));
      expect(cast().isCasting, isTrue, reason: 'Play has to stay blocked');
      expect(cast().playbackState, CastPlaybackState.loading);
      async.elapse(const Duration(milliseconds: 2000));
      expect(cast().isCasting, isFalse);
      expect(log, ['cast C1', 'disconnect']);
      async.elapse(const Duration(milliseconds: 200));
      expect(log.last, 'play C1');
    });
  });

  group('the player after stopping the cast', () {
    PlayerState player(ProviderContainer container) =>
        container.read(playerControllerProvider);

    /// The cast of [a] has just been stopped. It can be played here by now, too.
    void runStopped(
      void Function(FakeAsync async, WatchController watch, _FakeCast tv,
              ProviderContainer container)
          body,
    ) =>
        run(hasRealPlayer: true, (async, watch, tv, container) {
          watch.watch(a);
          async.elapse(const Duration(seconds: 10));
          expect(player(container).error, isNotNull);
          players.created.single
            ..alive.addAll([a.streamUrl, b.streamUrl])
            ..calls.clear();
          tv.setConnected(true);
          watch.moveToTv(a);
          async.elapse(const Duration(seconds: 10));
          expect(log.last, 'cast C1');

          watch.bringBack();
          async.elapse(const Duration(seconds: 1));
          body(async, watch, tv, container);
          container.read(playerControllerProvider.notifier).stop();
        });

    test('is loading, and what was wrong before is forgotten', () {
      runStopped((async, watch, tv, container) {
        expect(player(container).isBuffering, isTrue);
        expect(player(container).error, isNull);
        expect(players.created.single.opened, isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(player(container).isBuffering, isFalse);
        expect(players.created.single.isAudible, isTrue);
      });
    });

    test('opens the channel only once if play is pressed', () {
      runStopped((async, watch, tv, container) {
        container.read(playerControllerProvider.notifier).playPause();
        async.elapse(const Duration(seconds: 10));
        expect(players.created.single.opened, ['1']);
      });
    });

    test('is not loading any more once it is closed', () {
      runStopped((async, watch, tv, container) {
        container.read(currentChannelProvider.notifier).select(null);
        container.read(playerControllerProvider.notifier).stop();
        async.elapse(const Duration(seconds: 10));
        expect(player(container).isBuffering, isFalse);
        expect(players.created.single.opened, isEmpty);
      });
    });

    test('goes on to another channel that is picked', () {
      runStopped((async, watch, tv, container) {
        watch.watch(b);
        async.elapse(const Duration(seconds: 10));
        expect(player(container).isBuffering, isFalse);
        expect(players.created.single.opened, ['2']);
      });
    });

    test('is not loading while another channel is on the TV', () {
      runStopped((async, watch, tv, container) {
        tv.setConnected(true);
        watch.watch(b);
        async.elapse(const Duration(seconds: 10));
        expect(log.last, 'cast C2');
        expect(player(container).isBuffering, isFalse);
      });
    });

    test('plays on if the TV was connected but not used', () {
      run(hasRealPlayer: true, (async, watch, tv, container) {
        players.alive.add(a.streamUrl);
        watch.watch(a);
        async.elapse(const Duration(seconds: 1));
        tv
          ..setConnected(true)
          ..endDelay = const Duration(seconds: 1);
        watch.bringBack();
        async.flushMicrotasks();
        expect(player(container).isBuffering, isFalse);
        expect(container.read(castControllerProvider).isCasting, isFalse,
            reason: 'nothing may cover the picture');
        async.elapse(const Duration(seconds: 10));
        expect(players.created.single.opened, ['1']);
        container.read(playerControllerProvider.notifier).stop();
      });
    });
  });

  test('nothing starts in the background after stopping the cast', () {
    void goTo(List<AppLifecycleState> states) =>
        states.forEach(binding.handleAppLifecycleStateChanged);
    addTearDown(() => goTo([
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]));

    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(a);
      async.flushMicrotasks();
      watch.bringBack();
      goTo([
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
      async.elapse(const Duration(seconds: 10));
      expect(log.last, 'hold C1');
      expect(log, isNot(contains('play C1')));
    });
  });

  test('a cast that fails to start does not show as loading for good', () {
    run((async, watch, tv, container) {
      watch.watch(a);
      async.flushMicrotasks();
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 1));
      tv.setConnected(false);
      watch.watch(b);
      async.elapse(const Duration(seconds: 1));
      expect(container.read(castControllerProvider).isPreparing, isFalse);
      expect(log.last, 'play C2');
    });
  });

  test('closing the player right after stopping the cast stays silent', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(a);
      async.flushMicrotasks();
      watch.bringBack();
      async.elapse(const Duration(seconds: 1));
      container.read(currentChannelProvider.notifier).select(null);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['cast C1', 'disconnect']);
    });
  });

  test('picking another channel right after stopping the cast wins', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.watch(a);
      async.flushMicrotasks();
      watch.bringBack();
      async.elapse(const Duration(seconds: 1));
      watch.watch(b);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['cast C1', 'disconnect', 'release', 'play C2']);
    });
  });
}
