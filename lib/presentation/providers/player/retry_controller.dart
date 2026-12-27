import 'dart:async';
import 'dart:math';

import 'package:media_kit/media_kit.dart' hide PlayerState;

import '../../../core/utils/logger.dart';
import '../../../data/datasources/local/database_service.dart';
import '../player_provider.dart' show PlayerState;

/// Manages auto-retry / reconnection logic when a stream errors out.
class RetryController {
  static const int maxRetries = 3;

  /// How long a reconnected stream has to survive before its earlier attempts
  /// are forgotten. Without this, a stream that dies a few seconds after every
  /// reopen would reconnect forever.
  static const stableAfter = Duration(seconds: 10);

  static const _pollInterval = Duration(milliseconds: 100);
  static const _stopTimeout = Duration(seconds: 3);

  int retryAttempt = 0;
  bool isRetrying = false;
  bool autoRetryEnabled = true;

  Timer? _retryTimer;
  Timer? _stableTimer;

  /// Bumped whenever the current cycle is abandoned. A running attempt compares
  /// it after every wait, so it cannot reopen a channel the user has left.
  int _generation = 0;

  /// Failure reported by the player while an attempt is running.
  String? _attemptError;

  /// Invoked right before each reconnect re-open.
  void Function()? onOpenAttempt;

  /// What to open for a channel.
  Media Function(Channel channel) mediaFor =
      (channel) => Media(channel.streamUrl);

  /// Waits until the provider can take another connection. Returns false if the
  /// channel should not be opened any more.
  Future<bool> Function(Channel channel, bool Function() isCancelled)
      waitForConnection = (_, _) async => true;

  /// Whether the reopened stream is really playing.
  bool Function()? hasPlaybackStarted;

  /// How long a reopened stream may take to start. Depends on the buffer, which
  /// mpv fills before it shows anything.
  Duration Function() attemptTimeout = () => const Duration(seconds: 8);

  /// Whether a retry is scheduled or running.
  bool get isActive => isRetrying || _retryTimer != null;

  /// Handle a stream error, possibly scheduling a retry.
  ///
  /// [updateState] is a callback that applies a transformation to the current
  /// [PlayerState].
  void handleStreamError(
    String error, {
    required Player? player,
    required Channel? channel,
    required void Function(PlayerState Function(PlayerState)) updateState,
  }) {
    if (!autoRetryEnabled || channel == null) return;

    // The running attempt decides what its own failure means.
    if (isRetrying) {
      _attemptError ??= error;
      return;
    }

    // One failure is usually reported several times. Only the first counts.
    if (_retryTimer != null) return;

    _stableTimer?.cancel();

    // Check if we've exceeded max retries
    if (retryAttempt >= maxRetries) {
      AppLogger.error('Max retry attempts reached ($maxRetries), giving up');
      resetRetryState();
      updateState((s) => s.copyWith(
            error: 'Connection lost after $maxRetries retry attempts: $error',
            isReconnecting: false,
            isBuffering: false,
            retryAttempt: 0,
          ));
      // Give the provider its connection back.
      unawaited(_stop(player));
      return;
    }

    // Calculate delay with exponential backoff + jitter: ~1s, ~2s, ~4s
    final baseDelayMs = (1 << retryAttempt) * 1000;
    final jitter = (baseDelayMs * 0.25 * (2 * Random().nextDouble() - 1)).toInt();
    final delayMs = baseDelayMs + jitter;
    retryAttempt++;

    AppLogger.info(
        'Stream error, retry attempt $retryAttempt/$maxRetries in ${delayMs}ms');

    updateState((s) => s.copyWith(
          isReconnecting: true,
          retryAttempt: retryAttempt,
          clearError: true,
        ));

    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      _retryTimer = null;
      // The last attempt may have come good just after its time was up.
      if (retryAttempt > 1 && (hasPlaybackStarted?.call() ?? false)) {
        _succeed(updateState);
        return;
      }
      attemptReconnect(
        player: player,
        channel: channel,
        updateState: updateState,
      );
    });
  }

  /// Try to reconnect to [channel].
  Future<void> attemptReconnect({
    required Player? player,
    required Channel? channel,
    required void Function(PlayerState Function(PlayerState)) updateState,
  }) async {
    if (channel == null) return;

    final generation = _generation;
    bool abandoned() => generation != _generation;

    isRetrying = true;
    AppLogger.info('Attempting reconnect to ${channel.name}...');

    await _stop(player);
    if (abandoned()) return;
    await Future.delayed(const Duration(milliseconds: 500));
    if (abandoned()) return;
    if (!await waitForConnection(channel, abandoned)) return;

    // Whatever was reported up to here belongs to the old connection.
    _attemptError = null;
    onOpenAttempt?.call();

    // Not awaited: on a silent server this may never return.
    unawaited(Future.sync(
      () => player?.open(mediaFor(channel), play: true),
    ).catchError((Object e) {
      if (!abandoned()) _attemptError ??= e.toString();
    }));

    final timeout = attemptTimeout();
    for (var waited = Duration.zero;
        waited < timeout;
        waited += _pollInterval) {
      await Future.delayed(_pollInterval);
      if (abandoned()) return;

      if (hasPlaybackStarted?.call() ?? false) {
        _succeed(updateState);
        return;
      }
      if (_attemptError != null) break;
    }

    final failure = _attemptError ?? 'The channel is not sending any data';
    AppLogger.warning('Reconnect attempt failed: $failure');
    isRetrying = false;
    handleStreamError(
      failure,
      player: player,
      channel: channel,
      updateState: updateState,
    );
  }

  void _succeed(
      void Function(PlayerState Function(PlayerState)) updateState) {
    AppLogger.info('Reconnect successful!');
    isRetrying = false;
    _stableTimer?.cancel();
    _stableTimer = Timer(stableAfter, () => retryAttempt = 0);
    updateState((s) => s.copyWith(
          isReconnecting: false,
          retryAttempt: 0,
          clearError: true,
        ));
  }

  Future<void> _stop(Player? player) async {
    try {
      await player?.stop().timeout(_stopTimeout);
    } catch (e) {
      AppLogger.warning('Could not stop the player: $e');
    }
  }

  /// Reset all retry state and abandon any attempt in progress.
  void resetRetryState() {
    _generation++;
    retryAttempt = 0;
    isRetrying = false;
    _attemptError = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stableTimer?.cancel();
    _stableTimer = null;
  }

  /// Cancel any pending retry and clear reconnecting flags via [updateState].
  void cancelRetry(
      void Function(PlayerState Function(PlayerState)) updateState) {
    resetRetryState();
    updateState((s) =>
        s.copyWith(isReconnecting: false, retryAttempt: 0, clearError: true));
  }

  /// Release timers and abandon any attempt in progress.
  void dispose() => resetRetryState();
}
