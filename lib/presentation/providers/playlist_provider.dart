import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/database_service.dart';
import '../../data/datasources/local/drift/app_database.dart';
import '../../data/datasources/remote/m3u_parser.dart';
import '../../data/datasources/remote/xtream_api_client.dart';
import '../../data/repositories/channel_repository.dart';
import '../../core/errors/exceptions.dart';
import '../../core/errors/playlist_problem.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/secure_storage.dart';
import 'epg_provider.dart' show ProgressState;
import 'playlist_problem_provider.dart';

/// Progress callback for tracking import progress
/// [current] is the number of items processed so far
/// [total] is the total number of items to process
/// [phase] describes what phase we're in
typedef PlaylistProgressCallback = void Function(int current, int total, String phase);

/// Playlist progress state notifier
class PlaylistProgressNotifier extends Notifier<ProgressState> {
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

/// Playlist progress state provider
final playlistProgressProvider = NotifierProvider<PlaylistProgressNotifier, ProgressState>(
  PlaylistProgressNotifier.new,
);

/// All playlists provider
final playlistsProvider = StreamProvider<List<Playlist>>((ref) {
  final db = DatabaseService.instance;
  return db.select(db.playlists).watch();
});

/// Active playlist provider
final activePlaylistProvider = Provider<Playlist?>((ref) {
  final playlists = ref.watch(playlistsProvider);
  return playlists.whenOrNull(
    data: (list) => list.where((p) => p.isActive).firstOrNull,
  );
});

/// Whether the active playlist could not be loaded the last time.
final isActivePlaylistFailedProvider = Provider<bool>((ref) {
  final id =
      ref.watch(activePlaylistProvider.select((playlist) => playlist?.id));
  return id != null &&
      ref.watch(playlistProblemsProvider
          .select((problems) => problems.containsKey(id)));
});

/// Playlist management provider
final playlistManagerProvider = Provider<PlaylistManager>((ref) {
  return PlaylistManager(ref);
});

/// "Refresh playlists on launch" toggle — persists to AppSettings.
class RefreshPlaylistsOnLaunchNotifier extends Notifier<bool> {
  late Future<void> _loading;

  @override
  bool build() {
    _loading = _loadFromDatabase();
    return true; // default ON until DB value loads
  }

  /// The user's setting. [state] is only the default until it has been read,
  /// so anything that acts on it at startup has to wait for this.
  Future<bool> get saved async {
    await _loading;
    return state;
  }

  Future<void> _loadFromDatabase() async {
    try {
      final db = DatabaseService.instance;
      final settings = await (db.select(db.appSettingsTable)..limit(1)).getSingle();
      if (state != settings.refreshPlaylistsOnLaunch) {
        state = settings.refreshPlaylistsOnLaunch;
      }
    } catch (e) {
      AppLogger.warning(
        'Could not load refreshPlaylistsOnLaunch from database: $e',
      );
    }
  }

  void setEnabled(bool enabled) {
    state = enabled;
    _persistToDatabase(enabled);
  }

  Future<void> _persistToDatabase(bool enabled) async {
    try {
      final db = DatabaseService.instance;
      await (db.update(db.appSettingsTable)..where((t) => t.id.equals(1)))
          .write(AppSettingsTableCompanion(
        refreshPlaylistsOnLaunch: Value(enabled),
      ));
    } catch (e) {
      AppLogger.warning(
        'Could not save refreshPlaylistsOnLaunch to database: $e',
      );
    }
  }
}

/// "Refresh playlists on launch" setting (default true).
final refreshPlaylistsOnLaunchProvider =
    NotifierProvider<RefreshPlaylistsOnLaunchNotifier, bool>(
  RefreshPlaylistsOnLaunchNotifier.new,
);

/// Playlist refresh TTL in hours (default 24) — backed by AppSettings.
class PlaylistRefreshHoursNotifier extends Notifier<int> {
  late Future<void> _loading;

  @override
  int build() {
    _loading = _loadFromDatabase();
    return 24; // default until DB value loads
  }

  /// The user's setting, see [RefreshPlaylistsOnLaunchNotifier.saved].
  Future<int> get saved async {
    await _loading;
    return state;
  }

  Future<void> _loadFromDatabase() async {
    try {
      final db = DatabaseService.instance;
      final settings = await (db.select(db.appSettingsTable)..limit(1)).getSingle();
      if (state != settings.playlistRefreshHours) {
        state = settings.playlistRefreshHours;
      }
    } catch (e) {
      AppLogger.warning(
        'Could not load playlistRefreshHours from database: $e',
      );
    }
  }
}

/// Playlist refresh TTL in hours (read from AppSettings, default 24).
final playlistRefreshHoursProvider =
    NotifierProvider<PlaylistRefreshHoursNotifier, int>(
  PlaylistRefreshHoursNotifier.new,
);

class PlaylistManager {
  final Ref _ref;
  final M3uParser _parser = M3uParser();

  /// The refreshes that are running, by playlist. Those who wait for one do not
  /// have to any more once it is outdated.
  final _refreshes = <int, ({Future<void> done, Completer<void> outdated})>{};

  PlaylistManager(this._ref);

  AppDatabase get _db => DatabaseService.instance;

  static List<ProviderChannel> _fromM3u(M3uParseResult result) => [
        for (final c in result.channels)
          (
            name: c.name,
            streamUrl: c.streamUrl,
            logoUrl: c.logoUrl,
            epgId: c.epgId,
            group: c.group,
            channelNumber: c.channelNumber,
          ),
      ];

  /// Log in and list the live channels of an Xtream server.
  Future<List<ProviderChannel>> _loadXtreamChannels(
    XtreamApiClient client,
    PlaylistProgressCallback? onProgress,
  ) async {
    await client.authenticate();

    onProgress?.call(10, 100, 'Loading categories...');
    _updateProgress(10, 100, 'Loading categories...');
    final categories = await client.getLiveCategories();
    final categoryMap = {for (var c in categories) c.id: c.name};

    onProgress?.call(20, 100, 'Loading channels...');
    _updateProgress(20, 100, 'Loading channels...');
    return [
      for (final c in await client.getLiveStreams())
        (
          name: c.name,
          streamUrl: client.getLiveStreamUrl(c.id),
          logoUrl: c.streamIcon.isNotEmpty ? c.streamIcon : null,
          epgId: c.epgChannelId.isNotEmpty ? c.epgChannelId : null,
          group: categoryMap[c.categoryId],
          channelNumber: c.channelNumber,
        ),
    ];
  }

  Future<bool> _storeChannels(
    int playlistId,
    List<ProviderChannel> channels,
    PlaylistProgressCallback? onProgress,
  ) {
    return ChannelRepository(_db).syncChannels(
      playlistId,
      channels,
      onProgress: (processed) {
        onProgress?.call(processed, channels.length, 'Updating channels...');
        _updateProgress(processed, channels.length, 'Updating channels...');
      },
    );
  }

  /// A provider that answers with nothing has a problem (an expired account, a
  /// broken export). Taking that literally would delete the whole playlist.
  static void _rejectEmpty(List<ProviderChannel> channels) {
    if (channels.isEmpty) {
      throw const EmptyPlaylistException(
        'The provider returned no channels. Your existing channels were kept.',
      );
    }
  }

  void _updateProgress(int current, int total, String phase) {
    _ref.read(playlistProgressProvider.notifier).updateProgress(current, total, phase);
  }

  /// Add a new M3U playlist with optional progress callback
  Future<Playlist> addM3uPlaylist({
    required String name,
    required String url,
    String? epgUrl,
    PlaylistProgressCallback? onProgress,
  }) async {
    _ref.read(playlistProgressProvider.notifier).startLoading('Downloading playlist...');

    try {
      // Parse the playlist
      onProgress?.call(0, 100, 'Downloading playlist...');
      _updateProgress(0, 100, 'Downloading playlist...');
      AppLogger.info('Parsing playlist: $name');
      final result = await _parser.parseFromUrl(url);

      final channels = _fromM3u(result);
      final total = channels.length;
      if (total == 0) {
        throw const EmptyPlaylistException('No channels found in this playlist');
      }

      onProgress?.call(0, total, 'Preparing database...');
      _updateProgress(0, total, 'Preparing database...');

      // Wrap playlist + channel inserts in a transaction for atomicity
      late final int playlistId;
      await _db.transaction(() async {
        // Check if this is the first playlist
        final existingCount = await _db.playlists.count().getSingle();
        final isActive = existingCount == 0;

        // Save playlist
        playlistId = await _db.into(_db.playlists).insert(
          PlaylistsCompanion.insert(
            name: name,
            url: url,
            type: PlaylistType.m3u,
            createdAt: DateTime.now(),
            epgUrl: Value(epgUrl ?? result.epgUrl),
            isActive: Value(isActive),
            channelCount: Value(total),
            lastRefresh: Value(DateTime.now()),
          ),
        );

        await _storeChannels(playlistId, channels, onProgress);
      });

      final playlist = await (_db.select(_db.playlists)..where((t) => t.id.equals(playlistId))).getSingle();
      AppLogger.info('Added playlist with $total channels');
      return playlist;
    } finally {
      _ref.read(playlistProgressProvider.notifier).stopLoading();
    }
  }

  /// Add a new Xtream Codes playlist
  Future<Playlist> addXtreamPlaylist({
    required String name,
    required String serverUrl,
    required String username,
    required String password,
    PlaylistProgressCallback? onProgress,
  }) async {
    _ref.read(playlistProgressProvider.notifier).startLoading('Connecting to server...');
    onProgress?.call(0, 100, 'Connecting to server...');
    _updateProgress(0, 100, 'Connecting to server...');

    final client = XtreamApiClient(
      serverUrl: serverUrl,
      username: username,
      password: password,
    );

    try {
    // Authenticate
    AppLogger.info('Authenticating with Xtream server: $serverUrl');
    final channels = await _loadXtreamChannels(client, onProgress);
    final total = channels.length;

    if (total == 0) {
      throw const EmptyPlaylistException('No channels found on this server');
    }

    onProgress?.call(0, total, 'Preparing database...');
    _updateProgress(0, total, 'Preparing database...');

    // Wrap playlist + channel inserts in a transaction for atomicity
    late final int playlistId;
    await _db.transaction(() async {
      // Check if this is the first playlist
      final existingCount = await _db.playlists.count().getSingle();
      final isActive = existingCount == 0;

      // Save playlist (credentials stored securely, not in database)
      playlistId = await _db.into(_db.playlists).insert(
        PlaylistsCompanion.insert(
          name: name,
          url: serverUrl,
          type: PlaylistType.xtream,
          createdAt: DateTime.now(),
          isActive: Value(isActive),
          channelCount: Value(total),
          lastRefresh: Value(DateTime.now()),
        ),
      );

      await _storeChannels(playlistId, channels, onProgress);
    });

    // Store credentials in encrypted secure storage (outside transaction, separate storage)
    await SecureStorage.storeCredentials(playlistId, username, password);

    final playlist = await (_db.select(_db.playlists)..where((t) => t.id.equals(playlistId))).getSingle();
    AppLogger.info('Added Xtream playlist with $total channels');
    return playlist;
    } finally {
      _ref.read(playlistProgressProvider.notifier).stopLoading();
      client.close();
    }
  }

  /// Update playlist metadata
  Future<void> updatePlaylist({
    required int playlistId,
    String? name,
    String? url,
    String? epgUrl,
  }) async {
    final playlist = await (_db.select(_db.playlists)
          ..where((t) => t.id.equals(playlistId)))
        .getSingleOrNull();
    final isNewGuide = epgUrl != null && epgUrl != playlist?.epgUrl;
    // A refresh that is still running asks the old address.
    final isNewAddress = url != null && url != playlist?.url;
    final outdated = isNewAddress ? _refreshes.remove(playlistId) : null;

    final updates = PlaylistsCompanion(
      name: name != null ? Value(name) : const Value.absent(),
      url: url != null ? Value(url) : const Value.absent(),
      epgUrl: epgUrl != null ? Value(epgUrl) : const Value.absent(),
      // The time belongs to the old guide.
      epgUpdatedAt: isNewGuide ? const Value(null) : const Value.absent(),
    );

    await (_db.update(_db.playlists)..where((t) => t.id.equals(playlistId)))
        .write(updates);
    if (isNewAddress) {
      _ref.read(playlistProblemsProvider.notifier).clear(playlistId);
      if (outdated != null) {
        outdated.outdated.completeError(_changed);
        // Others wait for the end of any download before they start their own.
        _ref.read(playlistProgressProvider.notifier).stopLoading();
      }
    }

    AppLogger.info('Updated playlist: $playlistId');
  }

  /// Set active playlist
  Future<void> setActivePlaylist(int playlistId) async {
    await _db.transaction(() async {
      // Deactivate all playlists
      await _db.update(_db.playlists).write(const PlaylistsCompanion(isActive: Value(false)));

      // Activate selected playlist
      await (_db.update(_db.playlists)..where((t) => t.id.equals(playlistId)))
          .write(const PlaylistsCompanion(isActive: Value(true)));
    });
    showProblem(playlistId);
  }

  /// Delete a playlist and all its related data (channels, favorites, recordings)
  /// If it was the active one, the newest of the others takes its place: without
  /// any, the app would show nothing at all.
  Future<void> deletePlaylist(int playlistId) async {
    await _db.transaction(() async {
      // Children first: they reference the channels
      await (_db.delete(_db.favorites)
            ..where((t) => t.playlistId.equals(playlistId)))
          .go();
      final channelIds = _db.selectOnly(_db.channels)
        ..addColumns([_db.channels.id])
        ..where(_db.channels.playlistId.equals(playlistId));
      await (_db.delete(_db.recordings)
            ..where((t) => t.channelId.isInQuery(channelIds)))
          .go();

      // Delete channels
      await (_db.delete(_db.channels)..where((t) => t.playlistId.equals(playlistId))).go();

      // Delete playlist
      await (_db.delete(_db.playlists)..where((t) => t.id.equals(playlistId))).go();

      final others = await (_db.select(_db.playlists)
            ..orderBy([(t) => OrderingTerm.desc(t.id)]))
          .get();
      if (others.isNotEmpty && !others.any((other) => other.isActive)) {
        await (_db.update(_db.playlists)
              ..where((t) => t.id.equals(others.first.id)))
            .write(const PlaylistsCompanion(isActive: Value(true)));
      }
    });

    _ref.read(playlistProblemsProvider.notifier).clear(playlistId);

    // Clean up any stored credentials (outside transaction, separate storage)
    await SecureStorage.deleteCredentials(playlistId);

    AppLogger.info('Deleted playlist: $playlistId');
  }

  /// Refresh every playlist whose [lastRefresh] is older than [ttlHours].
  ///
  /// Refreshes are run sequentially (not in parallel) to avoid hammering the
  /// network or overlapping Drift writes. Per-playlist failures are logged
  /// and swallowed so one bad playlist doesn't abort the rest.
  Future<void> refreshAllPlaylistsIfStale(int ttlHours) async {
    if (ttlHours <= 0) {
      AppLogger.info('Playlist refresh-on-launch: TTL <= 0, skipping');
      return;
    }

    final playlists = await _db.select(_db.playlists).get();
    if (playlists.isEmpty) {
      AppLogger.info('Playlist refresh-on-launch: no playlists in database');
      return;
    }

    final now = DateTime.now();
    int refreshed = 0;
    int skipped = 0;

    for (final playlist in playlists) {
      final lastRefresh = playlist.lastRefresh ?? DateTime.fromMillisecondsSinceEpoch(0);
      final hoursSince = now.difference(lastRefresh).inHours;
      if (hoursSince < ttlHours) {
        skipped++;
        AppLogger.info(
          'Playlist refresh-on-launch: "${playlist.name}" is fresh '
          '($hoursSince h < $ttlHours h), skipping',
        );
        continue;
      }

      AppLogger.info(
        'Playlist refresh-on-launch: refreshing "${playlist.name}" '
        '($hoursSince h since last refresh)',
      );
      try {
        await refreshPlaylist(playlist.id);
        refreshed++;
      } catch (e) {
        AppLogger.warning(
          'Playlist refresh-on-launch: failed to refresh "${playlist.name}": $e',
        );
      }
    }

    AppLogger.info(
      'Playlist refresh-on-launch: complete '
      '($refreshed refreshed, $skipped skipped, ${playlists.length} total)',
    );
  }

  /// Refresh playlist from source with optional progress callback. Joins a
  /// refresh of the same playlist that is already running.
  Future<void> refreshPlaylist(
    int playlistId, {
    PlaylistProgressCallback? onProgress,
  }) {
    if (_refreshes[playlistId] case final running?) return running.done;

    final outdated = Completer<void>();
    // Not any more after the user has changed the address.
    bool isCurrent() => _refreshes[playlistId]?.outdated == outdated;
    final refresh = _refreshAndNote(playlistId, onProgress, isCurrent)
        .whenComplete(() {
      if (isCurrent()) _refreshes.remove(playlistId);
    });
    final done = Future.any([refresh, outdated.future]);
    _refreshes[playlistId] = (done: done, outdated: outdated);
    return done;
  }

  /// Refresh a playlist because the user asks for it. If that fails, they are
  /// told so, even if they were before. Returns whether it worked.
  Future<bool> refreshPlaylistNow(int playlistId) async {
    try {
      await refreshPlaylist(playlistId);
      return true;
    } catch (e) {
      AppLogger.warning('Could not refresh the playlist: $e');
      showProblem(playlistId);
      return false;
    }
  }

  /// Tell the user what is wrong with a playlist that they have asked for.
  /// Nothing happens if there is nothing wrong.
  void showProblem(int playlistId) {
    if (!_ref.mounted) return;
    if (_ref.read(playlistProblemsProvider)[playlistId] case final problem?) {
      _ref
          .read(playlistNoticeProvider.notifier)
          .show(PlaylistNotice(playlistId, problem, isAsked: true));
    }
  }

  /// Refreshes, and remembers whether that worked.
  Future<void> _refreshAndNote(
    int playlistId,
    PlaylistProgressCallback? onProgress,
    bool Function() isCurrent,
  ) async {
    try {
      await _refresh(playlistId, onProgress);
      if (_ref.mounted && isCurrent()) {
        _ref.read(playlistProblemsProvider.notifier).clear(playlistId);
      }
    } catch (e) {
      if (_ref.mounted && isCurrent()) {
        await _noteProblem(playlistId, PlaylistProblem.of(e), isCurrent);
      }
      rethrow;
    }
  }

  /// The user hears of a problem once, and only with the playlist they use: the
  /// refresh at launch also tries the others.
  Future<void> _noteProblem(
    int playlistId,
    PlaylistProblem problem,
    bool Function() isCurrent,
  ) async {
    final stored = await (_db.select(_db.playlists)
          ..where((t) => t.id.equals(playlistId)))
        .getSingleOrNull();
    if (stored == null || !_ref.mounted || !isCurrent()) return;

    final isKnown = _ref.read(playlistProblemsProvider)[playlistId] == problem;
    _ref.read(playlistProblemsProvider.notifier).set(playlistId, problem);
    if (stored.isActive && !isKnown) {
      _ref
          .read(playlistNoticeProvider.notifier)
          .show(PlaylistNotice(playlistId, problem, isAsked: false));
    }
  }

  /// Give up a refresh of [playlist] that was started before the user changed
  /// the address. Its channels are not those of the playlist any more.
  Future<void> _rejectOutdated(Playlist playlist) async {
    final stored = await (_db.select(_db.playlists)
          ..where((t) => t.id.equals(playlist.id)))
        .getSingleOrNull();
    if (stored?.url != playlist.url) throw _changed;
  }

  static const _changed = PlaylistParseException(
      'The playlist was changed while it was being refreshed');

  Future<void> _refresh(
    int playlistId,
    PlaylistProgressCallback? onProgress,
  ) async {
    final playlist = await (_db.select(_db.playlists)..where((t) => t.id.equals(playlistId))).getSingleOrNull();
    if (playlist == null) return;

    if (playlist.type == PlaylistType.xtream) {
      await _refreshXtreamPlaylist(playlist, onProgress: onProgress);
    } else {
      await _refreshM3uPlaylist(playlist, onProgress: onProgress);
    }
  }

  Future<void> _refreshM3uPlaylist(
    Playlist playlist, {
    PlaylistProgressCallback? onProgress,
  }) async {
    _ref.read(playlistProgressProvider.notifier).startLoading('Downloading playlist...');

    try {
      // Re-parse the playlist
      onProgress?.call(0, 100, 'Downloading playlist...');
      _updateProgress(0, 100, 'Downloading playlist...');
      final result = await _parser.parseFromUrl(playlist.url);

      final channels = _fromM3u(result);
      final total = channels.length;
      _rejectEmpty(channels);

      await _db.transaction(() async {
        await _rejectOutdated(playlist);
        final needsGuide = await _storeChannels(playlist.id, channels, onProgress);
        await (_db.update(_db.playlists)..where((t) => t.id.equals(playlist.id)))
            .write(PlaylistsCompanion(
          channelCount: Value(total),
          lastRefresh: Value(DateTime.now()),
          // The guide holds only what the channels asked for at the time.
          epgUpdatedAt: needsGuide ? const Value(null) : const Value.absent(),
          epgUrl: result.epgUrl != null && playlist.epgUrl == null ? Value(result.epgUrl) : const Value.absent(),
        ),);
      });

      AppLogger.info('Refreshed M3U playlist with $total channels');
    } finally {
      _ref.read(playlistProgressProvider.notifier).stopLoading();
    }
  }

  Future<void> _refreshXtreamPlaylist(
    Playlist playlist, {
    PlaylistProgressCallback? onProgress,
  }) async {
    _ref.read(playlistProgressProvider.notifier).startLoading('Connecting to server...');
    onProgress?.call(0, 100, 'Connecting to server...');
    _updateProgress(0, 100, 'Connecting to server...');

    // Read credentials exclusively from secure storage
    final (username, password) =
        await SecureStorage.getCredentials(playlist.id);

    if (username == null || username.isEmpty || password == null) {
      _ref.read(playlistProgressProvider.notifier).stopLoading();
      throw MissingLoginException(
        'Xtream playlist credentials not found in secure storage. '
        'Please re-enter your credentials for "${playlist.name}".',
      );
    }

    final client = XtreamApiClient(
      serverUrl: playlist.url,
      username: username,
      password: password,
    );

    try {
    final channels = await _loadXtreamChannels(client, onProgress);
    final total = channels.length;
    _rejectEmpty(channels);

    await _db.transaction(() async {
      await _rejectOutdated(playlist);
      final needsGuide = await _storeChannels(playlist.id, channels, onProgress);
      await (_db.update(_db.playlists)..where((t) => t.id.equals(playlist.id)))
          .write(PlaylistsCompanion(
        channelCount: Value(total),
        lastRefresh: Value(DateTime.now()),
        epgUpdatedAt: needsGuide ? const Value(null) : const Value.absent(),
      ),);
    });

    AppLogger.info('Refreshed Xtream playlist with $total channels');
    } finally {
      _ref.read(playlistProgressProvider.notifier).stopLoading();
      client.close();
    }
  }
}
