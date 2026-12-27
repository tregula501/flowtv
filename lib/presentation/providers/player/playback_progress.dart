import 'package:clock/clock.dart';

/// Tracks whether an opened stream is really delivering picture or sound.
///
/// media_kit reports `playing: true` as soon as a stream is opened, even if the
/// server never answers, so that flag cannot tell a live stream from a dead one.
/// A moving position can.
class PlaybackProgress {
  /// How long the position has to keep moving before the stream counts as
  /// started. Position events of the previous stream can still arrive in a
  /// burst right after a switch; they never span this long.
  static const _confirmAfter = Duration(milliseconds: 400);

  DateTime? _firstMoveAt;
  Duration _position = Duration.zero;
  bool _started = false;

  /// Whether the current stream has started. Stays true through rebuffering.
  bool get started => _started;

  /// The last reported position of the current stream.
  Duration get position => _position;

  /// Forget the previous stream. Call when opening a new one.
  void reset() {
    _firstMoveAt = null;
    _position = Duration.zero;
    _started = false;
  }

  void onPosition(Duration position) {
    // The player goes back to zero whenever a stream is stopped or replaced.
    if (position == Duration.zero) {
      reset();
      return;
    }
    if (position == _position) return;
    _position = position;

    final now = clock.now();
    final firstMoveAt = _firstMoveAt ??= now;
    if (now.difference(firstMoveAt) >= _confirmAfter) _started = true;
  }
}
