import 'dart:async';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../core/utils/time_zones.dart';
import '../../data/datasources/local/database_service.dart';
import '../../domain/services/event_names.dart';
import '../../domain/services/event_schedule.dart';
import 'connectivity_provider.dart';
import 'playlist_provider.dart';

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

  /// The list being downloaded, and the one that failed last.
  ({int playlistId, Future<bool> done})? _running;
  ({int playlistId, DateTime at})? _failure;

  /// The last list that was found to have no channels for events.
  ({int playlistId, DateTime? refreshedAt})? _withoutEvents;

  void start() {
    _timer ??= Timer.periodic(_checkEvery, (_) => updateIfStale());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Download the list again if it is out of date and the user allows it.
  Future<void> updateIfStale() async {
    try {
      final playlist = await _activePlaylist();
      if (playlist == null || !_isDue(playlist)) return;
      if (!await _hasEventChannels(playlist)) return;
      if (!_ref.mounted) return;
      if (!await _ref.read(refreshPlaylistsOnLaunchProvider.notifier).saved) {
        return;
      }
      // All of that took a moment, in which another download may have started,
      // and the app may have been closed.
      if (!_ref.mounted || !_isDue(playlist)) return;
      AppLogger.info('The list of events is out of date, updating it');
      await _update(playlist);
    } catch (e) {
      AppLogger.warning('Could not check the list of events: $e');
    }
  }

  /// Download the list again now. Returns whether that worked. If it did not,
  /// the user is told.
  Future<bool> updateNow() async {
    try {
      final playlist = await _activePlaylist();
      if (playlist == null) return false;
      if (await _update(playlist)) return true;
      if (_ref.mounted) {
        _ref.read(playlistManagerProvider).showProblem(playlist.id);
      }
      return false;
    } catch (e) {
      AppLogger.warning('Could not update the list of events: $e');
      return false;
    }
  }

  /// As it is stored right now. [activePlaylistProvider] follows a moment later,
  /// and a list that was just downloaded would look out of date.
  Future<Playlist?> _activePlaylist() {
    final db = DatabaseService.instance;
    return (db.select(db.playlists)
          ..where((t) => t.isActive)
          ..limit(1))
        .getSingleOrNull();
  }

  bool _isDue(Playlist playlist) {
    final now = clock.now();
    if (!isStale(playlist.lastRefresh, now)) return false;
    if (_failure case (:final playlistId, :final at)
        when playlistId == playlist.id && now.difference(at) < _retryAfter) {
      return false;
    }
    return _ref.read(connectivityProvider).value == true &&
        !_ref.read(playlistProgressProvider).isLoading;
  }

  /// Download [playlist], or join a download of it that is already under way.
  /// There is never more than one.
  Future<bool> _update(Playlist playlist) async {
    while (true) {
      if (_running case final running?) {
        final worked = await running.done;
        if (running.playlistId == playlist.id) return worked;
      } else if (_ref.read(playlistProgressProvider).isLoading) {
        // The refresh at launch, or one the user has started in the settings.
        await _endOfOtherDownload();
        final stored = await _activePlaylist();
        if (stored == null || stored.id != playlist.id) return false;
        if (stored.lastRefresh != playlist.lastRefresh) return true;
      } else {
        break;
      }
      if (!_ref.mounted) return false;
    }
    final done = _refresh(playlist.id).whenComplete(() => _running = null);
    _running = (playlistId: playlist.id, done: done);
    return done;
  }

  Future<void> _endOfOtherDownload() {
    final ended = Completer<void>();
    // On the container: nobody listens to this provider, and what it listens to
    // is paused for that long.
    final progress = _ref.container.listen(playlistProgressProvider, (_, next) {
      if (!next.isLoading && !ended.isCompleted) ended.complete();
    });
    return ended.future.whenComplete(progress.close);
  }

  Future<bool> _refresh(int playlistId) async {
    try {
      await _ref.read(playlistManagerProvider).refreshPlaylist(playlistId);
      _failure = null;
      return true;
    } catch (e) {
      _failure = (playlistId: playlistId, at: clock.now());
      AppLogger.warning('Could not update the list of events: $e');
      return false;
    }
  }

  /// Whether a list from [refreshedAt] is too old at [now]. The day changes when
  /// it does in New York, like the names, and once more when the night is over:
  /// not every provider is awake at midnight.
  static bool isStale(DateTime? refreshedAt, DateTime now) {
    if (refreshedAt == null) return true;
    if (now.difference(refreshedAt) >= _maxAge) return true;
    return EventZone.eastern.clockAt(refreshedAt).day !=
            EventZone.eastern.clockAt(now).day ||
        listDayAt(refreshedAt) != listDayAt(now);
  }

  /// A list of movies or news channels does not need this.
  Future<bool> _hasEventChannels(Playlist playlist) async {
    final list = (playlistId: playlist.id, refreshedAt: playlist.lastRefresh);
    if (list == _withoutEvents) return false;

    final db = DatabaseService.instance;
    final channels = db.channels;
    final rows = await (db.selectOnly(channels)
          ..addColumns([channels.name, channels.group, channels.epgId])
          ..where(channels.playlistId.equals(playlist.id) &
              channels.isVod.not()))
        .get();
    final now = clock.now();
    // Not only games that are still to come: in a list from last week there are
    // none left.
    final hasEvents = rows.any((row) {
      final name = row.read(channels.name)!;
      return isEventChannel(name, guideId: row.read(channels.epgId)) ||
          parseEventName(name, group: row.read(channels.group), now: now) !=
              null;
    });
    if (!hasEvents) _withoutEvents = list;
    return hasEvents;
  }
}
