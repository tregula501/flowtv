import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/player/player.dart' as native_player;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:drift/drift.dart' show Value;

import '../../data/datasources/local/database_service.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/mpv_buffer_config.dart';
import '../../core/models/buffer_size.dart';
export '../../core/models/buffer_size.dart';

import '../../domain/services/connection_gate.dart';
import 'cast_provider.dart';
import 'channel_provider.dart';
import 'player/playback_progress.dart';
import 'player/prebuffer_controller.dart';
import 'player/retry_controller.dart';
import 'player/display_mode_controller.dart';
import 'player/external_player_launcher.dart';

/// Whether mpv has given up on the stream. It logs many errors that it gets
/// over by itself.
bool isFatalPlayerError(String error) =>
    error.startsWith('Failed to open') ||
    error.startsWith('Failed to recognize file format');

/// Track info for audio/video/subtitle tracks
class TrackInfo {
  final String id;
  final String? title;
  final String? language;
  final String? codec;
  final int? width;
  final int? height;
  final int? bitrate;

  const TrackInfo({
    required this.id,
    this.title,
    this.language,
    this.codec,
    this.width,
    this.height,
    this.bitrate,
  });

  String get displayName {
    if (title != null && title!.isNotEmpty) return title!;
    if (language != null && language!.isNotEmpty) return language!;
    if (width != null && height != null) return '${width}x$height';
    if (codec != null) return codec!;
    return 'Track $id';
  }
}

/// Aspect ratio options
enum AspectRatioMode {
  auto,
  fill,
  ratio16x9,
  ratio4x3,
  ratio21x9,
}

extension AspectRatioModeExtension on AspectRatioMode {
  String get displayName {
    switch (this) {
      case AspectRatioMode.auto:
        return 'Auto';
      case AspectRatioMode.fill:
        return 'Fill';
      case AspectRatioMode.ratio16x9:
        return '16:9';
      case AspectRatioMode.ratio4x3:
        return '4:3';
      case AspectRatioMode.ratio21x9:
        return '21:9';
    }
  }

  double? get aspectRatio {
    switch (this) {
      case AspectRatioMode.auto:
        return null;
      case AspectRatioMode.fill:
        return null;
      case AspectRatioMode.ratio16x9:
        return 16 / 9;
      case AspectRatioMode.ratio4x3:
        return 4 / 3;
      case AspectRatioMode.ratio21x9:
        return 21 / 9;
    }
  }
}

/// Player state
class PlayerState {
  final bool isPlaying;
  final bool isBuffering;
  final bool isPrebuffering; // Waiting for initial buffer to fill
  final bool isReconnecting; // Auto-retry in progress
  final bool isOpening; // A channel was chosen and is about to be opened
  final bool isWaitingForConnection; // The provider has none to spare
  final bool hadPicture; // The channel has shown something since it was opened
  final bool isFullscreen; // OS fullscreen (covers entire monitor)
  final bool isPiPMode; // Picture-in-Picture mode (small always-on-top window)
  final double volume;
  final bool isMuted;
  final Duration position;
  final Duration duration;
  final Duration bufferedDuration; // How much is buffered ahead
  final String? error;
  final List<TrackInfo> videoTracks;
  final List<TrackInfo> audioTracks;
  final List<TrackInfo> subtitleTracks;
  final String? currentVideoTrack;
  final String? currentAudioTrack;
  final String? currentSubtitleTrack;
  final double playbackSpeed;
  final AspectRatioMode aspectRatioMode;
  final BufferSize bufferSize;
  final int retryAttempt; // Current retry attempt (0 = not retrying)
  final int maxRetries; // Maximum retry attempts

  /// Whether playback is wanted, even if a reconnect is still under way. Play
  /// buttons show "pause" for this.
  bool get isActive => isPlaying || isReconnecting || isOpening;

  /// Whether there is nothing to see yet, or no longer. A short stall in the
  /// middle of a game does not count.
  bool get hasNoPicture =>
      isOpening ||
      isReconnecting ||
      error != null ||
      (isBuffering && !hadPicture);

  /// Whether there is no sound, because of the button or the slider.
  bool get isSilent => isMuted || volume == 0;

  const PlayerState({
    this.isPlaying = false,
    this.isBuffering = false,
    this.isPrebuffering = false,
    this.isReconnecting = false,
    this.isOpening = false,
    this.isWaitingForConnection = false,
    this.hadPicture = false,
    this.isFullscreen = false,
    this.isPiPMode = false,
    this.volume = 1.0,
    this.isMuted = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferedDuration = Duration.zero,
    this.error,
    this.videoTracks = const [],
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.currentVideoTrack,
    this.currentAudioTrack,
    this.currentSubtitleTrack,
    this.playbackSpeed = 1.0,
    this.aspectRatioMode = AspectRatioMode.auto,
    this.bufferSize = BufferSize.medium,
    this.retryAttempt = 0,
    this.maxRetries = 3,
  });

  PlayerState copyWith({
    bool? isPlaying,
    bool? isBuffering,
    bool? isPrebuffering,
    bool? isReconnecting,
    bool? isOpening,
    bool? isWaitingForConnection,
    bool? hadPicture,
    bool? isFullscreen,
    bool? isPiPMode,
    double? volume,
    bool? isMuted,
    Duration? position,
    Duration? duration,
    Duration? bufferedDuration,
    String? error,
    bool clearError = false,
    List<TrackInfo>? videoTracks,
    List<TrackInfo>? audioTracks,
    List<TrackInfo>? subtitleTracks,
    String? currentVideoTrack,
    String? currentAudioTrack,
    String? currentSubtitleTrack,
    double? playbackSpeed,
    AspectRatioMode? aspectRatioMode,
    BufferSize? bufferSize,
    int? retryAttempt,
    int? maxRetries,
  }) {
    return PlayerState(
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      isPrebuffering: isPrebuffering ?? this.isPrebuffering,
      isReconnecting: isReconnecting ?? this.isReconnecting,
      isOpening: isOpening ?? this.isOpening,
      isWaitingForConnection:
          isWaitingForConnection ?? this.isWaitingForConnection,
      hadPicture: hadPicture ?? this.hadPicture,
      isFullscreen: isFullscreen ?? this.isFullscreen,
      isPiPMode: isPiPMode ?? this.isPiPMode,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedDuration: bufferedDuration ?? this.bufferedDuration,
      error: clearError ? null : (error ?? this.error),
      videoTracks: videoTracks ?? this.videoTracks,
      audioTracks: audioTracks ?? this.audioTracks,
      subtitleTracks: subtitleTracks ?? this.subtitleTracks,
      currentVideoTrack: currentVideoTrack ?? this.currentVideoTrack,
      currentAudioTrack: currentAudioTrack ?? this.currentAudioTrack,
      currentSubtitleTrack: currentSubtitleTrack ?? this.currentSubtitleTrack,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      aspectRatioMode: aspectRatioMode ?? this.aspectRatioMode,
      bufferSize: bufferSize ?? this.bufferSize,
      retryAttempt: retryAttempt ?? this.retryAttempt,
      maxRetries: maxRetries ?? this.maxRetries,
    );
  }
}

/// Creates a native player with its video output. Overridden in tests.
typedef PlayerFactory = (Player, VideoController?) Function(
  PlayerConfiguration configuration,
);

final playerFactoryProvider = Provider<PlayerFactory>((ref) {
  return (configuration) {
    final player = Player(configuration: configuration);
    return (
      player,
      VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          // Use hardware acceleration on real devices, software on emulators may help
          enableHardwareAcceleration: true,
        ),
      ),
    );
  };
});

/// Player controller notifier - migrated to Riverpod 3.x Notifier
class PlayerControllerNotifier extends Notifier<PlayerState> {
  Player? _player;
  VideoController? _videoController;
  BufferSize _currentBufferSize = BufferSize.medium;

  // Delegate controllers
  final PrebufferController _prebuffer = PrebufferController();
  final RetryController _retry = RetryController();
  final PlaybackProgress _progress = PlaybackProgress();
  final DisplayModeController _displayMode = DisplayModeController();
  final ExternalPlayerLauncher _externalPlayer = ExternalPlayerLauncher();

  // Channel currently being played (needed for retry & external player)
  Channel? _currentChannel;

  // Bumped by every call that replaces or ends playback. Code that waits
  // compares it afterwards, so a slow open or refresh cannot bring back a
  // channel the user has already left.
  int _session = 0;

  // The user paused while a reconnect was running. The connection is gone, so
  // resuming has to open the channel again.
  bool _reopenOnPlay = false;

  // The user has paused. Whatever goes wrong with the connection now can wait
  // until they want to continue.
  bool _isPaused = false;

  // Checks whether a stream survives an error that may be harmless.
  Timer? _errorGraceTimer;
  static const _errorGrace = Duration(seconds: 3);

  // The volume to come back to from silence, and the one before it.
  double _keptVolume = 1.0;
  double _volumeBefore = 1.0;
  DateTime? _keptAt;

  // There is next to nothing to hear below this.
  static const _minKeptVolume = 0.1;

  // Stream subscriptions for cleanup
  final List<StreamSubscription> _subscriptions = [];

  // Track if disposed
  bool _isDisposed = false;

  // Watchdog for streams that connect but never deliver data. Some IPTV
  // servers accept the connection and send nothing, so mpv's network-timeout
  // never fires and no error event ever arrives — without this, the player
  // spins on "buffering" forever.
  // 5s: healthy streams on the user's provider start in 2-4s. If false
  // positives show up on slow channels, raise this before rethinking.
  Timer? _openStallTimer;
  static const _openStallTimeout = Duration(seconds: 5);

  @override
  PlayerState build() {
    // Clean up from any prior build() call (Notifier.build() re-runs on invalidation)
    _isDisposed = false;
    _session++;
    _prebuffer.dispose();
    _retry.dispose();
    _openStallTimer?.cancel();
    _errorGraceTimer?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _player?.dispose();
    _player = null;
    _videoController = null;

    _loadSettingsFromDb();
    _initPlayer();

    _retry.onOpenAttempt = () {
      _errorGraceTimer?.cancel();
      _progress.reset();
    };
    _retry.hasPlaybackStarted = () => _progress.started;
    _retry.mediaFor = _mediaFor;
    _retry.waitForConnection = _waitForConnection;
    _retry.attemptTimeout = () =>
        const Duration(seconds: 8) +
        Duration(seconds: _currentBufferSize.durationSeconds);

    // Register disposal callback
    ref.onDispose(() {
      _isDisposed = true;
      _session++;
      _prebuffer.dispose();
      _retry.dispose();
      _openStallTimer?.cancel();
      _errorGraceTimer?.cancel();
      for (final sub in _subscriptions) {
        sub.cancel();
      }
      _subscriptions.clear();
      _player?.dispose();
      // Ensure screen can sleep when provider is disposed
      _setKeepAwake(false);
    });

    return const PlayerState();
  }

  // Phones and tablets have keys for the volume. If it was low here as well, it
  // would look like a fault.
  static final _remembersVolume = !Platform.isAndroid && !Platform.isIOS;

  /// Load persisted buffer size and volume from database
  Future<void> _loadSettingsFromDb() async {
    try {
      final db = DatabaseService.instance;
      final settings = await (db.select(db.appSettingsTable)..limit(1)).getSingle();
      var saved = _bufferSizeFromSeconds(settings.bufferSeconds);
      // Cap extraLarge on mobile — 240MB causes OOM on most devices
      if ((Platform.isAndroid || Platform.isIOS) && saved == BufferSize.extraLarge) {
        saved = BufferSize.large;
        AppLogger.warning('Extra large buffer capped to large on mobile');
      }
      if (saved != _currentBufferSize) {
        _currentBufferSize = saved;
        state = state.copyWith(bufferSize: saved);
        await _applyBufferSettings();
        AppLogger.info('Loaded buffer size from DB: ${saved.displayName}');
      }
      if (_remembersVolume && settings.volume != state.volume) {
        _keptVolume = settings.volume;
        await setVolume(_keptVolume);
      }
    } catch (e) {
      AppLogger.warning('Could not load player settings from database: $e');
    }
  }

  /// Convert seconds to BufferSize enum (nearest match)
  static BufferSize _bufferSizeFromSeconds(int seconds) {
    if (seconds <= 3) return BufferSize.small;
    if (seconds <= 5) return BufferSize.medium;
    if (seconds <= 15) return BufferSize.large;
    if (seconds <= 30) return BufferSize.veryLarge;
    return BufferSize.extraLarge;
  }

  /// Persist buffer size to database
  Future<void> _persistBufferSize(BufferSize size) async {
    try {
      final db = DatabaseService.instance;
      await (db.update(db.appSettingsTable)..where((t) => t.id.equals(1)))
          .write(AppSettingsTableCompanion(bufferSeconds: Value(size.durationSeconds)));
    } catch (e) {
      AppLogger.warning('Could not save buffer size to database: $e');
    }
  }

  Player get player {
    final p = _player;
    if (p == null) throw StateError('Player not initialized');
    return p;
  }

  VideoController get videoController {
    final vc = _videoController;
    if (vc == null) throw StateError('VideoController not initialized');
    return vc;
  }
  Channel? get currentChannel => _currentChannel;

  /// How far the current film has got. Zero for live channels.
  Duration get filmPosition => _filmPosition;
  Duration _filmPosition = Duration.zero;

  /// When [stop] last gave up the connection to the provider.
  DateTime? get releasedAt => _releasedAt;
  DateTime? _releasedAt;

  /// Whether the current channel is playing or on its way to, rather than
  /// paused by the user.
  bool get isPlaybackWanted => _currentChannel != null && !_isPaused;

  /// Whether a stream is open that has not shown anything yet.
  bool get _isStarting =>
      isPlaybackWanted && !_progress.started && state.error == null;

  /// Helper to pass a state-updating function to delegate controllers.
  void _updateState(PlayerState Function(PlayerState) transform) {
    if (!_isDisposed) {
      state = transform(state);
    }
  }

  void _initPlayer() {
    AppLogger.info('=== INITIALIZING PLAYER ===');
    AppLogger.info('Platform: ${Platform.operatingSystem}');

    // Initialize with buffer size configuration
    // Use 4MB per second for high-bitrate streams (up to 32 Mbps for HD/4K IPTV)
    final bufferBytes = _currentBufferSize.durationSeconds * 4 * 1024 * 1024;
    AppLogger.info('Buffer size: ${bufferBytes ~/ 1024 ~/ 1024}MB');

    try {
      final (player, videoController) = ref.read(playerFactoryProvider)(
        PlayerConfiguration(bufferSize: bufferBytes),
      );
      _player = player;
      _videoController = videoController;
      AppLogger.info('Player created successfully');
    } catch (e, stack) {
      AppLogger.error('Failed to initialize player: $e');
      AppLogger.error('Stack: $stack');
      rethrow;
    }

    // Apply MPV-specific buffer settings (desktop only)
    _applyBufferSettings();

    // Listen to player streams (store subscriptions for cleanup)
    _subscriptions.add(
      _player!.stream.playing.listen((playing) {
        if (!_isDisposed) state = state.copyWith(isPlaying: playing);
      }),
    );

    _subscriptions.add(
      _player!.stream.buffering.listen((buffering) {
        if (_isDisposed) return;
        // The player says it is done as soon as it knows the format. It then
        // still fills its buffer, up to 15s, before it shows anything.
        if (!buffering && _isStarting) return;
        state = state.copyWith(isBuffering: buffering);
      }),
    );

    _subscriptions.add(
      _player!.stream.buffer.listen((buffer) {
        if (!_isDisposed) state = state.copyWith(bufferedDuration: buffer);
      }),
    );

    _subscriptions.add(
      _player!.stream.position.listen((position) {
        // While the next channel is opening it is still the one before.
        if (_isDisposed || state.isOpening) return;
        final wasStarting = _isStarting;
        _progress.onPosition(position);
        if (wasStarting && _progress.started) {
          state = state.copyWith(isBuffering: false);
        }
        // Without a length it is not a film, whatever the playlist says.
        if ((_currentChannel?.isVod ?? false) &&
            position > Duration.zero &&
            position < state.duration) {
          _filmPosition = position;
        }
        state = state.copyWith(
          position: position,
          hadPicture: state.hadPicture || _progress.started,
        );
      }),
    );

    _subscriptions.add(
      _player!.stream.duration.listen((duration) {
        if (!_isDisposed) state = state.copyWith(duration: duration);
      }),
    );

    _subscriptions.add(
      _player!.stream.error.listen((error) {
        if (error.isNotEmpty && !_isDisposed) {
          AppLogger.error('Player error: $error');
          _onPlayerError(error);
        }
      }),
    );

    _subscriptions.add(
      _player!.stream.completed.listen((completed) {
        if (completed && !_isDisposed) _onCompleted();
      }),
    );

    _subscriptions.add(
      _player!.stream.tracks.listen((tracks) {
        if (_isDisposed) return;

        final videoTracks = tracks.video.map((t) => TrackInfo(
          id: t.id,
          title: t.title,
          language: t.language,
          codec: null,
          width: t.w,
          height: t.h,
        ),).toList();

        final audioTracks = tracks.audio.map((t) => TrackInfo(
          id: t.id,
          title: t.title,
          language: t.language,
          codec: null,
        ),).toList();

        final subtitleTracks = tracks.subtitle.map((t) => TrackInfo(
          id: t.id,
          title: t.title,
          language: t.language,
          codec: null,
        ),).toList();

        state = state.copyWith(
          videoTracks: videoTracks,
          audioTracks: audioTracks,
          subtitleTracks: subtitleTracks,
        );
      }),
    );

    _subscriptions.add(
      _player!.stream.track.listen((track) {
        if (!_isDisposed) {
          state = state.copyWith(
            currentVideoTrack: track.video.id,
            currentAudioTrack: track.audio.id,
            currentSubtitleTrack: track.subtitle.id,
          );
        }
      }),
    );
  }

  /// Decide what an error reported by the player means.
  ///
  /// media_kit forwards every error-level log line of mpv, and most of them do
  /// not end playback: a damaged audio packet, or one of several addresses of a
  /// server refusing the connection. Reconnecting on those would interrupt a
  /// stream that is fine.
  void _onPlayerError(String error) {
    // mpv skips the packet and carries on.
    if (error.startsWith('Error decoding')) return;

    // Already given up on. Late reports must not start all over.
    if (state.error != null) return;

    if (isFatalPlayerError(error)) {
      _onStreamFailed(error);
      return;
    }

    // A reconnect judges for itself whether the stream comes up.
    if (_retry.isActive || _isPaused) return;
    if (_errorGraceTimer?.isActive ?? false) return;
    final session = _session;
    final position = _progress.position;
    _errorGraceTimer = Timer(_errorGrace, () {
      if (session != _session || _progress.position != position) return;
      _onStreamFailed(error);
    });
  }

  /// The current stream is dead: reconnect, or show the error.
  void _onStreamFailed(String error) {
    if (_isDisposed || _currentChannel == null) return;
    _errorGraceTimer?.cancel();
    if (_isPaused) {
      _reopenOnPlay = true;
      return;
    }
    if (!_retry.autoRetryEnabled) {
      state = state.copyWith(error: error, isBuffering: false);
      return;
    }
    _retry.handleStreamError(
      error,
      player: _player,
      channel: _currentChannel,
      updateState: _updateState,
    );
  }

  /// The stream has ended. Live channels never do, so the connection was lost,
  /// unless this was a film that has reached its end.
  void _onCompleted() {
    final channel = _currentChannel;
    if (channel == null) return;

    final left = state.duration - _progress.position;
    if (channel.isVod &&
        state.duration > Duration.zero &&
        left < const Duration(seconds: 10)) {
      AppLogger.info('"${channel.name}" has finished');
      _openStallTimer?.cancel();
      _errorGraceTimer?.cancel();
      _isPaused = true;
      _reopenOnPlay = true;
      _filmPosition = Duration.zero;
      unawaited(_player?.stop());
      unawaited(_setKeepAwake(false));
      return;
    }

    AppLogger.warning('Stream completed unexpectedly');
    _onStreamFailed('Stream ended');
  }

  /// Keep the screen on while something is playing.
  Future<void> _setKeepAwake(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } catch (e) {
      AppLogger.warning('Could not change the wakelock: $e');
    }
  }

  /// Start a new session: whatever is still waiting to open a stream gives up.
  int _beginSession() {
    _openStallTimer?.cancel();
    _errorGraceTimer?.cancel();
    _reopenOnPlay = false;
    _isPaused = false;
    _progress.reset();
    if (state.isOpening || state.isWaitingForConnection) {
      state = state.copyWith(isOpening: false, isWaitingForConnection: false);
    }
    return ++_session;
  }

  /// Make [channel] the current one without opening it: Play does that.
  ///
  /// For a channel that was paused when something else needed its connection.
  void holdChannel(Channel channel, {Duration startAt = Duration.zero}) {
    _beginSession();
    _retry.cancelRetry(_updateState);
    _currentChannel = channel;
    _filmPosition = startAt;
    _isPaused = true;
    _reopenOnPlay = true;
    state = state.copyWith(isBuffering: false);
  }

  /// Show that a channel is on its way before it can be opened.
  void setLoading(bool isLoading) => _updateState((state) =>
      state.copyWith(isBuffering: isLoading, clearError: isLoading));

  /// Apply MPV-specific buffer settings via shared utility
  Future<void> _applyBufferSettings() async {
    final player = _player;
    if (player == null) return;
    await applyMpvBufferSettings(player, _currentBufferSize);
  }

  /// Enable or disable auto-retry
  void setAutoRetryEnabled(bool enabled) {
    _retry.autoRetryEnabled = enabled;
    AppLogger.info('Auto-retry ${enabled ? 'enabled' : 'disabled'}');
  }

  Media _mediaFor(Channel channel) => _filmPosition > Duration.zero
      ? Media(channel.streamUrl, start: _filmPosition)
      : Media(channel.streamUrl);

  /// Play a channel with current buffer settings.
  ///
  /// A film that is open already carries on where it was. [startAt] does the
  /// same for one that is not.
  Future<void> playChannel(
    Channel channel, {
    Duration startAt = Duration.zero,
  }) async {
    if (_currentChannel?.id != channel.id) _filmPosition = startAt;
    final hasStream = _currentChannel != null;
    final session = _beginSession();
    try {
      // Cancel any existing prebuffer and retry
      _prebuffer.cancelPrebuffering();
      state = state.copyWith(isPrebuffering: false, bufferedDuration: Duration.zero);
      _retry.cancelRetry(_updateState);

      // Store current channel for auto-retry
      _currentChannel = channel;

      state = state.copyWith(
        clearError: true,
        isBuffering: true,
        isOpening: true,
        hadPicture: false,
        isPrebuffering: false,
        isReconnecting: false,
        bufferedDuration: Duration.zero,
        retryAttempt: 0,
        videoTracks: const [],
        audioTracks: const [],
        subtitleTracks: const [],
      );

      // Enhanced logging for debugging
      AppLogger.info('=== PLAY CHANNEL START ===');
      AppLogger.info('Channel: ${channel.name}');
      AppLogger.info('Stream URL: ${AppLogger.redactUrl(channel.streamUrl)}');
      AppLogger.info('Buffer size: ${_currentBufferSize.displayName}');
      AppLogger.info('Platform: ${Platform.operatingSystem}');

      // Apply buffer settings before playing (desktop only - uses MPV)
      await _applyBufferSettings();
      if (session != _session) return;

      // Not left to the player: the provider would count both streams.
      if (hasStream) await _closeStream();
      if (session != _session) return;
      // A TV that has gone away may still be served, and that takes one of the
      // provider's connections.
      await ref.read(castControllerProvider.notifier).releaseStream();
      if (session != _session) return;
      if (!await _waitForConnection(channel, () => session != _session)) return;

      AppLogger.info('Opening media stream...');

      // Always open with play=true — MPV's cache-pause-initial and
      // cache-pause-wait settings handle prebuffering natively. Opening
      // with play=false on live MPEG-TS streams causes the server to
      // drop the stalled connection.
      if (_player == null) return;
      // Armed BEFORE open: on a silent server this await never returns.
      _armOpenStallWatchdog();
      final opened = _player!.open(_mediaFor(channel), play: true);
      state = state.copyWith(isOpening: false);
      await opened;

      if (session != _session) return;

      AppLogger.info('Media opened successfully, play=true');

      // Keep screen awake during playback
      unawaited(_setKeepAwake(true));
    } catch (e, stack) {
      if (session != _session) return;
      AppLogger.error('=== PLAY CHANNEL FAILED ===');
      AppLogger.error('Error: $e');
      AppLogger.error('Stack: $stack');
      _prebuffer.cancelPrebuffering();
      state = state.copyWith(
        isBuffering: false,
        isOpening: false,
        isPrebuffering: false,
        bufferedDuration: Duration.zero,
        error: e.toString(),
      );
    }
  }

  Future<void> _closeStream() async {
    try {
      // A server that hangs must not hold up the next channel.
      await _player?.stop().timeout(const Duration(seconds: 3));
    } catch (e) {
      AppLogger.warning('Could not close the previous stream: $e');
    }
  }

  /// Wait until the provider can take another connection. Returns false if
  /// [channel] should not be opened any more.
  Future<bool> _waitForConnection(
    Channel channel,
    bool Function() isCancelled,
  ) async {
    await ref.read(connectionGateProvider).wait(
      channel.streamUrl,
      isCancelled: () => _isDisposed || isCancelled(),
      onBusy: () => state = state.copyWith(isWaitingForConnection: true),
    );
    if (_isDisposed || isCancelled()) return false;
    if (state.isWaitingForConnection) {
      state = state.copyWith(isWaitingForConnection: false);
    }
    return true;
  }

  /// Arm (or re-arm) the open-stall watchdog. If the stream hasn't reached
  /// healthy playback when it fires — and no error/retry flow has taken
  /// over — the stream is declared dead: the stalled
  /// connection is aborted (freeing the provider's connection slot) and the
  /// error card with its Retry button is shown. A healthy stream makes the
  /// timer a no-op, so there is no need to cancel it on success.
  ///
  /// [buffered] is how far the buffer was filled when it was last checked.
  void _armOpenStallWatchdog([Duration buffered = Duration.zero]) {
    _openStallTimer?.cancel();
    _openStallTimer = Timer(_openStallTimeout, () {
      if (_isDisposed || _currentChannel == null) return;
      if (state.error != null) return; // error card already showing
      if (_retry.isActive) return; // the reconnect has its own timeout
      // A stream that has started may be rebuffering right now; that is fine.
      if (_progress.started) return;
      // Filling a large buffer takes a while. Fine, as long as more comes in.
      if (state.bufferedDuration != buffered) {
        _armOpenStallWatchdog(state.bufferedDuration);
        return;
      }
      AppLogger.warning(
          'Stream stalled: nothing received for ${_openStallTimeout.inSeconds}s '
          'and no error from mpv — giving up');
      _errorGraceTimer?.cancel();
      // A server that answers but sends nothing is not a transient failure;
      // don't burn retry attempts on it. Manual Retry stays available.
      _retry.resetRetryState();
      // stop() aborts the hung open and closes the connection.
      _player?.stop().catchError((Object e) {
        AppLogger.warning('Stall watchdog: player stop failed: $e');
      });
      state = state.copyWith(
        isBuffering: false,
        isPrebuffering: false,
        isReconnecting: false,
        retryAttempt: 0,
        error:
            'The channel is not sending any data — it may be offline right now.',
      );
    });
  }

  /// Fully release the native player before the Android activity finishes.
  ///
  /// Exiting with a live video texture crashes the app: the engine's
  /// ImageReaderSurfaceProducer delivers leftover frames after FlutterJNI
  /// detaches (flutter/flutter#188300). Awaiting the player's disposal tears
  /// the texture down first so no callback can fire into the dead engine.
  Future<void> shutdownForExit() async {
    _isDisposed = true;
    _beginSession();
    _prebuffer.dispose();
    _retry.dispose();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _currentChannel = null;

    final player = _player;
    _player = null;
    _videoController = null;
    if (player != null) {
      await player.dispose();
    }

    await _setKeepAwake(false);
  }

  /// Refresh/reload the current channel (useful for frozen streams)
  Future<void> refreshChannel(Channel channel) {
    AppLogger.info('Refreshing channel: ${channel.name}');
    return playChannel(channel);
  }

  /// Set buffer size for streaming
  /// If a channel is currently playing, refreshes the stream to apply new buffer
  Future<void> setBufferSize(BufferSize size) async {
    final previousSize = _currentBufferSize;
    _currentBufferSize = size;
    state = state.copyWith(bufferSize: size);
    AppLogger.info('Buffer size set: ${size.displayName}');

    // Persist to database
    _persistBufferSize(size);

    // Apply new buffer settings
    await _applyBufferSettings();

    // If currently playing a channel and buffer size changed, refresh to apply new buffer
    final channel = _currentChannel;
    if (channel != null && previousSize != size && state.isPlaying) {
      AppLogger.info('Refreshing stream to apply new buffer size...');
      await refreshChannel(channel);
    }
  }

  /// Play/Pause toggle
  Future<void> playPause() async {
    // The player reports "playing" even when nothing is loaded.
    final isLoaded = _currentChannel != null && !_reopenOnPlay;
    final isPlaying =
        isLoaded && ((_player?.state.playing ?? false) || state.isOpening);
    await (isPlaying || _retry.isActive ? pause() : play());
  }

  /// Play
  Future<void> play() async {
    final channel = _currentChannel ?? ref.read(currentChannelProvider);
    if (channel == null) return;
    if (_currentChannel == null || _reopenOnPlay || state.error != null) {
      // Nothing is loaded to resume.
      await playChannel(channel);
      return;
    }
    _isPaused = false;
    if (!_progress.started) {
      state = state.copyWith(isBuffering: true);
      _armOpenStallWatchdog();
    }
    await _player?.play();
  }

  /// Pause
  Future<void> pause() async {
    final channel = _currentChannel;
    if (state.isOpening && channel != null) {
      // Nothing is open yet that could be paused.
      holdChannel(channel, startAt: _filmPosition);
      return;
    }
    // A paused stream makes no progress. That does not mean it is dead.
    _openStallTimer?.cancel();
    _errorGraceTimer?.cancel();
    if (_isStarting) state = state.copyWith(isBuffering: false);
    _isPaused = true;
    if (_retry.isActive) {
      // A reconnect would start playing again on its own.
      _retry.cancelRetry(_updateState);
      _reopenOnPlay = true;
      await _player?.stop();
      return;
    }
    await _player?.pause();
  }

  /// Stop playback and release the stream connection.
  Future<void> stop() async {
    final session = _beginSession();
    _prebuffer.cancelPrebuffering();
    state = state.copyWith(
      isBuffering: false,
      isPrebuffering: false,
      bufferedDuration: Duration.zero,
    );
    _retry.cancelRetry(_updateState);
    _filmPosition = Duration.zero;
    if (_currentChannel != null) _releasedAt = clock.now();
    _currentChannel = null;

    // Disable mpv's auto-reconnect before stopping to ensure the HTTP
    // connection is actually closed, not kept alive for reuse.
    final player = _player;
    if (player != null) {
      try {
        final nativePlayer = player.platform;
        if (nativePlayer is native_player.NativePlayer) {
          await nativePlayer.setProperty('stream-open-filename', '');
        }
      } catch (_) {}
      await player.stop();
    }
    // Allow screen to sleep when not playing
    if (session == _session) await _setKeepAwake(false);
  }

  /// Set volume (0.0 to 1.0)
  Future<void> setVolume(double volume) async {
    // The steps of the slider do not end at exactly zero.
    if (volume < 0.01) volume = 0;
    // The player answers late while a stream hangs. The slider must not.
    state = state.copyWith(volume: volume);
    await _player?.setVolume(volume * 100);
  }

  /// Come back to the current volume after silence and, on a PC, at the next
  /// start. For when the user has let go of the slider.
  Future<void> keepVolume() async {
    // With the arrow keys that is after every step on the way to silence. All
    // of them are one change.
    final now = clock.now();
    final last = _keptAt;
    _keptAt = now;
    if (last == null || now.difference(last) > const Duration(seconds: 1)) {
      _volumeBefore = _keptVolume;
    }
    _keptVolume =
        state.volume < _minKeptVolume ? _volumeBefore : state.volume;
    if (!_remembersVolume) return;
    try {
      final db = DatabaseService.instance;
      await (db.update(db.appSettingsTable)..where((t) => t.id.equals(1)))
          .write(AppSettingsTableCompanion(volume: Value(_keptVolume)));
    } catch (e) {
      AppLogger.warning('Could not save the volume to database: $e');
    }
  }

  /// Toggle mute. Also brings back the sound if the slider is at zero.
  void toggleMute() {
    final player = _player;
    if (player == null) return;
    if (state.isSilent) {
      final volume = state.volume > 0 ? state.volume : _keptVolume;
      state = state.copyWith(isMuted: false, volume: volume);
      player.setVolume(volume * 100);
    } else {
      state = state.copyWith(isMuted: true);
      player.setVolume(0);
    }
  }

  /// Seek to position
  Future<void> seek(Duration position) async {
    await _player?.seek(position);
  }

  /// Toggle fullscreen
  Future<void> toggleFullscreen() async {
    await _displayMode.toggleFullscreen(
      state.isFullscreen,
      onChanged: (fullscreen) {
        state = state.copyWith(isFullscreen: fullscreen);
      },
    );
  }

  /// Set fullscreen state
  Future<void> setFullscreen(bool fullscreen) async {
    await _displayMode.setFullscreen(
      fullscreen,
      onChanged: (fs) {
        state = state.copyWith(isFullscreen: fs);
      },
    );
  }

  /// Set video track
  Future<void> setVideoTrack(String trackId) async {
    final tracks = _player?.state.tracks.video ?? [];
    if (tracks.isEmpty) return;
    final track = tracks.firstWhere(
      (t) => t.id == trackId,
      orElse: () => tracks[0],
    );
    await _player?.setVideoTrack(track);
    AppLogger.info('Video track set: $trackId');
  }

  /// Set audio track
  Future<void> setAudioTrack(String trackId) async {
    final tracks = _player?.state.tracks.audio ?? [];
    if (tracks.isEmpty) return;
    final track = tracks.firstWhere(
      (t) => t.id == trackId,
      orElse: () => tracks[0],
    );
    await _player?.setAudioTrack(track);
    AppLogger.info('Audio track set: $trackId');
  }

  /// Set subtitle track
  Future<void> setSubtitleTrack(String? trackId) async {
    if (_player == null) return;
    if (trackId == null) {
      await _player?.setSubtitleTrack(SubtitleTrack.no());
      AppLogger.info('Subtitles disabled');
      return;
    }
    final tracks = _player?.state.tracks.subtitle ?? [];
    final track = tracks.firstWhere(
      (t) => t.id == trackId,
      orElse: () => SubtitleTrack.no(),
    );
    await _player?.setSubtitleTrack(track);
    AppLogger.info('Subtitle track set: $trackId');
  }

  /// Set playback speed
  Future<void> setPlaybackSpeed(double speed) async {
    await _player?.setRate(speed);
    state = state.copyWith(playbackSpeed: speed);
    AppLogger.info('Playback speed set: ${speed}x');
  }

  /// Set aspect ratio mode
  void setAspectRatioMode(AspectRatioMode mode) {
    state = state.copyWith(aspectRatioMode: mode);
    AppLogger.info('Aspect ratio mode set: ${mode.displayName}');
  }

  /// Cycle through aspect ratio modes
  void cycleAspectRatio() {
    const modes = AspectRatioMode.values;
    final currentIndex = modes.indexOf(state.aspectRatioMode);
    final nextIndex = (currentIndex + 1) % modes.length;
    setAspectRatioMode(modes[nextIndex]);
  }

  /// Toggle Picture-in-Picture mode (small always-on-top window)
  Future<void> togglePiPMode() async {
    await _displayMode.togglePiPMode(
      currentPiP: state.isPiPMode,
      currentFullscreen: state.isFullscreen,
      onChanged: ({required bool isPiP, bool? isFullscreen}) {
        state = state.copyWith(
          isPiPMode: isPiP,
          isFullscreen: isFullscreen ?? state.isFullscreen,
        );
      },
    );
  }

  /// Set Picture-in-Picture mode
  Future<void> setPiPMode(bool pip) async {
    await _displayMode.setPiPMode(
      pip,
      currentFullscreen: state.isFullscreen,
      onChanged: ({required bool isPiP, bool? isFullscreen}) {
        state = state.copyWith(
          isPiPMode: isPiP,
          isFullscreen: isFullscreen ?? state.isFullscreen,
        );
      },
    );
  }

  /// Open current stream in external player (VLC, mpv, etc.)
  Future<bool> openInExternalPlayer() async {
    if (_currentChannel == null) {
      AppLogger.warning('No channel to open in external player');
      return false;
    }
    return _externalPlayer.openInExternalPlayer(_currentChannel!.streamUrl);
  }

}

/// Video player controller provider
final playerControllerProvider =
    NotifierProvider<PlayerControllerNotifier, PlayerState>(
  PlayerControllerNotifier.new,
);
