import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/database_service.dart';
import '../../data/repositories/epg_repository.dart';
import '../../core/errors/exceptions.dart';
import '../../core/utils/logger.dart';
import 'playlist_provider.dart';

/// EPG repository provider
final epgRepositoryProvider = Provider<EpgRepository>((ref) {
  return EpgRepository();
});

/// Progress state for tracking long-running operations
class ProgressState {
  final int current;
  final int total;
  final String phase;
  final bool isLoading;

  const ProgressState({
    this.current = 0,
    this.total = 0,
    this.phase = '',
    this.isLoading = false,
  });

  double get progress => total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;

  ProgressState copyWith({
    int? current,
    int? total,
    String? phase,
    bool? isLoading,
  }) {
    return ProgressState(
      current: current ?? this.current,
      total: total ?? this.total,
      phase: phase ?? this.phase,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

/// EPG progress state notifier
class EpgProgressNotifier extends Notifier<ProgressState> {
  @override
  ProgressState build() => const ProgressState();

  void startLoading(String phase) {
    state = ProgressState(phase: phase, isLoading: true);
  }

  void updateProgress(int current, int total, String phase) {
    state = ProgressState(
      current: current,
      total: total,
      phase: phase,
      isLoading: true,
    );
  }

  void stopLoading() {
    state = const ProgressState();
  }
}

/// EPG progress state provider
final epgProgressProvider = NotifierProvider<EpgProgressNotifier, ProgressState>(
  EpgProgressNotifier.new,
);

/// EPG loading state notifier - migrated to Riverpod 3.x
class EpgLoadingNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setLoading(bool loading) {
    state = loading;
  }
}

/// EPG loading state
final epgLoadingProvider = NotifierProvider<EpgLoadingNotifier, bool>(
  EpgLoadingNotifier.new,
);

/// When the guide of the active playlist was last downloaded, or null if never.
final epgLastUpdateProvider = Provider<DateTime?>(
  (ref) => ref.watch(activePlaylistProvider.select((p) => p?.epgUpdatedAt)),
);

/// EPG refresh interval notifier - persists to database
class EpgRefreshIntervalNotifier extends Notifier<int> {
  late Future<void> _loading;

  @override
  int build() {
    _loading = _loadFromDatabase();
    return 6; // default 6 hours until DB value loads
  }

  /// The user's setting. [state] is only the default until it has been read,
  /// so anything that acts on it at startup has to wait for this.
  Future<int> get saved async {
    await _loading;
    return state;
  }

  Future<void> _loadFromDatabase() async {
    try {
      final db = DatabaseService.instance;
      final settings = await (db.select(db.appSettingsTable)..limit(1)).getSingle();
      if (state != settings.epgRefreshHours) {
        state = settings.epgRefreshHours;
      }
    } catch (e) {
      AppLogger.warning('Could not load EPG refresh interval from database: $e');
    }
  }

  void setInterval(int hours) {
    state = hours;
    _persistToDatabase(hours);
  }

  Future<void> _persistToDatabase(int hours) async {
    try {
      final db = DatabaseService.instance;
      await (db.update(db.appSettingsTable)..where((t) => t.id.equals(1)))
          .write(AppSettingsTableCompanion(epgRefreshHours: Value(hours)));
    } catch (e) {
      AppLogger.warning('Could not save EPG refresh interval to database: $e');
    }
  }
}

/// EPG auto-refresh interval in hours (default 6)
final epgRefreshIntervalProvider = NotifierProvider<EpgRefreshIntervalNotifier, int>(
  EpgRefreshIntervalNotifier.new,
);

/// Current program for a channel
final currentProgramProvider = FutureProvider.family<EpgProgram?, String>(
  (ref, channelId) async {
    final repo = ref.watch(epgRepositoryProvider);
    return repo.getCurrentProgram(channelId);
  },
);

/// Programs for a channel (next 24 hours)
final channelProgramsProvider = FutureProvider.family<List<EpgProgram>, String>(
  (ref, channelId) async {
    final repo = ref.watch(epgRepositoryProvider);
    return repo.getProgramsForChannel(channelId);
  },
);

/// EPG manager for fetching and refreshing
final epgManagerProvider = Provider<EpgManager>((ref) {
  final manager = EpgManager(ref);
  ref.onDispose(() => manager.stopAutoRefresh());
  return manager;
});

/// Which guide: that of a playlist, at the address it had at the time.
typedef _Guide = ({int playlistId, String url});

class EpgManager {
  EpgManager(this._ref);

  /// How often to look whether a refresh is due. Much shorter than any refresh
  /// interval, so that a refresh is late by minutes and not by hours.
  static const _checkEvery = Duration(minutes: 15);

  /// How long to leave a provider alone after a failed download.
  static const _retryAfter = Duration(hours: 1);

  final Ref _ref;
  Timer? _autoRefreshTimer;
  ProviderSubscription<Object?>? _playlistSubscription;

  /// The guide being downloaded, and the one that failed last.
  ({_Guide guide, Future<void> done})? _running;
  ({_Guide guide, DateTime at, bool isBroken})? _lastFailure;

  // Bumped by every start and stop, see [startAutoRefresh].
  int _run = 0;

  /// The active playlist as it is stored right now. [activePlaylistProvider]
  /// follows a moment later, and a guide that was just saved would look like one
  /// that is still missing.
  Future<Playlist?> _activePlaylist() {
    final db = DatabaseService.instance;
    return (db.select(db.playlists)
          ..where((t) => t.isActive)
          ..limit(1))
        .getSingleOrNull();
  }

  /// The guide of [playlist], or null if it has none.
  static _Guide? _guideOf(Playlist? playlist) {
    final url = playlist?.epgUrl ?? '';
    return playlist == null || url.isEmpty
        ? null
        : (playlistId: playlist.id, url: url);
  }

  /// Fetch the guide of the active playlist. Joins a download of the same guide
  /// that is already under way, and waits for any other one to end.
  Future<void> fetchEpg() async {
    while (true) {
      final guide = _guideOf(await _activePlaylist());
      if (guide == null) {
        AppLogger.warning('No EPG URL configured');
        return;
      }
      final running = _running;
      if (running == null) {
        final done = _fetchEpg(guide).whenComplete(() {
          _running = null;
          // Something may have become due while this was running.
          if (_autoRefreshTimer != null) scheduleMicrotask(_refreshIfDue);
        });
        _running = (guide: guide, done: done);
        return done;
      }
      if (running.guide == guide) return running.done;
      await running.done.catchError((_) {});
    }
  }

  Future<void> _fetchEpg(_Guide guide) async {
    _ref.read(epgLoadingProvider.notifier).setLoading(true);
    _ref.read(epgProgressProvider.notifier).startLoading('Downloading EPG...');

    try {
      final repo = _ref.read(epgRepositoryProvider);
      final result = await repo.fetchAndStoreEpg(
        guide.url,
        onProgress: (current, total, phase) {
          _ref.read(epgProgressProvider.notifier).updateProgress(current, total, phase);
        },
      );

      // Only up to date if the playlist still wants this guide, and has not got
      // channels since that it was not searched for.
      final isComplete =
          result.epgIds.containsAll(await repo.getListedEpgIds());
      if (isComplete) {
        final db = DatabaseService.instance;
        await (db.update(db.playlists)
              ..where((t) =>
                  t.id.equals(guide.playlistId) & t.epgUrl.equals(guide.url)))
            .write(PlaylistsCompanion(epgUpdatedAt: Value(DateTime.now())));
      }
      _ref.invalidate(epgGridDataProvider);
      _lastFailure = null;
      AppLogger.info('EPG updated: ${result.programs} programs');
    } catch (e) {
      _lastFailure = (
        guide: guide,
        at: DateTime.now(),
        isBroken: e is EpgParseException,
      );
      AppLogger.error('Failed to fetch EPG: $e');
      rethrow;
    } finally {
      _ref.read(epgLoadingProvider.notifier).setLoading(false);
      _ref.read(epgProgressProvider.notifier).stopLoading();
    }
  }

  /// Keep the guide fresh at the interval the user has chosen. Call again after
  /// the interval has changed.
  Future<void> startAutoRefresh() async {
    stopAutoRefresh();
    final run = _run;

    final intervalHours =
        await _ref.read(epgRefreshIntervalProvider.notifier).saved;
    if (run != _run) return; // stopped or restarted in the meantime

    if (intervalHours <= 0) {
      AppLogger.info('EPG auto-refresh disabled');
      return;
    }
    AppLogger.info('EPG auto-refresh started: every $intervalHours hours');

    _autoRefreshTimer = Timer.periodic(_checkEvery, (_) => _refreshIfDue());

    // Also check right away, and whenever another playlist becomes active, gets
    // its channels, or needs another guide.
    _playlistSubscription = _ref.listen(
      activePlaylistProvider.select((p) =>
          (p?.id, p?.epgUrl, p?.channelCount == 0, p?.epgUpdatedAt == null)),
      (_, _) => _refreshIfDue(),
      fireImmediately: true,
    );
  }

  /// Stop auto-refresh timer
  void stopAutoRefresh() {
    _run++;
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _playlistSubscription?.close();
    _playlistSubscription = null;
  }

  Future<void> _refreshIfDue() async {
    final playlist = await _activePlaylist();
    final guide = _guideOf(playlist);
    if (playlist == null || guide == null || _autoRefreshTimer == null) return;
    // Without channels there is nothing to look for in it yet.
    if (playlist.channelCount == 0) return;
    if (_running != null) return; // checks again when it is done

    final now = DateTime.now();
    final interval = Duration(hours: _ref.read(epgRefreshIntervalProvider));

    final failure = _lastFailure;
    if (failure != null && failure.guide == guide) {
      final wait = failure.isBroken ? interval : _retryAfter;
      if (now.difference(failure.at) < wait) return;
    }

    final updatedAt = playlist.epgUpdatedAt;
    if (updatedAt != null && now.difference(updatedAt) < interval) return;

    AppLogger.info('EPG auto-refresh: last update ${updatedAt ?? 'never'}');
    try {
      await fetchEpg();
    } catch (e) {
      AppLogger.error('EPG auto-refresh failed: $e');
    }
  }
}

/// EPG programs for time range (for EPG grid view)
final epgGridDataProvider = FutureProvider.family<
    Map<String, List<EpgProgram>>, ({DateTime from, DateTime to})>(
  (ref, range) async {
    final repo = ref.watch(epgRepositoryProvider);
    return repo.getProgramsForTimeRange(range.from, range.to);
  },
);
