import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/navigation/transitions.dart';
import '../../core/themes/flow_colors.dart';
import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../domain/entities/sport_event.dart';
import '../../l10n/app_localizations.dart';
import '../providers/channel_provider.dart';
import '../providers/playlist_provider.dart';
import '../providers/today_provider.dart';
import '../screens/multiview/multiview_screen.dart';
import '../screens/settings/settings_screen.dart';
import 'common/anchored_list.dart' show pageTopProvider;
import 'common/flow_logo.dart';
import 'today/event_labels.dart';
import 'today/event_tile.dart';

/// A category of the playlist.
@immutable
class ChannelCategory {
  const ChannelCategory(this.name, {this.eventsToday = 0, this.league});

  final String name;

  /// How many events its channels show now or later today.
  final int eventsToday;

  /// The league it is about, or null if it is about several or none.
  final League? league;
}

/// The categories as the playlist has them.
final _listedCategoriesProvider = Provider<List<ChannelCategory>>((ref) {
  final channels = ref.watch(channelsProvider).value ?? const <Channel>[];
  final eventsByChannel = ref.watch(eventsByChannelProvider);
  final idle = ref.watch(idleChannelIdsProvider);
  final schedule =
      ref.watch(todayScheduleProvider).value ?? const TodaySchedule();
  final today = {
    for (final event in schedule.onNow.followedBy(schedule.laterToday)) event.id,
  };

  // Keeps the order in which the categories first appear.
  final byGroup =
      channels.groupListsBy((channel) => channel.group ?? 'Uncategorized');
  return [
    for (final MapEntry(key: name, value: channels) in byGroup.entries)
      ChannelCategory(
        name,
        eventsToday: {
          for (final channel in channels)
            for (final event in eventsByChannel[channel.id] ?? const <SportEvent>[])
              if (today.contains(event.id)) event.id,
        }.length,
        league: _leagueOf(channels, eventsByChannel, idle),
      ),
  ];
});

/// The names of the categories: first those with events today, by league, then
/// the others as the playlist has them.
///
/// Decided once for each download and each day. A category that moves when one of
/// its events ends would do so under somebody's finger.
final _categoryOrderProvider = Provider<List<String>>((ref) {
  if (ref.watch(eventSourceProvider) == null) return const [];

  final categories = ref.read(_listedCategoriesProvider);
  final withEvents = [
    for (final category in categories)
      if (category.eventsToday > 0) category,
  ];
  mergeSort(withEvents, compare: (a, b) {
    int rank(ChannelCategory category) =>
        (category.league ?? League.other).index;
    final byLeague = rank(a).compareTo(rank(b));
    return byLeague != 0 ? byLeague : b.eventsToday.compareTo(a.eventsToday);
  });
  return [
    for (final category in withEvents) category.name,
    for (final category in categories)
      if (category.eventsToday == 0) category.name,
  ];
});

/// The categories in the order to show them. New ones come last.
final channelCategoriesProvider = Provider<List<ChannelCategory>>((ref) {
  final places = {
    for (final (place, name) in ref.watch(_categoryOrderProvider).indexed)
      name: place,
  };
  return ref
      .watch(_listedCategoriesProvider)
      .sortedBy<num>((category) => places[category.name] ?? places.length);
});

/// The league that most of the event channels among [channels] belong to. Null
/// if there are mainly TV channels: those show all kinds of games.
League? _leagueOf(
  List<Channel> channels,
  Map<int, List<SportEvent>> eventsByChannel,
  Set<int> idle,
) {
  final found = <League, int>{};
  for (final channel in channels) {
    final event = eventsByChannel[channel.id]?.first;
    if (event == null || event.feeds[event.feedIndexOf(channel.id)].isNetwork) {
      continue;
    }
    found[event.league] = (found[event.league] ?? 0) + 1;
  }
  if (found.isEmpty) return null;

  final slots = found.values.sum;
  final MapEntry(key: league, value: count) =
      maxBy(found.entries, (entry) => entry.value)!;
  if (league == League.other || count * 2 <= slots) return null;

  bool isMostly(int count) => count * 2 >= channels.length;
  if (isMostly(slots)) return league;
  final waiting = channels.where((channel) => idle.contains(channel.id)).length;
  return isMostly(slots + waiting) ? league : null;
}

/// Where to go: the start screen, the TV guide, lists of channels, and other
/// screens.
class CategorySidebar extends ConsumerWidget {
  const CategorySidebar({super.key, this.isNarrow = false, this.onSelected});

  static const double width = 224;
  static const double narrowWidth = 72;

  /// With the names under the icons, to leave more room for the rest.
  final bool isNarrow;

  /// Called whenever the user picks a list, also the one that is open already.
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final categories = ref.watch(channelCategoriesProvider);
    final eventsOnNow = ref.watch(todayScheduleProvider
        .select((schedule) => schedule.value?.onNow.length ?? 0));
    final favorites =
        ref.watch(favoriteChannelsProvider.select((list) => list.length));
    // While searching, what is shown is none of these.
    final isSearching = ref.watch(isSearchingProvider);
    final selected = ref.watch(selectedGroupProvider);

    Widget list(String? group, String label, {IconData? icon, int? count}) {
      final isOpen = group == selected && !isSearching;
      return _SidebarRow(
        label: label,
        icon: icon,
        count: count,
        isNarrow: isNarrow,
        isSelected: isOpen,
        onTap: () {
          // The guide has a button of its own that takes it back.
          ref
              .read(pageTopProvider.notifier)
              .press(isOpen: isOpen && group != guideFilterKey);
          ref.read(selectedGroupProvider.notifier).select(group);
          onSelected?.call();
        },
      );
    }

    Widget screen(
      String label,
      IconData icon,
      Widget page, {
      bool closesWithEsc = false,
    }) =>
        _SidebarRow(
          label: label,
          icon: icon,
          isNarrow: isNarrow,
          onTap: () => Navigator.push(
            context,
            fadeThroughRoute<void>(page, barrierDismissible: closesWithEsc),
          ),
        );

    final top = [
      list(
        todayFilterKey,
        l10n.today,
        icon: Icons.calendar_today_outlined,
        count: eventsOnNow == 0 ? null : eventsOnNow,
      ),
      list(
        favoritesFilterKey,
        l10n.favorites,
        icon: Icons.star_border,
        count: favorites,
      ),
      list(null, l10n.allChannels, icon: Icons.grid_view),
      list(guideFilterKey, l10n.tvGuide, icon: Icons.schedule),
      const Divider(height: 17),
    ];

    return SizedBox(
      width: isNarrow ? narrowWidth : width,
      child: Material(
        color: FlowColors.of(context).bar,
        child: Column(
          children: [
            _Header(isNarrow: isNarrow),
            Expanded(
              child: ListView.builder(
                key: const PageStorageKey('sidebar'),
                padding: EdgeInsets.zero,
                itemCount: top.length + categories.length,
                itemBuilder: (context, index) {
                  if (index < top.length) return top[index];
                  final category = categories[index - top.length];
                  return list(
                    category.name,
                    category.name,
                    icon: category.league == null
                        ? _iconFor(category.name)
                        : leagueIcon(category.league!),
                    count:
                        category.eventsToday == 0 ? null : category.eventsToday,
                  );
                },
              ),
            ),
            const Divider(height: 1),
            screen(l10n.multiView, Icons.window_outlined, const MultiViewScreen()),
            screen(
              l10n.settings,
              Icons.settings_outlined,
              const SettingsScreen(),
              closesWithEsc: true,
            ),
          ],
        ),
      ),
    );
  }

  /// What the name of a category says about it. Null if that is nothing.
  IconData? _iconFor(String group) {
    final name = group.toLowerCase();

    // The ball stands for soccer alone.
    if (name.contains('sport')) return Icons.sports;
    if (name.contains('news')) return Icons.newspaper;
    if (name.contains('movie') || name.contains('film')) return Icons.movie;
    if (name.contains('kid') || name.contains('cartoon')) {
      return Icons.child_care;
    }
    if (name.contains('music')) return Icons.music_note;
    if (name.contains('document')) return Icons.article;
    if (name.contains('entertainment')) return Icons.theater_comedy;
    if (name.contains('religious') || name.contains('faith')) {
      return Icons.church;
    }
    return null;
  }
}

/// The name of the playlist.
class _Header extends ConsumerWidget {
  const _Header({required this.isNarrow});

  final bool isNarrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name =
        ref.watch(activePlaylistProvider.select((playlist) => playlist?.name)) ??
            AppLocalizations.of(context)!.appTitle;
    const icon = FlowLogo();
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 0 : 16),
      alignment: AlignmentDirectional.centerStart,
      child: isNarrow
          ? Center(child: Tooltip(message: name, child: icon))
          : Row(
              children: [
                icon,
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    required this.label,
    required this.onTap,
    required this.isNarrow,
    this.icon,
    this.count,
    this.isSelected = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isNarrow;
  final IconData? icon;
  final int? count;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final colors = FlowColors.of(context);
    final text = TextStyle(
      color: isSelected
          ? colors.onSelected
          : Theme.of(context).colorScheme.onSurface,
      fontSize: 14,
      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
    );
    final secondary = isSelected ? colors.onSelected : colors.muted;

    final row = Pressable(
      onTap: onTap,
      isSelected: isSelected ? true : null,
      color: isSelected ? colors.selected : Colors.transparent,
      child: Container(
        constraints: BoxConstraints(minHeight: isNarrow ? 52 : 44),
        padding: isNarrow
            ? const EdgeInsetsDirectional.fromSTEB(1, 4, 4, 4)
            : const EdgeInsetsDirectional.fromSTEB(13, 4, 16, 4),
        alignment: isNarrow ? Alignment.center : null,
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(
              color: isSelected ? colors.accent : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: isNarrow
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) Icon(icon, size: 20, color: secondary),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: icon == null ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.copyWith(fontSize: 10, height: 1.3),
                  ),
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 20,
                    child: icon == null
                        ? null
                        : Icon(icon, size: 20, color: secondary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text,
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '$count',
                      style: TextStyle(color: secondary, fontSize: 12),
                    ),
                  ],
                ],
              ),
      ),
    );
    if (!isNarrow) return row;
    return Tooltip(
      message: label,
      // For names that do not fit. Screen readers get all of them anyway.
      excludeFromSemantics: true,
      child: row,
    );
  }
}
