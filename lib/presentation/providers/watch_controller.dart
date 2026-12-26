import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;
import 'cast_provider.dart';
import 'channel_provider.dart';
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

  PlayerControllerNotifier get _player =>
      _ref.read(playerControllerProvider.notifier);
  CastControllerNotifier get _cast => _ref.read(castControllerProvider.notifier);

  /// Watch [channel], wherever the user is watching.
  Future<void> watch(Channel channel) async {
    final request = ++_request;
    _cast.setPreparing(false);
    _ref.read(currentChannelProvider.notifier).select(channel);
    _ref.read(channelManagerProvider).markAsWatched(channel.id);

    if (_ref.read(castControllerProvider).isConnected) {
      await _castNow(channel);
    } else {
      // A TV that went away may still be served.
      await _cast.releaseStream();
      if (request != _request) return;
      await _player.playChannel(channel);
    }
  }

  /// Move [channel] from this device to the connected TV. Returns whether the
  /// TV was told to play it.
  Future<bool> moveToTv(Channel channel) async {
    final request = ++_request;
    _ref.read(currentChannelProvider.notifier).select(channel);
    _cast.setPreparing(true);

    await _player.stop();
    await Future.delayed(_releaseBeforeCast);
    if (request != _request) return false;

    _cast.setPreparing(false);
    if (!_ref.read(castControllerProvider).isConnected) {
      // The TV went away in the meantime. Do not leave the user with nothing.
      await _player.playChannel(channel);
      return false;
    }
    return _castNow(channel);
  }

  /// Stop casting and carry on with the current channel on this device.
  Future<void> bringBack() async {
    final request = ++_request;
    _cast.setPreparing(false);
    await _cast.disconnect();
    await Future.delayed(_releaseAfterCast);

    // The user may have closed the player or picked something else by now.
    final channel = _ref.read(currentChannelProvider);
    if (request != _request || channel == null) return;
    await _player.playChannel(channel);
  }

  Future<bool> _castNow(Channel channel) => _cast.castMedia(
        url: channel.streamUrl,
        title: channel.name,
        subtitle: channel.group,
        imageUrl: channel.logoUrl,
      );
}
