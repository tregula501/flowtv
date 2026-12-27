import 'dart:async';

import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flowtv/domain/services/connection_gate.dart';
import 'package:flowtv/presentation/providers/player_provider.dart'
    show playerFactoryProvider;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

Channel testChannel(int id, {String? name, bool isVod = false}) => Channel(
      id: id,
      playlistId: 1,
      name: name ?? 'Channel $id',
      streamUrl: 'http://example.test/$id',
      isFavorite: false,
      isLocked: false,
      sortOrder: 0,
      isVod: isVod,
    );

/// Stands in for a native media_kit player and behaves like it where it
/// matters: `open` reports "playing" right away, whether or not the server
/// ever answers, and `stop` returns the position to zero.
class FakePlayer extends Fake implements Player {
  /// What happened, in order: `open <url>`, `stop`, `play`, `pause`,
  /// `volume <v>`, `dispose`.
  final List<String> calls = [];

  /// URLs that deliver picture. Anything else stays silent.
  final Set<String> alive = {};

  /// Fired when a URL that is not [alive] is opened.
  void Function(String url)? onDeadOpen;

  /// How long an [alive] channel takes to show something.
  Duration startDelay = const Duration(milliseconds: 500);

  /// Closing a stream never comes back.
  bool hangsOnStop = false;

  /// How long tearing the player down takes.
  Duration disposeDelay = Duration.zero;

  /// How long closing a stream takes.
  Duration stopDelay = Duration.zero;

  /// The position each stream was opened at.
  final List<Duration> startedAt = [];

  bool disposed = false;
  double volume = 100;
  String? current;

  bool _playing = false;
  Duration _position = Duration.zero;
  Timer? _ticker;

  final _playingEvents = StreamController<bool>.broadcast(sync: true);
  final _completedEvents = StreamController<bool>.broadcast(sync: true);
  final _positionEvents = StreamController<Duration>.broadcast(sync: true);
  final _durationEvents = StreamController<Duration>.broadcast(sync: true);
  final _bufferingEvents = StreamController<bool>.broadcast(sync: true);
  final _bufferEvents = StreamController<Duration>.broadcast(sync: true);
  final _errorEvents = StreamController<String>.broadcast(sync: true);

  /// Channels that can currently be seen or heard.
  bool get isAudible => _playing && _ticker != null && volume > 0;

  List<String> get opened =>
      calls.where((c) => c.startsWith('open ')).map((c) => c.split('/').last).toList();

  void emitError(String error) => _errorEvents.add(error);

  void emitDuration(Duration duration) => _durationEvents.add(duration);

  /// The real one reports no buffering any more once it knows the format, even
  /// if it still waits for its buffer to fill up to [filled].
  void emitBuffered(Duration filled) {
    _bufferingEvents.add(false);
    _bufferEvents.add(filled);
  }

  /// The connection drops: mpv reaches the end of the stream.
  void drop() {
    _stopTicking();
    _setPlaying(false);
    _completedEvents.add(true);
  }

  /// The server stops sending without closing the connection.
  void freeze() {
    _stopTicking();
    _bufferingEvents.add(true);
  }

  void _setPlaying(bool value) {
    _playing = value;
    _playingEvents.add(value);
  }

  void _stopTicking() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _startTicking() {
    _bufferingEvents.add(false);
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!_playing) return;
      _position += const Duration(milliseconds: 100);
      _positionEvents.add(_position);
    });
  }

  void _checkAlive() {
    if (disposed) throw AssertionError('[Player] has been disposed');
  }

  @override
  Null get platform => null;

  @override
  PlayerState get state => PlayerState(playing: _playing, position: _position);

  /// Like the real ones, all but the errors only report a change.
  @override
  PlayerStream get stream => PlayerStream(
        const Stream.empty(),
        _playingEvents.stream.distinct(),
        _completedEvents.stream.distinct(),
        _positionEvents.stream.distinct(),
        _durationEvents.stream.distinct(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        _bufferingEvents.stream.distinct(),
        const Stream.empty(),
        _bufferEvents.stream.distinct(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        _errorEvents.stream,
      );

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    _checkAlive();
    final url = (playable as Media).uri;
    calls.add('open $url');
    _reset();
    _completedEvents.add(false);
    current = url;
    startedAt.add(playable.start ?? Duration.zero);
    _position = startedAt.last;
    _setPlaying(play);
    _bufferingEvents.add(true);
    Timer(startDelay, () {
      if (current != url || disposed) return;
      if (alive.contains(url)) {
        _startTicking();
      } else {
        onDeadOpen?.call(url);
      }
    });
  }

  void _reset() {
    _stopTicking();
    current = null;
    _setPlaying(false);
    _position = Duration.zero;
    _positionEvents.add(Duration.zero);
    _bufferingEvents.add(false);
  }

  @override
  Future<void> stop() async {
    _checkAlive();
    calls.add('stop');
    if (hangsOnStop) await Completer<void>().future;
    if (stopDelay > Duration.zero) await Future<void>.delayed(stopDelay);
    _reset();
  }

  @override
  Future<void> play() async {
    _checkAlive();
    calls.add('play');
    // Like the real one: even when nothing is loaded.
    _setPlaying(true);
  }

  @override
  Future<void> pause() async {
    _checkAlive();
    calls.add('pause');
    _setPlaying(false);
  }

  @override
  Future<void> setVolume(double value) async {
    _checkAlive();
    calls.add('volume ${value.round()}');
    volume = value;
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    if (disposeDelay > Duration.zero) await Future<void>.delayed(disposeDelay);
    _stopTicking();
    _playing = false;
    disposed = true;
  }
}

/// A video output that never shows a frame but can be laid out.
class FakeVideoController extends Fake implements VideoController {
  FakeVideoController(this.player);

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  final id = ValueNotifier<int?>(null);

  @override
  final rect = ValueNotifier<Rect?>(null);
}

/// A provider that has connections to spare unless [isBusy].
class FakeGate extends Fake implements ConnectionGate {
  bool isBusy = false;

  /// The channels it was asked about, with the number of open streams then.
  final List<({String channel, int open})> asked = [];

  int Function() countOpen = () => 0;

  @override
  Future<void> wait(
    String url, {
    required bool Function() isCancelled,
    void Function()? onBusy,
  }) async {
    asked.add((channel: url.split('/').last, open: countOpen()));
    if (isBusy) onBusy?.call();
    while (isBusy && !isCancelled()) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Hands out [FakePlayer]s instead of native players and remembers them.
class FakePlayers {
  FakePlayers() {
    gate.countOpen =
        () => created.where((p) => !p.disposed && p.current != null).length;
  }

  final gate = FakeGate();
  final List<FakePlayer> created = [];
  final Set<String> alive = {};
  Duration disposeDelay = Duration.zero;

  late final overrides = [
    playerFactoryProvider.overrideWithValue((_) {
      final player = FakePlayer()
        ..alive.addAll(alive)
        ..disposeDelay = disposeDelay;
      created.add(player);
      return (player, FakeVideoController(player));
    }),
    connectionGateProvider.overrideWithValue(gate),
  ];
}

/// Answers the wakelock plugin, which has no implementation in tests.
void mockWakelock() {
  const codec = StandardMessageCodec();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => codec.encodeMessage(<Object?>[null]),
  );
}
