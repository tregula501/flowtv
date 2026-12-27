import 'package:fake_async/fake_async.dart';
import 'package:flowtv/domain/services/cast_service_android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs the real service on the real Dart half of the Cast plugin. Only the
/// messages from and to the native half are simulated.
///
/// The plugin uses its iOS messages on a PC. The service cannot tell.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const context = MethodChannel('google_cast.context');
  const session = MethodChannel('google_cast.session_manager');
  const media = MethodChannel('google_cast.remote_media_client');
  const discovery = MethodChannel('google_cast.discovery_manager');

  // Addresses the TV can play without the proxy.
  const a = CastMediaInfo(url: 'http://h/a.m3u8', title: 'A');
  const b = CastMediaInfo(url: 'http://h/b.m3u8', title: 'B');

  /// What the TV was told.
  late List<String> sent;
  late CastService service;
  late FakeAsync async;

  CastSessionState state() => service.sessionState;

  void emit(MethodChannel channel, String method, Object? arguments) {
    messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    async.flushMicrotasks();
  }

  void tvConnected({String id = 'tv'}) =>
      emit(session, 'onCurrentSessionChanged', {
        'device': {
          'deviceID': id,
          'friendlyName': id,
          'isOnLocalNetwork': true,
          'category': '',
          'uniqueID': id,
          'index': 0,
        },
        'sessionID': 's',
        'connectionState': GoogleCastConnectState.connected.index,
        'currentDeviceMuted': false,
        'currentDeviceVolume': 1.0,
      });

  void tvGone() => emit(session, 'onCurrentSessionChanged', null);

  void tvReports(
    CastMediaPlayerState playerState, {
    GoogleCastMediaIdleReason? idle,
    String? url,
  }) =>
      emit(media, 'onUpdateMediaStatus', {
        'mediaSessionID': 1,
        'playerState': playerState.index,
        'idleReason': idle?.index,
        'volume': 1,
        'isMuted': false,
        'repeatMode': 0,
        'queueHasNextItem': false,
        if (url != null)
          'mediaInformation': {
            'contentID': url,
            'streamType': CastMediaStreamType.live.index,
          },
      });

  void tvFails({String? url}) => tvReports(CastMediaPlayerState.idle,
      idle: GoogleCastMediaIdleReason.error, url: url);

  void run(void Function() body) {
    fakeAsync((fake) {
      async = fake;
      sent = [];
      // What a run of the app before this one has left on the TV.
      tvReports(CastMediaPlayerState.playing, url: 'http://h/old');
      tvGone();
      service = CastService.instance;
      fake.flushMicrotasks();
      body();
      service.dispose();
      fake.flushTimers();
    });
  }

  void cast(CastMediaInfo info) {
    service.castMedia(info);
    async.flushMicrotasks();
  }

  setUpAll(() {
    messenger
      ..setMockMethodCallHandler(context, (_) async => true)
      ..setMockMethodCallHandler(discovery, (_) async => null)
      ..setMockMethodCallHandler(session, (call) async {
        sent.add(call.method);
        return true;
      })
      ..setMockMethodCallHandler(media, (call) async {
        final arguments = call.arguments;
        sent.add(arguments is Map
            ? '${call.method} ${arguments['contentURL'] ?? arguments['contentID']}'
            : call.method);
        return null;
      });
  });

  test('shows how the cast is going', () {
    run(() {
      tvConnected();
      expect(state().isConnected, isTrue);
      expect(state().playbackState, CastPlaybackState.idle,
          reason: 'whatever the TV played before is not ours');

      cast(a);
      expect(sent, ['loadMedia ${a.url}']);
      expect(state().playbackState, CastPlaybackState.loading);
      tvReports(CastMediaPlayerState.idle);
      expect(state().playbackState, CastPlaybackState.loading);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      expect(state().playbackState, CastPlaybackState.playing);
    });
  });

  test('loads once more after an error, then gives up', () {
    run(() {
      tvConnected();
      cast(a);
      tvFails(url: a.url);
      tvFails(url: a.url); // the SDK reports everything twice
      expect(sent, ['loadMedia ${a.url}', 'loadMedia ${a.url}']);
      expect(state().failure, isNull);

      async.elapse(const Duration(seconds: 41));
      expect(state().failure, CastFailure.notPlaying);
      expect(state().playbackState, CastPlaybackState.idle);
    });
  });

  test('a TV that stops with an error while playing is told again', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      sent.clear();
      tvFails(url: a.url);
      expect(sent, isEmpty, reason: 'it may recover by itself');
      expect(state().playbackState, CastPlaybackState.buffering);
      async.elapse(const Duration(seconds: 5));
      expect(sent, ['loadMedia ${a.url}']);

      tvReports(CastMediaPlayerState.playing, url: a.url);
      async.elapse(const Duration(minutes: 2));
      expect(sent, hasLength(1));
      expect(state().playbackState, CastPlaybackState.playing);
    });
  });

  test('a short gap while playing does not interrupt the picture', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      sent.clear();
      tvFails(url: a.url);
      async.elapse(const Duration(seconds: 2));
      tvReports(CastMediaPlayerState.playing, url: a.url);
      async.elapse(const Duration(minutes: 2));
      expect(sent, isEmpty);
    });
  });

  test('a TV that waits for data for good is told again, then given up', () {
    run(() {
      tvConnected();
      cast(a);
      sent.clear();
      for (var i = 1; i <= 2; i++) {
        tvReports(CastMediaPlayerState.buffering, url: a.url);
        async.elapse(const Duration(seconds: 26));
        expect(sent, hasLength(i));
        expect(state().failure, isNull);
      }
      tvReports(CastMediaPlayerState.buffering, url: a.url);
      async.elapse(const Duration(seconds: 26));
      expect(sent, hasLength(2));
      expect(state().failure, CastFailure.notPlaying);
    });
  });

  test('gets its attempts back after playing for a while', () {
    run(() {
      tvConnected();
      cast(a);
      sent.clear();
      for (var i = 1; i <= 5; i++) {
        tvReports(CastMediaPlayerState.playing, url: a.url);
        async.elapse(const Duration(seconds: 70));
        tvReports(CastMediaPlayerState.buffering, url: a.url);
        async.elapse(const Duration(seconds: 26));
        expect(sent, hasLength(i));
      }
      expect(state().failure, isNull);
    });
  });

  test('ignores what the TV says about the channel before', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      cast(b);
      sent.clear();

      tvReports(CastMediaPlayerState.playing, url: a.url);
      expect(state().playbackState, CastPlaybackState.loading);
      tvFails(url: a.url);
      expect(sent, isEmpty, reason: 'the one retry belongs to B');

      tvFails(url: b.url);
      expect(sent, ['loadMedia ${b.url}']);
    });
  });

  test('ignores what the TV says about an earlier run of the app', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: 'http://h/old');
      expect(state().playbackState, CastPlaybackState.loading);
    });
  });

  test('the same channel can be cast again', () {
    run(() {
      tvConnected();
      cast(a);
      async.elapse(const Duration(seconds: 41));
      expect(state().failure, CastFailure.notPlaying);

      cast(a);
      expect(state().failure, isNull);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      expect(state().playbackState, CastPlaybackState.playing);
      async.elapse(const Duration(minutes: 2));
      expect(state().failure, isNull);
    });
  });

  test('says so when someone stops it on the TV', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      tvReports(CastMediaPlayerState.idle,
          idle: GoogleCastMediaIdleReason.cancelled, url: a.url);
      expect(state().failure, CastFailure.stoppedOnTv);
    });
  });

  test('a short dropout does not end the cast', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      tvGone();
      expect(state().isConnected, isFalse);
      async.elapse(const Duration(seconds: 20));
      tvConnected();
      expect(state().playbackState, CastPlaybackState.buffering,
          reason: 'or the app would show an empty player');
      tvReports(CastMediaPlayerState.playing, url: a.url);
      async.elapse(const Duration(minutes: 2));
      expect(state().playbackState, CastPlaybackState.playing);
      expect(state().failure, isNull);
    });
  });

  test('a long dropout ends in a failure that offers to try again', () {
    run(() {
      tvConnected();
      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      tvGone();
      async.elapse(const Duration(seconds: 31));
      tvConnected();
      expect(state().failure, CastFailure.notPlaying);

      cast(a);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      expect(state().failure, isNull);
      expect(state().playbackState, CastPlaybackState.playing);
    });
  });

  test('carrying on here after a dropout lets go of the TV', () {
    for (final wait in [5, 31]) {
      run(() {
        tvConnected();
        cast(a);
        tvGone();
        async.elapse(Duration(seconds: wait));
        sent.clear();
        service.releaseStream();
        async.flushMicrotasks();
        expect(sent, ['endSessionAndStopCasting'], reason: 'after $wait s');
        tvConnected();
        expect(state().failure, isNull, reason: 'after $wait s');
      });
    }
  });

  test('disconnecting ends the cast for good', () {
    run(() {
      tvConnected();
      cast(a);
      service.disconnect();
      async.flushMicrotasks();
      expect(sent.last, 'endSessionAndStopCasting');
      expect(state().isConnected, isFalse);
      tvReports(CastMediaPlayerState.playing, url: a.url);
      async.elapse(const Duration(minutes: 2));
      expect(state().playbackState, CastPlaybackState.idle);
      expect(state().failure, isNull);
    });
  });

  final newTv = CastDeviceInfo(
    id: 'new',
    name: 'new',
    nativeDevice: GoogleCastIosDevice(
      deviceID: 'new',
      friendlyName: 'new',
      modelName: null,
      statusText: null,
      deviceVersion: '',
      isOnLocalNetwork: true,
      category: '',
      uniqueID: 'new',
      index: 1,
    ),
  );

  test('a TV that answers after the time is up counts as connected', () {
    run(() {
      final results = <bool>[];
      service.connect(newTv).then(results.add);
      async.elapse(const Duration(milliseconds: 15500));
      tvConnected(id: 'new'); // between the two attempts
      async.elapse(const Duration(seconds: 1));
      expect(results, [true]);
      expect(sent, ['startSessionWithDevice']);
    });
  });

  test('a TV that never answers is given up', () {
    run(() {
      final results = <bool>[];
      service.connect(newTv).then(results.add);
      async.elapse(const Duration(seconds: 32));
      expect(results, [false]);
    });
  });

  test('connecting waits for the TV that was asked for', () {
    run(() {
      tvConnected(id: 'old');
      final results = <bool>[];
      service.connect(newTv).then(results.add);
      async.flushMicrotasks();
      expect(sent, ['startSessionWithDevice']);
      tvConnected(id: 'old');
      expect(results, isEmpty);
      tvConnected(id: 'new');
      expect(results, [true]);
    });
  });
}
