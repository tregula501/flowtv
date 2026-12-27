import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../domain/services/cast_types.dart' show CastDeviceInfo;
import 'cast_provider.dart';
import 'channel_provider.dart';
import 'multiview_provider.dart';
import 'player_provider.dart';

final watchControllerProvider =
    Provider<WatchController>((ref) => WatchController(ref));

/// Decides where a channel plays: on this device, or on the TV while casting.
///
/// Everything that starts a channel goes through here. Many providers allow a
/// single connection, so playing locally next to a cast stops the cast.
class WatchController {
  WatchController(this._ref);

  /// How long a provider needs to notice that a connection was closed. Opening
  /// the next one earlier gets it refused. Do not shorten without testing on a
  /// real TV.
  static const _releaseBeforeCast = Duration(seconds: 4);
  static const _releaseAfterCast = Duration(seconds: 2);

  final Ref _ref;

  /// Bumped by every request. One that has waited gives up if it is no longer
  /// the latest.
  int _request = 0;

  /// The channel the TV was told to play.
  int? _castChannelId;

  /// The request that waits for the provider after a cast.
  int? _bringingBack;

  /// Whether the current channel is about to open on this device by itself.
  bool get isBringingBack => _bringingBack == _request;

  PlayerControllerNotifier get _player =>
      _ref.read(playerControllerProvider.notifier);
  CastControllerNotifier get _cast => _ref.read(castControllerProvider.notifier);
  CastState get _castState => _ref.read(castControllerProvider);

  /// Watch [channel], wherever the user is watching.
  Future<void> watch(Channel channel) async {
    _ref.read(currentChannelProvider.notifier).select(channel);
    _ref.read(channelManagerProvider).markAsWatched(channel.id);

    // Already on the TV. Loading it again would only interrupt it.
    if (_castState.isCasting &&
        _castState.failure == null &&
        _castChannelId == channel.id) {
      return;
    }

    if (_castState.isConnected) {
      await moveToTv(channel);
    } else {
      await _playHere(channel, ++_request);
    }
  }

  /// Connect to [device] and move what the user is watching there. Returns
  /// whether the TV could be reached; [onConnected] is called when it is.
  Future<bool> connect(
    CastDeviceInfo device, {
    VoidCallback? onConnected,
  }) async {
    if (!await _cast.connect(device)) return false;
    onConnected?.call();

    // Connecting can take half a minute. The user may have picked another
    // channel since, or closed the player.
    final channel = _ref.read(currentChannelProvider);
    if (channel != null) await moveToTv(channel);
    return true;
  }

  /// Play [channel] on the connected TV instead of this device. Returns whether
  /// the TV was told to play it.
  Future<bool> moveToTv(Channel channel) async {
    final request = ++_request;
    _ref.read(currentChannelProvider.notifier).select(channel);
    _castChannelId = channel.id;
    _cast.setPreparing(true);

    if (_player.currentChannel != null) await _player.stop();
    final multiView = _ref.read(multiViewControllerProvider.notifier);
    await multiView.giveUp(channel);
    // Also if the user has closed the player or a tile just before.
    for (final releasedAt
        in [_player.releasedAt, multiView.releasedAt].nonNulls) {
      final wait = _releaseBeforeCast - clock.now().difference(releasedAt);
      if (wait > Duration.zero) await Future.delayed(wait);
    }
    if (request != _request) return false;
    _cast.setPreparing(false);

    // The player was closed in the meantime.
    if (!_isSelected(channel)) return false;

    if (!_castState.isConnected) {
      // The TV has gone away. Do not leave the user with nothing.
      await _playHere(channel, request);
      return false;
    }
    _player.setLoading(false);
    return _cast.castMedia(
      url: channel.streamUrl,
      title: channel.name,
      subtitle: channel.group,
      imageUrl: channel.logoUrl,
    );
  }

  /// Stop casting and carry on with the current channel on this device.
  Future<void> bringBack() async {
    final request = _bringingBack = ++_request;
    // The TV takes a moment to let go. Until then its state is shown here.
    _cast.setPreparing(_castState.isCasting);
    _castChannelId = null;
    if (_player.currentChannel == null) _player.setLoading(true);
    await _cast.disconnect();
    if (request == _request) _cast.setPreparing(false);
    await Future.delayed(_releaseAfterCast);

    // The user may have closed the player or picked something else by now.
    if (request != _request) return;
    _bringingBack = null;
    final channel = _ref.read(currentChannelProvider);
    if (channel == null) return;
    // Or pressed play, and it is open already.
    if (_player.currentChannel?.id == channel.id) return;
    await _playHere(channel, request);
  }

  Future<void> _playHere(Channel channel, int request) async {
    _cast.setPreparing(false);
    _castChannelId = null;

    // A TV that went away may still be served.
    await _cast.releaseStream();
    if (request != _request) return;

    final multiView = _ref.read(multiViewControllerProvider.notifier);
    if (_ref.read(multiViewControllerProvider).isEnabled) {
      multiView.resumeOnLeave(channel);
    } else if (WidgetsBinding.instance.lifecycleState ==
        AppLifecycleState.paused) {
      // The user has left the app while this was waiting.
      _player.holdChannel(channel);
    } else {
      await _player.playChannel(channel);
    }
  }

  bool _isSelected(Channel channel) =>
      _ref.read(currentChannelProvider)?.id == channel.id;
}
