import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/datasources/local/drift/app_database.dart'
    show Channel, Playlist;
import '../../providers/playlist_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/watch_controller.dart';
import '../../providers/player_provider.dart';
import '../../providers/cast_provider.dart';
import '../../widgets/add_playlist_dialog.dart';
import '../../widgets/cast_device_sheet.dart';
import '../../widgets/channel_letter_avatar.dart';
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/entrance.dart';
import '../../widgets/common/skeleton.dart';
import '../../../core/themes/motion.dart';
import '../player/mobile_player_screen.dart';
import '../settings/settings_screen.dart';
import '../epg_guide/epg_guide_screen.dart';
import '../../../l10n/app_localizations.dart';

/// Mobile-optimized home screen for Android/iOS
class MobileHomeScreen extends ConsumerStatefulWidget {
  const MobileHomeScreen({super.key});

  @override
  ConsumerState<MobileHomeScreen> createState() => _MobileHomeScreenState();
}

class _MobileHomeScreenState extends ConsumerState<MobileHomeScreen> {
  int _currentIndex = 0;
  final _searchController = TextEditingController();
  bool _isSearching = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final playlistsAsync = ref.watch(playlistsProvider);
    final currentChannel = ref.watch(currentChannelProvider);

    // Show fullscreen player when a channel is selected (not just playing —
    // isPlaying is false during buffering, which would flicker the screen).
    // The switcher fade-throughs between home and player; the constant player
    // key keeps channel switches from re-running the entrance transition.
    if (currentChannel != null) {
      return _wrapPlayerTransition(MobilePlayerScreen(
        key: const ValueKey('mobile-player'),
        channel: currentChannel,
        onBack: () {
          ref.read(playerControllerProvider.notifier).stop();
          ref.read(currentChannelProvider.notifier).select(null);
        },
      ));
    }

    return _wrapPlayerTransition(_buildHomeScaffold(l10n, playlistsAsync));
  }

  /// Cross-fades home <-> fullscreen player with a fade-through so opening a
  /// channel feels like a surface arriving instead of a hard cut.
  Widget _wrapPlayerTransition(Widget child) {
    return AnimatedSwitcher(
      duration:
          context.reduceMotion ? Duration.zero : MotionTokens.emphasized,
      switchInCurve: MotionTokens.fadeThroughIn,
      switchOutCurve: MotionTokens.fadeThroughOut,
      transitionBuilder: MotionTokens.fadeThrough,
      child: child,
    );
  }

  Widget _buildHomeScaffold(
    AppLocalizations l10n,
    AsyncValue<List<Playlist>> playlistsAsync,
  ) {
    return Scaffold(
      key: const ValueKey('mobile-home'),
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: l10n.searchChannels,
                  border: InputBorder.none,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      ref.read(channelSearchQueryProvider.notifier).clear();
                      setState(() => _isSearching = false);
                    },
                  ),
                ),
                onChanged: (value) {
                  ref.read(channelSearchQueryProvider.notifier).setQuery(value);
                },
              )
            : Text(l10n.appTitle),
        actions: [
          if (!_isSearching)
            IconButton(
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _isSearching = true),
            ),
        ],
      ),
      body: SafeArea(
        // Bottom is handled by Scaffold via the BottomNavigationBar; the body
        // only needs protection from top status bar / cutouts and from
        // horizontal cutouts on foldables (e.g. ZFold6 inner display).
        bottom: false,
        child: playlistsAsync.when(
          loading: () => const SkeletonList(itemCount: 8),
          error: (_, _) => AppErrorView(
            message: l10n.failedToLoadPlaylists,
            onRetry: () => ref.invalidate(playlistsProvider),
          ),
          data: (playlists) => _buildBody(playlists.isEmpty),
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        type: BottomNavigationBarType.fixed,
        onTap: (index) => setState(() => _currentIndex = index),
        items: [
          BottomNavigationBarItem(
            icon: const Icon(Icons.live_tv),
            label: l10n.channels,
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.star),
            label: l10n.favorites,
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.schedule),
            label: l10n.guide,
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.settings),
            label: l10n.settings,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(bool noPlaylists) {
    final l10n = AppLocalizations.of(context)!;
    // NOTE: this method is only reached when currentChannel == null (the
    // fullscreen player short-circuits earlier in build()), so no media_kit
    // Video is ever mounted here — wrapping in an AnimatedSwitcher is safe.
    final Widget body;
    switch (_currentIndex) {
      case 0:
        body = noPlaylists
            ? _buildEmptyState(context)
            : const _MobileChannelList(showFavoritesOnly: false);
      case 1:
        body = noPlaylists
            ? _buildNoPlaylistTab(
                context,
                icon: Icons.star_border,
                message: l10n.addPlaylistForFavorites,
              )
            : const _MobileChannelList(showFavoritesOnly: true);
      case 2:
        body = noPlaylists
            ? _buildNoPlaylistTab(
                context,
                icon: Icons.schedule,
                message: l10n.addPlaylistForGuide,
              )
            : const EpgGuideScreen();
      case 3:
        body = const SettingsScreen();
      default:
        body = noPlaylists
            ? _buildEmptyState(context)
            : const _MobileChannelList(showFavoritesOnly: false);
    }

    return AnimatedSwitcher(
      duration: context.reduceMotion ? Duration.zero : MotionTokens.base,
      switchInCurve: MotionTokens.fadeThroughIn,
      switchOutCurve: MotionTokens.fadeThroughOut,
      transitionBuilder: MotionTokens.fadeThrough,
      child: KeyedSubtree(key: ValueKey(_currentIndex), child: body),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.live_tv,
              size: 80,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
            ).animatedReveal(context),
            const SizedBox(height: 24),
            Text(
              l10n.welcomeTitle,
              style: Theme.of(context).textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ).animatedReveal(context, delay: MotionTokens.fast),
            const SizedBox(height: 8),
            Text(
              l10n.welcomeSubtitleDetailed,
              style: Theme.of(context).textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ).animatedReveal(context, delay: MotionTokens.base),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: () => _showAddPlaylistDialog(context),
              icon: const Icon(Icons.add),
              label: Text(l10n.addPlaylist),
            ).animatedReveal(context, delay: MotionTokens.emphasized),
          ],
        ),
      ),
    );
  }

  Widget _buildNoPlaylistTab(
    BuildContext context, {
    required IconData icon,
    required String message,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              style: Theme.of(context).textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: () => _showAddPlaylistDialog(context),
              icon: const Icon(Icons.add),
              label: Text(l10n.addPlaylist),
            ),
          ],
        ),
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

/// Mobile channel list with categories
class _MobileChannelList extends ConsumerWidget {
  final bool showFavoritesOnly;

  const _MobileChannelList({required this.showFavoritesOnly});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final channels = showFavoritesOnly
        ? ref.watch(favoriteChannelsProvider)
        : ref.watch(searchedChannelsProvider);
    final groups = ref.watch(channelGroupsProvider);
    final selectedGroup = ref.watch(selectedGroupProvider);

    if (channels.isEmpty) {
      // An empty list only means "no channels" once they have been read.
      final stored = ref.watch(channelsProvider);
      if (stored.hasError) {
        return AppErrorView(
          message: l10n.failedToLoadChannels,
          onRetry: () => ref.invalidate(channelsProvider),
        );
      }
      if (stored.isLoading) return const SkeletonList();
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              showFavoritesOnly ? Icons.star_border : Icons.live_tv,
              size: 64,
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              showFavoritesOnly ? l10n.noFavorites : l10n.noChannels,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (showFavoritesOnly)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.tapStarToFavorite,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      children: [
        // Category filter chips (only for channels tab)
        if (!showFavoritesOnly && groups.isNotEmpty)
          SizedBox(
            height: 50,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _buildFilterChip(
                  context,
                  ref,
                  label: l10n.all,
                  selected: selectedGroup == null,
                  index: 0,
                  onSelected: () =>
                      ref.read(selectedGroupProvider.notifier).select(null),
                ),
                ...groups.asMap().entries.map((entry) => _buildFilterChip(
                      context,
                      ref,
                      label: entry.value,
                      selected: selectedGroup == entry.value,
                      index: entry.key + 1,
                      onSelected: () => ref
                          .read(selectedGroupProvider.notifier)
                          .select(entry.value),
                    )),
              ],
            ),
          ),

        // Channel list with optional recently watched header
        Expanded(
          child: _buildChannelListView(context, ref, channels),
        ),
      ],
    );
  }

  /// A single category filter chip. Selection still routes through
  /// [selectedGroupProvider] via [onSelected]; the AnimatedContainer only
  /// cross-fades the selection background colour (MotionTokens.fast).
  Widget _buildFilterChip(
    BuildContext context,
    WidgetRef ref, {
    required String label,
    required bool selected,
    required int index,
    required VoidCallback onSelected,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: AnimatedContainer(
        duration: MotionTokens.fast,
        curve: MotionTokens.toggle,
        decoration: BoxDecoration(
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: FilterChip(
          label: Text(label),
          selected: selected,
          backgroundColor: Colors.transparent,
          selectedColor: Colors.transparent,
          onSelected: (_) => onSelected(),
        ),
      ),
    ).animatedEntrance(context, index: index);
  }

  Widget _buildChannelListView(BuildContext context, WidgetRef ref, List<Channel> channels) {
    final l10n = AppLocalizations.of(context)!;
    final recentlyWatched = ref.watch(recentlyWatchedChannelsProvider);
    // Hidden while searching — on a phone it pushes results below the fold.
    final isSearching = ref.watch(channelSearchQueryProvider).isNotEmpty;
    final showRecent =
        !showFavoritesOnly && recentlyWatched.isNotEmpty && !isSearching;

    return ListView.builder(
      itemCount: channels.length + (showRecent ? 1 : 0),
      itemBuilder: (context, index) {
        // Recently watched horizontal row as first item
        if (showRecent && index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  l10n.recentlyWatched,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                ),
              ),
              SizedBox(
                height: 56,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: recentlyWatched.length,
                  itemBuilder: (context, i) {
                    final channel = recentlyWatched[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ActionChip(
                        avatar: channel.logoUrl != null && channel.logoUrl!.isNotEmpty
                            ? CircleAvatar(
                                backgroundImage: CachedNetworkImageProvider(channel.logoUrl!),
                                backgroundColor: Colors.grey.shade800,
                              )
                            : ChannelLetterAvatar(
                                name: channel.name,
                                size: 24,
                                fontSize: 9,
                              ),
                        label: Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () => _playChannel(context, ref, channel),
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1),
            ],
          );
        }

        final channelIndex = showRecent ? index - 1 : index;
        final channel = channels[channelIndex];
        return _MobileChannelTile(
          channel: channel,
          onTap: () => _playChannel(context, ref, channel),
          onFavoriteToggle: () {
            ref.read(channelManagerProvider).toggleFavorite(channel.id);
          },
        ).animatedEntrance(context, index: channelIndex);
      },
    );
  }

  void _playChannel(BuildContext context, WidgetRef ref, Channel channel) {
    ref.read(watchControllerProvider).watch(channel);
  }
}

/// Mobile channel tile with long-press context menu
class _MobileChannelTile extends ConsumerWidget {
  final Channel channel;
  final VoidCallback onTap;
  final VoidCallback onFavoriteToggle;

  const _MobileChannelTile({
    required this.channel,
    required this.onTap,
    required this.onFavoriteToggle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      leading: _buildLogo(),
      title: Text(
        channel.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: channel.group != null
          ? Text(
              channel.group!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: IconButton(
        icon: Icon(
          channel.isFavorite ? Icons.star : Icons.star_border,
          color: channel.isFavorite ? Colors.amber : null,
        ),
        onPressed: onFavoriteToggle,
      ),
      onTap: onTap,
      onLongPress: () => _showContextMenu(context, ref),
    );
  }

  void _showContextMenu(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final castState = ref.read(castControllerProvider);

    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Channel header
            ListTile(
              leading: _buildLogo(),
              title: Text(channel.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: channel.group != null ? Text(channel.group!) : null,
            ),
            const Divider(height: 1),
            // Favorite toggle
            ListTile(
              leading: Icon(
                channel.isFavorite ? Icons.star : Icons.star_border,
                color: channel.isFavorite ? Colors.amber : null,
              ),
              title: Text(channel.isFavorite ? l10n.removeFromFavorites : l10n.addToFavorites),
              onTap: () {
                Navigator.pop(context);
                ref.read(channelManagerProvider).toggleFavorite(channel.id);
              },
            ),
            // Cast to device
            if (castState.isSupported)
              ListTile(
                leading: const Icon(Icons.cast),
                title: Text(l10n.castToDeviceAction),
                onTap: () {
                  Navigator.pop(context);
                  ref.read(watchControllerProvider).watch(channel);
                  // Already on the TV if one is connected.
                  if (!castState.isConnected) {
                    showCastSheet(context, ref, channel);
                  }
                },
              ),
            // Channel info
            if (channel.group != null || channel.channelNumber != null)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.channelInfo),
                subtitle: Text([
                  if (channel.group != null) l10n.channelGroup(channel.group!),
                  if (channel.channelNumber != null) '#${channel.channelNumber}',
                ].join(' • ')),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildLogo() {
    if (channel.logoUrl != null && channel.logoUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: CachedNetworkImage(
          imageUrl: channel.logoUrl!,
          width: 48,
          height: 48,
          fit: BoxFit.contain,
          fadeInDuration: const Duration(milliseconds: 350),
          placeholder: (_, _) => const ShimmerLogoPlaceholder(borderRadius: 4),
          errorWidget: (_, _, _) => _buildPlaceholder(),
        ),
      );
    }
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() {
    return ChannelLetterAvatar(
      name: channel.name,
      size: 48,
      borderRadius: BorderRadius.circular(4),
      fontSize: 15,
    );
  }
}
