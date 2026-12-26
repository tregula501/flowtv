import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/database_service.dart';
import '../../data/repositories/epg_repository.dart';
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
  DateTime? _lastFailure;
  Future<void>? _running;

  // Bumped by every start and stop, see [startAutoRefresh].
  int _run = 0;

  /// Fetch the guide of the active playlist. Joins a download that is already
  /// under way.
  Future<void> fetchEpg() =>
      _running ??= _fetchEpg().whenComplete(() => _running = null);

  Future<void> _fetchEpg() async {
    final playlist = _ref.read(activePlaylistProvider);
    final epgUrl = playlist?.epgUrl ?? '';
    if (playlist == null || epgUrl.isEmpty) {
      AppLogger.warning('No EPG URL configured');
      return;
    }

    _ref.read(epgLoadingProvider.notifier).setLoading(true);
    _ref.read(epgProgressProvider.notifier).startLoading('Downloading EPG...');

    try {
      final repo = _ref.read(epgRepositoryProvider);
      final count = await repo.fetchAndStoreEpg(
        epgUrl,
        onProgress: (current, total, phase) {
          _ref.read(epgProgressProvider.notifier).updateProgress(current, total, phase);
        },
      );

      final db = DatabaseService.instance;
      await (db.update(db.playlists)..where((t) => t.id.equals(playlist.id)))
          .write(PlaylistsCompanion(epgUpdatedAt: Value(DateTime.now())));
      _ref.invalidate(epgGridDataProvider);
      _lastFailure = null;
      AppLogger.info('EPG updated: $count programs');
    } catch (e) {
      _lastFailure = DateTime.now();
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

    // Also check right away, and whenever another playlist becomes active.
    _playlistSubscription = _ref.listen(
      activePlaylistProvider.select((p) => (p?.id, p?.epgUrl)),
      (_, _) {
        _lastFailure = null;
        _refreshIfDue();
      },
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
    final playlist = _ref.read(activePlaylistProvider);
    if (playlist == null || (playlist.epgUrl ?? '').isEmpty) return;
    if (_running != null) return;

    final now = DateTime.now();
    final lastFailure = _lastFailure;
    if (lastFailure != null && now.difference(lastFailure) < _retryAfter) return;

    final updatedAt = playlist.epgUpdatedAt;
    final interval = Duration(hours: _ref.read(epgRefreshIntervalProvider));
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
