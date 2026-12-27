import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/themes/app_theme.dart';
import 'core/themes/motion.dart';
import 'core/utils/logger.dart';
import 'l10n/app_localizations.dart';
import 'presentation/providers/cast_provider.dart';
import 'presentation/providers/channel_panel_provider.dart';
import 'presentation/providers/channel_provider.dart';
import 'presentation/providers/theme_provider.dart';
import 'presentation/providers/epg_provider.dart';
import 'presentation/providers/event_list_updater.dart';
import 'presentation/providers/multiview_provider.dart';
import 'presentation/providers/player_provider.dart';
import 'presentation/providers/connectivity_provider.dart';
import 'presentation/providers/playlist_provider.dart';
import 'presentation/providers/today_provider.dart';
import 'presentation/screens/home/home_screen.dart';
import 'presentation/screens/home/home_shared.dart';
import 'presentation/screens/home/mobile_home_screen.dart';
import 'presentation/widgets/playlist_notices.dart';

class FlowTVApp extends ConsumerStatefulWidget {
  const FlowTVApp({super.key});

  @override
  ConsumerState<FlowTVApp> createState() => _FlowTVAppState();
}

class _FlowTVAppState extends ConsumerState<FlowTVApp>
    with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _wasPlayingBeforePause = false;

  // Kept here because ref cannot be used in dispose.
  late final EpgManager _epgManager;
  late final EventListUpdater _eventListUpdater;

  @override
  void initState() {
    super.initState();
    _epgManager = ref.read(epgManagerProvider);
    _eventListUpdater = ref.read(eventListUpdaterProvider)..start();
    WidgetsBinding.instance.addObserver(this);
    // Override Flutter's default red error screen with a user-friendly one
    ErrorWidget.builder = (FlutterErrorDetails details) {
      return Material(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Colors.orange, size: 48),
                const SizedBox(height: 16),
                const Text(
                  'Something went wrong',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  details.exceptionAsString(),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      );
    };
    // Start EPG auto-refresh after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _epgManager.startAutoRefresh();
      _autoRefreshEmptyPlaylists();
      _autoRefreshPlaylistsOnLaunch();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Stop EPG auto-refresh when app closes
    _epgManager.stopAutoRefresh();
    _eventListUpdater.stop();
    super.dispose();
  }

  /// Refresh all playlists whose lastRefresh is older than the configured
  /// TTL (AppSettings.playlistRefreshHours, default 24h) on cold start.
  /// Skipped when offline or when the user has disabled the toggle.
  Future<void> _autoRefreshPlaylistsOnLaunch() async {
    // Match the existing 2s settle delay for the playlists stream / DB warmup.
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;

    final enabled =
        await ref.read(refreshPlaylistsOnLaunchProvider.notifier).saved;
    if (!mounted) return;
    if (!enabled) {
      AppLogger.info('Refresh-on-launch disabled in settings — skipping');
      return;
    }

    // Skip when offline. Treat loading/error states as "don't refresh" to
    // avoid hammering on a flaky network at startup.
    final connectivity = ref.read(connectivityProvider);
    final online = connectivity.maybeWhen(data: (c) => c, orElse: () => false);
    if (!online) {
      AppLogger.info('Offline at launch — skipping playlist refresh');
      return;
    }

    final ttlHours = await ref.read(playlistRefreshHoursProvider.notifier).saved;
    if (!mounted) return;
    try {
      await ref
          .read(playlistManagerProvider)
          .refreshAllPlaylistsIfStale(ttlHours);
    } catch (e) {
      AppLogger.error('Refresh-on-launch failed: $e');
    }
    // Names of games are out of date long before the list is.
    if (mounted) await _eventListUpdater.updateIfStale();
  }

  /// Auto-refresh any active playlist that has 0 channels.
  /// This handles the case where a playlist was injected into the DB
  /// (e.g. by a deploy script) without channel data.
  Future<void> _autoRefreshEmptyPlaylists() async {
    // Wait briefly for the playlists stream to emit its first value
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;

    final playlist = ref.read(activePlaylistProvider);
    if (playlist == null || playlist.channelCount > 0) return;

    AppLogger.info('Active playlist "${playlist.name}" has 0 channels — auto-refreshing');
    try {
      await ref.read(playlistManagerProvider).refreshPlaylist(playlist.id);
      AppLogger.info('Auto-refresh complete for "${playlist.name}"');
    } catch (e) {
      AppLogger.error('Auto-refresh failed for "${playlist.name}": $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(nowProvider.notifier).update();
      _eventListUpdater.updateIfStale();
    }

    // Only manage lifecycle on mobile — desktop users expect playback to continue
    if (!Platform.isAndroid && !Platform.isIOS) return;

    final player = ref.read(playerControllerProvider.notifier);
    final playerState = ref.read(playerControllerProvider);

    if (state == AppLifecycleState.paused) {
      if (!_wasPlayingBeforePause) {
        _wasPlayingBeforePause = playerState.isActive;
      }
      if (playerState.isActive) {
        player.pause();
        AppLogger.debug('App backgrounded — paused playback');
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_wasPlayingBeforePause) {
        player.play();
        AppLogger.debug('App resumed — resumed playback');
      }
      _wasPlayingBeforePause = false;
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    AppLogger.warning('Memory pressure received, clearing image cache');
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'FlowTV',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: _buildHomeScreen(),
      builder: (context, child) {
        return Column(
          children: [
            // Offline banner
            const _ConnectivityBanner(),
            // Main content
            Expanded(
              child: PlaylistNotices(
                navigatorKey: _navigatorKey,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHomeScreen() {
    // Desktop platforms always get the sidebar+grid layout.
    if (!Platform.isAndroid && !Platform.isIOS) {
      return const HomeScreen();
    }
    // Android: exiting while a video texture is alive crashes in the engine —
    // ImageReaderSurfaceProducer delivers leftover frames after FlutterJNI
    // detaches (flutter/flutter#188300). Release the native player (and its
    // texture) first, then finish the activity.
    return TouchHome(onExit: _exitAfterPlayerShutdown);
  }

  bool _exiting = false;

  Future<void> _exitAfterPlayerShutdown() async {
    if (_exiting) return;
    _exiting = true;
    try {
      // The TV is fed from this app, and stays connected without it.
      if (ref.read(castControllerProvider).isConnected) {
        await ref
            .read(castControllerProvider.notifier)
            .disconnect()
            .timeout(const Duration(seconds: 4));
      }
    } catch (e) {
      AppLogger.warning('Ending the cast on exit failed: $e');
    }
    try {
      await Future.wait([
        ref.read(playerControllerProvider.notifier).shutdownForExit(),
        // Multi-view may have been closed only a moment ago.
        ref.read(multiViewControllerProvider.notifier).disposeAllPlayers(),
      ]).timeout(const Duration(seconds: 2));
    } catch (e) {
      // Never block exit on cleanup.
      AppLogger.warning('Player shutdown on exit failed: $e');
    }
    await SystemNavigator.pop();
  }
}

/// The home screen of phones and tablets, with their back button.
class TouchHome extends ConsumerStatefulWidget {
  const TouchHome({super.key, required this.onExit});

  /// Called when back is pressed and there is nothing left to close.
  final VoidCallback onExit;

  @override
  ConsumerState<TouchHome> createState() => _TouchHomeState();
}

class _TouchHomeState extends ConsumerState<TouchHome> {
  final _home = GlobalKey<HomeSearch>();

  /// The search and the players are no routes, so back has to undo them here, one
  /// step at a time. Next to the player of a tablet the search comes first:
  /// closing it interrupts nothing. The last step is the one to Today. Returns
  /// whether there was anything to undo.
  bool _goBack() {
    final player = ref.read(playerControllerProvider.notifier);
    if (ref.read(channelPanelOpenProvider)) {
      ref.read(channelPanelOpenProvider.notifier).close();
      return true;
    }
    if (ref.read(playerControllerProvider).isFullscreen) {
      player.setFullscreen(false);
      return true;
    }
    if (_home.currentState?.closeSearch() ?? false) return true;
    if (ref.read(currentChannelProvider) == null) {
      return _home.currentState?.goToToday() ?? false;
    }
    player.stop();
    ref.read(currentChannelProvider.notifier).select(null);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // The shortest side, so phones always stay on the mobile UI (even in
    // landscape) while tablets/foldables get the desktop layout.
    final isPhone = MediaQuery.sizeOf(context).shortestSide < 600;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_goBack()) widget.onExit();
      },
      child: isPhone ? MobileHomeScreen(key: _home) : HomeScreen(key: _home),
    );
  }
}

/// Banner shown when device is offline
class _ConnectivityBanner extends ConsumerWidget {
  const _ConnectivityBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connectivityAsync = ref.watch(connectivityProvider);

    // Treat loading/error as "online" so the banner stays collapsed; only an
    // explicit offline reading shows it.
    final isOffline = connectivityAsync.maybeWhen(
      data: (isConnected) => !isConnected,
      orElse: () => false,
    );

    final l10n = AppLocalizations.of(context);

    // AnimatedSize collapses/expands the row height; the AnimatedSwitcher
    // slides + fades the banner in/out so it appears to drop down from the top
    // and retract smoothly instead of hard-swapping.
    return AnimatedSize(
      duration: MotionTokens.base,
      curve: MotionTokens.standard,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: MotionTokens.base,
        switchInCurve: MotionTokens.standard,
        switchOutCurve: MotionTokens.exit,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SizeTransition(
            sizeFactor: animation,
            axisAlignment: -1,
            child: child,
          ),
        ),
        child: isOffline
            ? Material(
                key: const ValueKey('offline-banner'),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: Colors.orange.shade800,
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        const Icon(Icons.wifi_off,
                            color: Colors.white, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n?.noNetworkConnection ??
                                'No network connection',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : const SizedBox(
                key: ValueKey('offline-banner-hidden'),
                width: double.infinity,
              ),
      ),
    );
  }
}
