import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/extensions/datetime_extensions.dart';
import '../../../core/themes/flow_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_panel_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/epg_provider.dart';
import '../../providers/event_list_updater.dart';
import '../../providers/guide_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/playlist_problem_provider.dart';
import '../../providers/playlist_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../../widgets/add_playlist_dialog.dart';
import '../../widgets/category_sidebar.dart';
import '../../widgets/channel_grid.dart';
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/flow_logo.dart';
import '../../widgets/common/press_shield.dart';
import '../../widgets/common/entrance.dart';
import '../../widgets/today/search_results.dart';
import '../player/fullscreen_player_screen.dart';
import '../player/player_screen.dart';
import 'guide_view.dart';
import 'home_shared.dart';
import 'today_view.dart';

/// The home screen of PCs and tablets: sidebar, what was picked there, player.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with HomeSearch {
  static const double _minPlayerWidth = 360;
  static const double _maxPlayerWidth = 560;

  /// Of the column in the middle. Below the first one the sidebar makes room,
  /// below the second one the player does.
  static const double _comfortableWidth = 440;
  static const double _minWidth = 300;

  /// Has the keyboard whenever nothing else on the page has it. Tab skips it:
  /// there is nothing to see or to press.
  final _pageFocus = FocusNode(debugLabel: 'Home', skipTraversal: true);

  /// Where to look for the first result of a search.
  final _contentFocus = FocusNode(debugLabel: 'Content', skipTraversal: true);

  /// The width the user has given the player, if any.
  double? _chosenPlayerWidth;

  @override
  void dispose() {
    _pageFocus.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  @override
  bool closeSearch() {
    if (!searchFocus.hasFocus && searchController.text.isEmpty) return false;
    clearSearch();
    _pageFocus.requestFocus();
    return true;
  }

  @override
  bool goToToday() {
    if (ref.read(selectedGroupProvider) == todayFilterKey) return false;
    ref.read(selectedGroupProvider.notifier).select(todayFilterKey);
    return true;
  }

  /// To be called when there is no picture on this page any more. Otherwise the
  /// next one, maybe much later, would start in fullscreen.
  void _leaveFullscreen() {
    if (ref.read(playerControllerProvider).isFullscreen) {
      ref.read(playerControllerProvider.notifier).setFullscreen(false);
    }
  }

  /// When a text field gives up the keyboard, it goes to the route above this
  /// page, where no shortcut would work.
  void _onFocusChange(bool hasFocus) {
    if (!hasFocus && (_pageFocus.enclosingScope?.hasPrimaryFocus ?? false)) {
      _pageFocus.requestFocus();
    }
  }

  static final _enterKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  };

  /// Enter in the search field, on a PC.
  void _submitSearch() {
    ref
        .read(channelSearchQueryProvider.notifier)
        .submit(searchController.text);
    _pageFocus.requestFocus();
    // While it is held down it would open the result at once. Then
    // [_onKeyEvent] goes there when it is released.
    if (!HardwareKeyboard.instance.logicalKeysPressed.any(_enterKeys.contains)) {
      _goToFirstResult();
    }
  }

  void _goToFirstResult() {
    if (!ref.read(isSearchingProvider)) return;
    // The results may have to be built first.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final results = _contentFocus.traversalDescendants;
        if (!_pageFocus.hasPrimaryFocus || results.isEmpty) return;
        final list = Scrollable.maybeOf(results.first.context!)?.position;
        if (list != null && list.pixels > 0) {
          // The first one is not even built that far down.
          list.jumpTo(0);
          _goToFirstResult();
          return;
        }
        _contentFocus
          ..requestFocus()
          ..nextFocus();
      })
      ..ensureVisualUpdate();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent &&
        _enterKeys.contains(event.logicalKey) &&
        _pageFocus.hasPrimaryFocus) {
      _goToFirstResult();
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return _press(event.logicalKey)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Returns whether [key] does something here.
  bool _press(LogicalKeyboardKey key) {
    final keyboard = HardwareKeyboard.instance;
    final hasChannel = ref.read(currentChannelProvider) != null;
    final isCasting = ref.read(castControllerProvider).isCasting;
    final player = ref.read(playerControllerProvider.notifier);
    final isFullscreen = ref.read(playerControllerProvider).isFullscreen;
    final channelPanel = ref.read(channelPanelOpenProvider.notifier);

    if (keyboard.isControlPressed && key == LogicalKeyboardKey.keyF) {
      // Behind the fullscreen video there is no field.
      if (searchFocus.parent == null) return false;
      searchFocus.requestFocus();
      searchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: searchController.text.length,
      );
      return true;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (searchFocus.hasFocus) {
        closeSearch();
      } else if (!isFullscreen) {
        return false;
      } else if (ref.read(channelPanelOpenProvider)) {
        channelPanel.close();
      } else {
        player.setFullscreen(false);
      }
      return true;
    }

    // What is typed into the field is not meant for the player, and neither is
    // Ctrl+A.
    if (searchFocus.hasFocus ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        !hasChannel) {
      return false;
    }

    if (key == LogicalKeyboardKey.backspace) {
      final previous = ref.read(previousChannelProvider);
      if (previous == null) return false;
      ref.read(watchControllerProvider).watch(previous);
      return true;
    }

    // These are for the player on this device. While casting, Space would open
    // the channel here as well and take the connection away from the TV.
    if (isCasting) return false;

    switch (key) {
      case LogicalKeyboardKey.keyF:
        player.toggleFullscreen();
      case LogicalKeyboardKey.keyC when isFullscreen:
        if (!ref.read(channelPanelOpenProvider)) {
          ref.read(channelPanelFocusProvider).requestFocus();
        }
        channelPanel.toggle();
      // A button that was reached with Tab wants to be pressed by it.
      case LogicalKeyboardKey.space when !_isOnButton:
        player.playPause();
      case LogicalKeyboardKey.keyA:
        player.cycleAspectRatio();
      case LogicalKeyboardKey.keyM:
        player.toggleMute();
      case LogicalKeyboardKey.keyP:
        player.togglePiPMode();
      default:
        return false;
    }
    return true;
  }

  bool get _isOnButton {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused != null && Actions.maybeFind<ActivateIntent>(focused) != null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final playlists = ref.watch(playlistsProvider);
    final hasChannel =
        ref.watch(currentChannelProvider.select((channel) => channel != null));
    // Only the display mode: the player state changes several times a second.
    final isFullscreen =
        ref.watch(playerControllerProvider.select((s) => s.isFullscreen));
    final isPiPMode =
        ref.watch(playerControllerProvider.select((s) => s.isPiPMode));
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));

    ref.listen(castControllerProvider.select((s) => s.isCasting),
        (_, isCasting) {
      if (isCasting) _leaveFullscreen();
    });
    ref.listen(currentChannelProvider, (_, channel) {
      if (channel == null) _leaveFullscreen();
    });

    // Take the keyboard back from the search field, or Esc would do nothing in
    // fullscreen.
    ref.listen(playerControllerProvider.select((s) => s.isFullscreen), (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pageFocus.requestFocus();
      });
    });

    final Widget page;
    // While casting there is no picture here, and the controls of the fullscreen
    // player would open the channel a second time.
    if (isFullscreen && hasChannel && !isCasting) {
      page = const FullscreenPlayerScreen();
    } else if (isPiPMode && hasChannel) {
      page = const _PiPPlayerView();
    } else {
      page = Scaffold(
        body: SafeArea(
          child: playlists.when(
            loading: () => _buildColumns(hasPlayer: hasChannel),
            error: (_, _) => AppErrorView(
              message: l10n.failedToLoadPlaylists,
              onRetry: () => ref.invalidate(playlistsProvider),
            ),
            data: (playlists) => playlists.isEmpty
                ? _buildEmptyState(context)
                : _buildColumns(hasPlayer: hasChannel),
          ),
        ),
      );
    }

    return Focus(
      focusNode: _pageFocus,
      autofocus: true,
      // Screen readers would take the whole page for one item.
      includeSemantics: false,
      onKeyEvent: _onKeyEvent,
      onFocusChange: _onFocusChange,
      child: page,
    );
  }

  /// The page in up to three columns. The player keeps its place in the tree
  /// whatever happens to the width of the others: the video must not be mounted
  /// again.
  Widget _buildColumns({required bool hasPlayer}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final wantedWidth = hasPlayer
            ? (_chosenPlayerWidth ?? width * 0.32)
                .clamp(_minPlayerWidth, _maxPlayerWidth)
            : 0.0;
        final hasNarrowSidebar =
            width - CategorySidebar.width - wantedWidth < _comfortableWidth;
        final sidebarWidth = hasNarrowSidebar
            ? CategorySidebar.narrowWidth
            : CategorySidebar.width;
        // The window is tiny for a moment on its way to picture-in-picture.
        final playerWidth =
            min(wantedWidth, max(200.0, width - sidebarWidth - _minWidth));

        // Each part is a group for Tab, or it would jump back and forth between
        // them. The player has one of its own.
        return Row(
          children: [
            FocusTraversalGroup(
              child: CategorySidebar(
                isNarrow: hasNarrowSidebar,
                onSelected: clearSearch,
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  FocusTraversalGroup(
                    child: _Header(
                      searchController: searchController,
                      searchFocus: searchFocus,
                      onSearchCleared: clearSearch,
                      onSearchLeft: _pageFocus.requestFocus,
                      onSearchSubmitted: _submitSearch,
                    ),
                  ),
                  Expanded(
                    child: FocusTraversalGroup(
                      child: Focus(
                        focusNode: _contentFocus,
                        includeSemantics: false,
                        child: const _Content(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (hasPlayer)
              SizedBox(
                width: playerWidth,
                child: Stack(
                  children: [
                    const Positioned.fill(child: PlayerScreen()),
                    const Positioned.fill(child: PressShield()),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: _ResizeHandle(
                        width: playerWidth,
                        onResized: (width) =>
                            setState(() => _chosenPlayerWidth = width),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const FlowLogo(size: 88).animatedReveal(context),
          const SizedBox(height: 24),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.welcomeTitle,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                l10n.welcomeSubtitle,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                onPressed: () => _showAddPlaylistDialog(context),
                icon: const Icon(Icons.add),
                label: Text(l10n.addPlaylist),
              ),
            ],
          ).animatedReveal(context, delay: const Duration(milliseconds: 150)),
        ],
      ),
    );
  }

  void _showAddPlaylistDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const AddPlaylistDialog(),
    );
  }
}

/// PiP player view - minimal UI for small window
class _PiPPlayerView extends ConsumerWidget {
  const _PiPPlayerView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final currentChannel = ref.watch(currentChannelProvider);
    final playerNotifier = ref.read(playerControllerProvider.notifier);

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onDoubleTap: () => playerNotifier.setPiPMode(false),
        child: Stack(
          children: [
            // Video player fills entire window
            Positioned.fill(
              child: Video(
                controller: playerNotifier.videoController,
                controls: NoVideoControls,
              ),
            ),
            const Positioned.fill(child: PlayerStatus()),

            // Minimal overlay with exit button
            Positioned(
              top: 4,
              right: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Exit PiP button
                  _PiPIconButton(
                    icon: Icons.close_fullscreen,
                    tooltip: l10n.exitPipDoubleClick,
                    onTap: () => playerNotifier.setPiPMode(false),
                  ),
                ],
              ),
            ),

            // Channel name at bottom
            if (currentChannel != null)
              Positioned(
                left: 4,
                bottom: 4,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    currentChannel.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What was picked in the sidebar, or what the user is searching for.
class _Content extends ConsumerWidget {
  const _Content();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(isSearchingProvider)) return const SearchResults();
    return switch (ref.watch(selectedGroupProvider)) {
      todayFilterKey => const TodayView(),
      guideFilterKey => const GuideView(),
      _ => const ChannelGrid(),
    };
  }
}

/// The title of the page and the search field.
class _Header extends ConsumerWidget {
  const _Header({
    required this.searchController,
    required this.searchFocus,
    required this.onSearchCleared,
    required this.onSearchLeft,
    required this.onSearchSubmitted,
  });

  final TextEditingController searchController;
  final FocusNode searchFocus;
  final VoidCallback onSearchCleared;

  /// Called when the search field should give up the keyboard.
  final VoidCallback onSearchLeft;

  /// Called for Enter where there is a keyboard to go on with.
  final VoidCallback onSearchSubmitted;

  static const double _gap = 16;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: FlowColors.of(context).bar,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        alignment: Alignment.center,
        child: LayoutBuilder(
          builder: (context, constraints) => ListenableBuilder(
            listenable: Listenable.merge([searchController, searchFocus]),
            builder: (context, _) {
              final width = constraints.maxWidth;
              // On an upright tablet, next to the player. The search field takes
              // all of it while it is in use.
              final isTight = width < 440;
              final isInUse =
                  searchFocus.hasFocus || searchController.text.isNotEmpty;
              final hasTitle = !(isTight && isInUse);
              return Row(
                children: [
                  Expanded(
                    child: hasTitle
                        ? _Title(isShort: isTight)
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(width: hasTitle ? _gap : 0),
                  SizedBox(
                    width: hasTitle ? min(420, (width - _gap) / 2) : width,
                    child: _searchField(context, ref),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isTouch = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final height = isTouch ? 44.0 : 40.0;
    return TextField(
      controller: searchController,
      focusNode: searchFocus,
      style: const TextStyle(fontSize: 14),
      textInputAction: TextInputAction.search,
      onChanged: ref.read(channelSearchQueryProvider.notifier).setQuery,
      onEditingComplete: isTouch ? onSearchLeft : onSearchSubmitted,
      onTapOutside: (_) => onSearchLeft(),
      decoration: InputDecoration(
        isDense: true,
        constraints: BoxConstraints(minHeight: height),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        focusedBorder: focusedSearchBorder(context),
        hintText: isTouch
            ? l10n.searchTeamsAndChannels
            : l10n.searchTeamsAndChannelsCtrlF,
        hintMaxLines: 1,
        prefixIcon: const Icon(Icons.search, size: 20),
        prefixIconConstraints: BoxConstraints(minWidth: 42, minHeight: height),
        suffixIconConstraints: BoxConstraints(minHeight: height),
        suffixIcon: searchController.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear),
                iconSize: 20,
                tooltip: l10n.clear,
                style: iconButtonStyle(context, size: height),
                onPressed: onSearchCleared,
              ),
      ),
    );
  }
}

/// What is shown below, with the date or the number of channels or stations.
class _Title extends ConsumerWidget {
  const _Title({required this.isShort});

  /// Leaves out what there is no room for on a narrow page.
  final bool isShort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    if (ref.watch(isSearchingProvider)) {
      return _texts(context, l10n.search, null);
    }

    Widget withButton(Widget texts, Widget button) => Row(
          children: [
            Flexible(child: texts),
            const SizedBox(width: 4),
            button,
          ],
        );

    final group = ref.watch(selectedGroupProvider);
    if (group == todayFilterKey) {
      return withButton(
        _texts(context, l10n.today, _DateLine(isShort: isShort)),
        const _RefreshButton(),
      );
    }
    if (group == guideFilterKey) {
      return withButton(
        _texts(context, l10n.tvGuide, _GuideLine(isShort: isShort)),
        const GuideRefreshButton(),
      );
    }

    final count = ref.watch(
        filteredChannelsProvider.select((channels) => channels.length));
    return _texts(
      context,
      switch (group) {
        null => l10n.allChannels,
        favoritesFilterKey => l10n.favorites,
        _ => group,
      },
      _DetailLine(l10n.channelCount(count)),
    );
  }

  Widget _texts(BuildContext context, String title, Widget? detail) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
        ?detail,
      ],
    );
  }
}

/// "Sat, Dec 26, updated 2h ago", or that this did not work. Follows the clock.
class _DateLine extends ConsumerWidget {
  const _DateLine({required this.isShort});

  final bool isShort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final now = ref.watch(nowProvider);
    final updatedAt = ref.watch(
        activePlaylistProvider.select((playlist) => playlist?.lastRefresh));
    final playlistId =
        ref.watch(activePlaylistProvider.select((playlist) => playlist?.id));
    final isFailed = ref.watch(playlistProblemsProvider
        .select((problems) => problems.containsKey(playlistId)));
    final today = todayLabel(context, now);
    if (isFailed) {
      return _DetailLine(
        '$today, ',
        warning: updatedAt == null || isShort
            ? l10n.listUpdateFailed
            : l10n.listUpdateFailedSince(updatedAt.relativeTime),
      );
    }
    return _DetailLine([
      today,
      if (updatedAt != null && !isShort)
        l10n.listUpdated(updatedAt.relativeTime),
    ].join(', '));
  }
}

/// "56 stations, updated 5h ago"
class _GuideLine extends ConsumerWidget {
  const _GuideLine({required this.isShort});

  final bool isShort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final stations = ref.watch(guideStationsProvider
        .select((stored) => stored.value?.length ?? 0));
    final updatedAt = ref.watch(epgLastUpdateProvider);
    // How long ago that was changes with the time.
    ref.watch(nowProvider);
    // Without stations the line stays empty, so that the title does not move
    // when they are there.
    return _DetailLine([
      if (stations > 0) ...[
        l10n.stationCount(stations),
        if (updatedAt != null && !isShort)
          l10n.listUpdated(updatedAt.relativeTime),
      ],
    ].join(', '));
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.text, {this.warning});

  final String text;

  /// Comes after the text, and stands out from it.
  final String? warning;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(
          text: text,
          children: [
            if (warning != null)
              TextSpan(
                text: warning,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: FlowColors.of(context).muted,
          fontSize: 12,
          height: 1.35,
        ),
      );
}

/// Downloads the list again, for games that were added since. Also shows a
/// download that was started elsewhere.
class _RefreshButton extends ConsumerStatefulWidget {
  const _RefreshButton();

  @override
  ConsumerState<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends ConsumerState<_RefreshButton> {
  bool _isUpdating = false;

  Future<void> _update() async {
    setState(() => _isUpdating = true);
    await ref.read(eventListUpdaterProvider).updateNow();
    if (mounted) setState(() => _isUpdating = false);
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = _isUpdating ||
        ref.watch(playlistProgressProvider.select((state) => state.isLoading));
    return IconButton(
      icon: isLoading
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      iconSize: 18,
      color: FlowColors.of(context).muted,
      tooltip: AppLocalizations.of(context)!.refreshList,
      style: iconButtonStyle(context),
      // Without an action, it would lose the keyboard.
      onPressed: isLoading ? () {} : _update,
    );
  }
}

/// The left edge of the player, which can be dragged to resize it.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({required this.width, required this.onResized});

  /// Of the player.
  final double width;
  final ValueChanged<double> onResized;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _isHovered = false;

  /// The other edge of the player, while this one is being dragged.
  double? _rightEdge;

  @override
  Widget build(BuildContext context) {
    final colors = FlowColors.of(context);
    final isActive = _isHovered || _rightEdge != null;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onHorizontalDragStart: (details) => setState(
            () => _rightEdge = details.globalPosition.dx + widget.width),
        onHorizontalDragUpdate: (details) =>
            widget.onResized(_rightEdge! - details.globalPosition.dx),
        onHorizontalDragEnd: (_) => setState(() => _rightEdge = null),
        child: Container(
          width: 12,
          alignment: Alignment.centerLeft,
          child: Container(
            width: isActive ? 3 : 1,
            color: isActive ? colors.accent : colors.cardBorder,
          ),
        ),
      ),
    );
  }
}

/// Small icon button for PiP mode
class _PiPIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _PiPIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Icon(icon, color: Colors.white, size: 16),
        ),
      ),
    );
  }
}

