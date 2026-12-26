import 'package:fake_async/fake_async.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/services/cast_types.dart';
import 'package:flowtv/presentation/providers/cast_provider.dart';
import 'package:flowtv/presentation/providers/channel_provider.dart';
import 'package:flowtv/presentation/providers/player_provider.dart';
import 'package:flowtv/presentation/providers/watch_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

  @override
  Future<void> playChannel(Channel channel) async =>
      log.add('play ${channel.name}');

  @override
  Future<void> stop() async => log.add('stop');
}

class _FakeCast extends CastControllerNotifier {
  @override
  CastState build() => const CastState(isSupported: true);

  void setConnected(bool connected) => state = state.copyWith(
      sessionState: CastSessionState(isConnected: connected));

  @override
  Future<void> disconnect() async {
    log.add('disconnect');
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
    return true;
  }
}

class _FakeChannels extends ChannelManager {
  @override
  Future<void> markAsWatched(int channelId) async {}
}

void main() {
  final a = _channel(1);
  final b = _channel(2);

  void run(
    void Function(FakeAsync async, WatchController watch, _FakeCast tv,
            ProviderContainer container)
        body,
  ) {
    fakeAsync((async) {
      log = [];
      final container = ProviderContainer(overrides: [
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
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 2));
      watch.watch(b);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['stop', 'cast C2']);
    });
  });

  test('plays here again if the TV is lost while moving', () {
    run((async, watch, tv, container) {
      tv.setConnected(true);
      watch.moveToTv(a);
      async.elapse(const Duration(seconds: 2));
      tv.setConnected(false);
      async.elapse(const Duration(seconds: 10));
      expect(log, ['stop', 'play C1']);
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
      expect(log, ['cast C1', 'disconnect', 'play C1']);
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
