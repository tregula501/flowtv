import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../data/datasources/local/drift/app_database.dart'
    show Channel, Playlist;
import '../../../domain/entities/sport_event.dart';
import '../../../domain/services/event_names.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/playlist_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../../widgets/add_playlist_dialog.dart';
import '../../widgets/cast_device_sheet.dart';
import '../../widgets/category_sidebar.dart' show channelCategoriesProvider;
import '../../widgets/channel_grid.dart';
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/entrance.dart';
import '../../widgets/common/skeleton.dart';
import '../../widgets/today/event_labels.dart';
import '../../widgets/today/event_tile.dart';
import '../../widgets/today/search_results.dart';
import '../../widgets/today/your_channels.dart' show ChannelLogo, programDetail;
import '../epg_guide/epg_guide_screen.dart';
import '../player/mobile_player_screen.dart';
import '../settings/settings_screen.dart';
import 'today_view.dart';

/// Mobile-optimized home screen for Android/iOS
class MobileHomeScreen extends ConsumerStatefulWidget {
  const MobileHomeScreen({super.key});

  @override
  ConsumerState<MobileHomeScreen> createState() => _MobileHomeScreenState();
}

enum _Tab { today, channels, favorites, guide, settings }

class _MobileHomeScreenState extends ConsumerState<MobileHomeScreen> {
  _Tab _tab = _Tab.today;
  late final TextEditingController _searchController;
  final _searchFocus = FocusNode(debugLabel: 'Search');
  late bool _isSearching;

  @override
  void initState() {
    super.initState();
    // A foldable phone may have been closed during a search.
    final query = ref.read(channelSearchQueryProvider);
    _searchController = TextEditingController(text: query);
    _isSearching = query.isNotEmpty;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _isSearching = true);
    // Not autofocus: the keyboard would also come up when the user returns from
    // a channel to the results.
    _searchFocus.requestFocus();
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(channelSearchQueryProvider.notifier).clear();
  }

  void _closeSearch() {
    _clearSearch();
    setState(() => _isSearching = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final playlistsAsync = ref.watch(playlistsProvider);
    final currentChannel = ref.watch(currentChannelProvider);

    // Show fullscreen player when a channel is selected (not just playing:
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
    final colors = FlowColors.of(context);
    final noPlaylists = playlistsAsync.value?.isEmpty ?? true;
    final hasOwnAppBar = playlistsAsync.hasValue &&
        (_tab == _Tab.settings || _tab == _Tab.guide && !noPlaylists);

    BottomNavigationBarItem item(IconData icon, String label) =>
        BottomNavigationBarItem(icon: Icon(icon), label: label);

    return Scaffold(
      key: const ValueKey('mobile-home'),
      appBar: hasOwnAppBar ? null : _buildAppBar(l10n),
      body: SafeArea(
        // The app bar and the BottomNavigationBar take care of top and bottom;
        // the body only needs protection from horizontal cutouts on foldables
        // (e.g. ZFold6 inner display).
        top: false,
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
        currentIndex: _tab.index,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        backgroundColor: colors.bar,
        selectedItemColor: colors.accent,
        unselectedItemColor: colors.muted,
        selectedFontSize: 12,
        selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
        onTap: (index) {
          if (_isSearching) _closeSearch();
          setState(() => _tab = _Tab.values[index]);
        },
        items: [
          item(Icons.calendar_today_outlined, l10n.today),
          item(Icons.grid_view, l10n.channels),
          item(Icons.star_border, l10n.favorites),
          item(Icons.schedule, l10n.guide),
          item(Icons.settings_outlined, l10n.settings),
        ],
      ),
    );
  }

  AppBar _buildAppBar(AppLocalizations l10n) {
    final title = switch (_tab) {
      _Tab.today => l10n.today,
      _Tab.channels => l10n.channels,
      _Tab.favorites => l10n.favorites,
      _Tab.guide => l10n.guide,
      _Tab.settings => l10n.settings,
    };
    final canSearch = switch (_tab) {
      _Tab.today || _Tab.channels || _Tab.favorites => true,
      _Tab.guide || _Tab.settings => false,
    };
    return AppBar(
      backgroundColor: FlowColors.of(context).bar,
      scrolledUnderElevation: 0,
      titleSpacing: _isSearching ? 0 : 16,
      automaticallyImplyLeading: false,
      leading: _isSearching
          ? IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              style: iconButtonStyle(context, size: 48),
              onPressed: _closeSearch,
            )
          : null,
      title: _isSearching
          ? _buildSearchField(l10n)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_tab == _Tab.today) ...[
                  const SizedBox(width: 10),
                  const Flexible(child: _Date()),
                ],
              ],
            ),
      actions: [
        if (_isSearching)
          const SizedBox(width: 12)
        else if (canSearch)
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: l10n.search,
            style: iconButtonStyle(context, size: 48),
            onPressed: _openSearch,
          ),
      ],
    );
  }

  Widget _buildSearchField(AppLocalizations l10n) {
    // PopScope cannot do this: the app has one around this screen that closes
    // it, and going back calls all of them.
    // ignore: deprecated_member_use
    return WillPopScope(
      onWillPop: () async {
        // The player is in front of the results.
        if (ref.read(currentChannelProvider) != null) return true;
        _closeSearch();
        return false;
      },
      child: ValueListenableBuilder(
        valueListenable: _searchController,
        builder: (context, value, _) => TextField(
          controller: _searchController,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          onChanged: ref.read(channelSearchQueryProvider.notifier).setQuery,
          onTapOutside: (_) => _searchFocus.unfocus(),
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            hintText: l10n.searchTeamsAndChannels,
            hintMaxLines: 1,
            suffixIconConstraints: const BoxConstraints(minHeight: 44),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    iconSize: 20,
                    tooltip: l10n.clear,
                    style: iconButtonStyle(context, size: 48),
                    onPressed: _clearSearch,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(bool noPlaylists) {
    final l10n = AppLocalizations.of(context)!;
    final hasQuery =
        ref.watch(channelSearchQueryProvider.select((q) => q.isNotEmpty));
    final showsResults = _isSearching && hasQuery && !noPlaylists;
    // NOTE: this method is only reached when currentChannel == null (the
    // fullscreen player short-circuits earlier in build()), so no media_kit
    // Video is ever mounted here and wrapping in an AnimatedSwitcher is safe.
    final Widget body;
    if (showsResults) {
      body = const SearchResults(compact: true);
    } else {
      body = switch (_tab) {
        _Tab.today || _Tab.channels when noPlaylists =>
          _buildEmptyState(context),
        _Tab.favorites when noPlaylists => _buildNoPlaylistTab(
            context,
            icon: Icons.star_border,
            message: l10n.addPlaylistForFavorites,
          ),
        _Tab.guide when noPlaylists => _buildNoPlaylistTab(
            context,
            icon: Icons.schedule,
            message: l10n.addPlaylistForGuide,
          ),
        _Tab.today => const TodayView(compact: true),
        _Tab.channels => const _MobileChannelList(showFavoritesOnly: false),
        _Tab.favorites => const _MobileChannelList(showFavoritesOnly: true),
        _Tab.guide => const EpgGuideScreen(),
        _Tab.settings => const SettingsScreen(),
      };
    }

    return AnimatedSwitcher(
      duration: context.reduceMotion ? Duration.zero : MotionTokens.base,
      switchInCurve: MotionTokens.fadeThroughIn,
      switchOutCurve: MotionTokens.fadeThroughOut,
      transitionBuilder: MotionTokens.fadeThrough,
      child: KeyedSubtree(
        key: ValueKey<Object>(showsResults ? 'search' : _tab),
        child: body,
      ),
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

/// The date next to the title of the Today tab.
class _Date extends ConsumerWidget {
  const _Date();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = AppLocalizations.of(context)!.localeName;
    final today = ref.watch(nowProvider.select(DateUtils.dateOnly));
    return Text(
      DateFormat.MMMEd(locale).format(today),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: FlowColors.of(context).muted, fontSize: 12),
    );
  }
}

/// Mobile channel list with categories
class _MobileChannelList extends ConsumerWidget {
  final bool showFavoritesOnly;

  const _MobileChannelList({required this.showFavoritesOnly});

  /// About one screen, see [ChannelGrid].
  static const _animatedRows = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (showFavoritesOnly) {
      return _buildList(
        context,
        ref,
        idleLast(ref.watch(favoriteChannelsProvider)),
        storageKey: 'phone favorites',
      );
    }

    final names = [
      for (final category in ref.watch(channelCategoriesProvider))
        category.name,
    ];
    // Everything else that can be selected, such as Today, means all channels.
    final selected = ref.watch(selectedGroupProvider);
    final group = names.contains(selected) ? selected : null;
    final channels = group == null
        ? ref.watch(channelsProvider).value ?? const <Channel>[]
        : ref.watch(arrangedChannelsProvider);

    return Column(
      children: [
        if (names.isNotEmpty) _CategoryChips(names: names, selected: group),
        Expanded(
          child: _buildList(
            context,
            ref,
            channels,
            storageKey: 'phone channels $group',
          ),
        ),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    WidgetRef ref,
    List<Channel> channels, {
    required String storageKey,
  }) {
    if (channels.isEmpty) {
      return NoChannels(
        placeholder: const SkeletonList(),
        isFavorites: showFavoritesOnly,
      );
    }
    final onAir = ref.watch(onAirProvider);
    return ListView.builder(
      key: PageStorageKey(storageKey),
      itemCount: channels.length,
      itemBuilder: (context, index) {
        final tile = _MobileChannelTile(channel: channels[index], onAir: onAir);
        return index < _animatedRows
            ? tile.animatedEntrance(context, index: index)
            : tile;
      },
    );
  }
}

/// Buttons to see only the channels of one category.
class _CategoryChips extends ConsumerWidget {
  const _CategoryChips({required this.names, required this.selected});

  final List<String> names;

  /// Null for all channels.
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final textGrowth = MediaQuery.textScalerOf(context).scale(13) - 13;

    Widget chip(String? group, String label) {
      final isSelected = group == selected;
      return FilterChip(
        label: Text(label),
        selected: isSelected,
        showCheckmark: false,
        labelStyle: TextStyle(
          color: isSelected
              ? colors.onSelected
              : Theme.of(context).colorScheme.onSurface,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        backgroundColor: Colors.transparent,
        selectedColor: colors.selected,
        side: BorderSide(
          color: isSelected ? colors.selected : colors.controlBorder,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) =>
            ref.read(selectedGroupProvider.notifier).select(group),
      );
    }

    return SizedBox(
      height: 56 + max(0, textGrowth) * 1.5,
      child: ListView.separated(
        key: const PageStorageKey('phone categories'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        itemCount: names.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) => Center(
          child: index == 0
              ? chip(null, AppLocalizations.of(context)!.all)
              : chip(names[index - 1], names[index - 1]),
        ),
      ),
    );
  }
}

/// One channel as a row: its logo and name, or the event it is used for. A long
/// press opens a menu.
class _MobileChannelTile extends ConsumerWidget {
  final Channel channel;
  final OnAir onAir;

  const _MobileChannelTile({required this.channel, required this.onAir});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    final event = onAir.eventOf(channel);
    final slot = eventSlotLabel(channel, event);
    final program = onAir.programOf(channel);
    final isIdle = event == null && isIdleSlot(channel.name);

    final String? detail;
    if (slot != null) {
      final league = leagueLabel(l10n, event!.league);
      detail = slot.startsWith(league) ? slot : '$league • $slot';
    } else if (event != null) {
      detail = event.title;
    } else if (program != null) {
      detail = programDetail(context, channel, program);
    } else {
      detail = channel.group;
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onLongPress: Feedback.wrapForLongPress(
                () => _showContextMenu(context, ref),
                context,
              ),
              child: Pressable(
                onTap: () => ref.read(watchControllerProvider).watch(channel),
                child: Opacity(
                  opacity: isIdle ? 0.6 : 1,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 64),
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    child: Row(
                      children: [
                        SizedBox(
                          // Grows with the text, or the time would wrap.
                          width: MediaQuery.textScalerOf(context).scale(66),
                          child: slot == null
                              ? Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: ChannelLogo(channel: channel),
                                )
                              : _buildStart(context, event!),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (slot == null)
                                Text(
                                  channel.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    height: 1.35,
                                  ),
                                )
                              else
                                EventNames(event: event!, fontSize: 15),
                              if (detail != null)
                                Text(
                                  detail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.muted,
                                    fontSize: 12,
                                    height: 1.35,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          FavoriteButton(
            isFavorite: channel.isFavorite,
            size: 48,
            onPressed: () =>
                ref.read(channelManagerProvider).toggleFavorite(channel.id),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  /// "Started" above "4:05 PM".
  Widget _buildStart(BuildContext context, SportEvent event) {
    final label = startLabel(context, event, onAir.now);
    final time = timeLabel(context, event.start);
    return Text(
      label.replaceFirst(' $time', '\n$time'),
      semanticsLabel: label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: event.start.isAfter(onAir.now)
            ? null
            : startedColor(context, isPlaying: false),
        fontSize: 13,
        fontWeight: FontWeight.w700,
        height: 1.3,
      ),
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
              leading: ChannelLogo(channel: channel),
              title: Text(channel.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: channel.group != null ? Text(channel.group!) : null,
            ),
            const Divider(height: 1),
            // Favorite toggle
            ListTile(
              leading: Icon(
                channel.isFavorite ? Icons.star : Icons.star_border,
                color: channel.isFavorite ? FlowColors.of(context).accent : null,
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
}
