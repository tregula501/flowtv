import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/navigation/transitions.dart';
import '../../core/themes/flow_colors.dart';
import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../domain/entities/sport_event.dart';
import '../../domain/services/event_names.dart';
import '../../l10n/app_localizations.dart';
import '../providers/channel_provider.dart';
import '../providers/playlist_provider.dart';
import '../providers/today_provider.dart';
import '../screens/epg_guide/epg_guide_screen.dart';
import '../screens/multiview/multiview_screen.dart';
import '../screens/settings/settings_screen.dart';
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

/// The categories in the order to show them: first those with events today, by
/// league, then the others as the playlist has them.
final channelCategoriesProvider = Provider<List<ChannelCategory>>((ref) {
  final channels = ref.watch(channelsProvider).value ?? const <Channel>[];
  final eventsByChannel = ref.watch(eventsByChannelProvider);
  final schedule =
      ref.watch(todayScheduleProvider).value ?? const TodaySchedule();
  final today = {
    for (final event in schedule.onNow.followedBy(schedule.laterToday)) event.id,
  };

  // Keeps the order in which the categories first appear.
  final byGroup =
      channels.groupListsBy((channel) => channel.group ?? 'Uncategorized');
  final categories = [
    for (final MapEntry(key: name, value: channels) in byGroup.entries)
      ChannelCategory(
        name,
        eventsToday: {
          for (final channel in channels)
            for (final event in eventsByChannel[channel.id] ?? const <SportEvent>[])
              if (today.contains(event.id)) event.id,
        }.length,
        league: _leagueOf(channels, eventsByChannel),
      ),
  ];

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
    ...withEvents,
    for (final category in categories)
      if (category.eventsToday == 0) category,
  ];
});

/// The league that most of the event channels among [channels] belong to. Null
/// if there are mainly TV channels: those show all kinds of games.
League? _leagueOf(
  List<Channel> channels,
  Map<int, List<SportEvent>> eventsByChannel,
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
  final idle = channels.where((channel) => isIdleSlot(channel.name)).length;
  return isMostly(slots + idle) ? league : null;
}

/// Where to go: the start screen, lists of channels, and other screens.
class CategorySidebar extends ConsumerWidget {
  const CategorySidebar({super.key, this.isNarrow = false, this.onSelected});

  static const double width = 224;
  static const double narrowWidth = 72;

  /// Only the icons, to leave more room for the rest.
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
    final isSearching =
        ref.watch(channelSearchQueryProvider.select((q) => q.isNotEmpty));
    final selected = ref.watch(selectedGroupProvider);

    Widget list(String? group, String label, {IconData? icon, int? count}) =>
        _SidebarRow(
          label: label,
          icon: icon,
          count: count,
          isNarrow: isNarrow,
          isSelected: group == selected && !isSearching,
          onTap: () {
            ref.read(selectedGroupProvider.notifier).select(group);
            onSelected?.call();
          },
        );

    Widget screen(String label, IconData icon, Widget page) => _SidebarRow(
          label: label,
          icon: icon,
          isNarrow: isNarrow,
          onTap: () => Navigator.push(context, fadeThroughRoute<void>(page)),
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
      screen(l10n.tvGuide, Icons.schedule, const EpgGuideScreen()),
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
            screen(l10n.multiView, Icons.window_outlined, const MultiViewScreen()),
            screen(l10n.settings, Icons.settings_outlined, const SettingsScreen()),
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
    final icon = Icon(
      Icons.live_tv,
      size: 22,
      color: FlowColors.of(context).accent,
    );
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

  static final _notALetter = RegExp(r'[^\p{L}\p{N}]', unicode: true);

  /// In place of an icon: "ML" for "MLB Baseball".
  String get _initials {
    final letters = label.replaceAll(_notALetter, '');
    return (letters.isEmpty ? label : letters).characters.take(2).toString();
  }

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
        constraints: const BoxConstraints(minHeight: 44),
        padding: isNarrow
            ? const EdgeInsetsDirectional.only(end: 3)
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
            ? Semantics(
                label: label,
                child: ExcludeSemantics(
                  child: icon == null
                      ? Text(_initials, style: text)
                      : Icon(icon, size: 20, color: secondary),
                ),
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
      // The icon says it already.
      excludeFromSemantics: true,
      child: row,
    );
  }
}
