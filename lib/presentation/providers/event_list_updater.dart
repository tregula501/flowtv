import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../core/utils/time_zones.dart';
import '../../data/datasources/local/drift/app_database.dart' show Playlist;
import '../../domain/services/event_names.dart';
import 'channel_provider.dart';
import 'connectivity_provider.dart';
import 'playlist_provider.dart';
import 'today_provider.dart';

/// Keeps the names of event channels current while the app is open.
///
/// Providers rename them every day, and fill in games as they become known. A
/// list from yesterday shows yesterday's games.
final eventListUpdaterProvider = Provider<EventListUpdater>((ref) {
  final updater = EventListUpdater(ref);
  ref.onDispose(updater.stop);
  return updater;
});

class EventListUpdater {
  EventListUpdater(this._ref);

  static const _checkEvery = Duration(minutes: 15);

  /// Within a day. The list is small, but the provider's server is not ours.
  static const _maxAge = Duration(hours: 6);

  /// After a failure.
  static const _retryAfter = Duration(hours: 1);

  final Ref _ref;
  Timer? _timer;
  DateTime? _failedAt;
  Future<bool>? _running;

  void start() {
    _timer ??= Timer.periodic(_checkEvery, (_) => updateIfStale());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Download the list again if it is out of date and the user allows it.
  Future<void> updateIfStale() async {
    final playlist = _ref.read(activePlaylistProvider);
    if (playlist == null || !isStale(playlist.lastRefresh, clock.now())) return;
    if (_failedAt case final failedAt?
        when clock.now().difference(failedAt) < _retryAfter) {
      return;
    }
    if (_ref.read(connectivityProvider).value != true) return;
    if (_ref.read(playlistProgressProvider).isLoading) return;
    if (!_hasEventChannels()) return;
    if (!await _ref.read(refreshPlaylistsOnLaunchProvider.notifier).saved) {
      return;
    }
    AppLogger.info('The list of events is out of date, updating it');
    await _update(playlist);
  }

  /// Download the list again now. Returns whether that worked.
  Future<bool> updateNow() async {
    final playlist = _ref.read(activePlaylistProvider);
    return playlist != null && await _update(playlist);
  }

  Future<bool> _update(Playlist playlist) =>
      _running ??= _refresh(playlist).whenComplete(() => _running = null);

  Future<bool> _refresh(Playlist playlist) async {
    try {
      await _ref.read(playlistManagerProvider).refreshPlaylist(playlist.id);
      _failedAt = null;
      return true;
    } catch (e) {
      _failedAt = clock.now();
      AppLogger.warning('Could not update the list of events: $e');
      return false;
    }
  }

  /// Whether a list from [refreshedAt] is too old at [now]. The day changes when
  /// it does in New York, like the names.
  static bool isStale(DateTime? refreshedAt, DateTime now) {
    if (refreshedAt == null) return true;
    if (now.difference(refreshedAt) >= _maxAge) return true;
    return EventZone.eastern.clockAt(refreshedAt).day !=
        EventZone.eastern.clockAt(now).day;
  }

  /// A list of movies or news channels does not need this.
  bool _hasEventChannels() =>
      _ref.read(eventsByChannelProvider).isNotEmpty ||
      (_ref.read(channelsProvider).value ?? const [])
          .any((channel) => isIdleSlot(channel.name));
}
