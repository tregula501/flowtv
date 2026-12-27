import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/event_list_updater.dart';
import '../../providers/today_provider.dart';
import '../../widgets/common/anchored_list.dart';
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/list_place.dart';
import '../../widgets/common/skeleton.dart';
import '../../widgets/today/event_card.dart';
import '../../widgets/today/event_tile.dart';
import '../../widgets/today/league_filter.dart';
import '../../widgets/today/your_channels.dart';

enum _Part { onNow, yours, laterToday, tomorrow }

/// The start screen: what is on now, the user's channels, what comes later.
class TodayView extends ConsumerWidget {
  const TodayView({super.key, this.compact = false, this.onShowAllChannels});

  /// Rows instead of cards, for phones.
  final bool compact;

  /// How to get to the list of all channels. Without it, that list is selected.
  final VoidCallback? onShowAllChannels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final schedule = ref.watch(todayScheduleProvider);
    final hasNoChannels = ref.watch(
      channelsProvider.select((stored) => stored.hasError && !stored.hasValue),
    );
    if (hasNoChannels || schedule.hasError && !schedule.hasValue) {
      return AppErrorView(
        message: l10n.failedToLoadChannels,
        onRetry: () => ref.invalidate(channelsProvider),
      );
    }

    final all = schedule.value;
    if (all == null) {
      return compact ? const SkeletonList() : const TodaySkeleton();
    }
    final counts = all.counts;
    final hasFilter = counts.length > 1;
    final league = ref.watch(leagueFilterProvider);
    final shown = all.only(league);

    final page = CustomScrollView(
      primary: true,
      // A short list can be pulled down as well.
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (hasFilter)
          PinnedHeaderSliver(
            child: Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: Padding(
                padding: EdgeInsets.only(top: compact ? 4 : 8),
                child: LeagueFilter(counts: counts),
              ),
            ),
          ),
        if (all.isEmpty)
          SliverToBoxAdapter(
            child: _NoGames(
              onShowAllChannels: onShowAllChannels ??
                  () => ref.read(selectedGroupProvider.notifier).select(null),
            ),
          )
        else ...[
          SliverHeading(
            l10n.onNow,
            count: shown.onNow.isEmpty ? null : shown.onNow.length,
            // The buttons above have some space of their own.
            top: hasFilter ? 8 : 14,
            compact: compact,
          ),
          if (shown.onNow.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  l10n.noGamesOnNow,
                  style: TextStyle(
                    color: FlowColors.of(context).muted,
                    fontSize: _emptySize,
                    height: cardLineHeight,
                  ),
                ),
              ),
            )
          else
            SliverEvents(events: shown.onNow, compact: compact),
        ],
        SliverYourChannels(compact: compact),
        if (shown.laterToday.isNotEmpty) ...[
          SliverHeading(
            l10n.laterToday,
            count: shown.laterToday.length,
            compact: compact,
          ),
          SliverEvents(events: shown.laterToday, compact: compact),
        ],
        if (shown.tomorrow.isNotEmpty) ...[
          SliverHeading(
            l10n.tomorrow,
            count: shown.tomorrow.length,
            compact: compact,
          ),
          SliverEvents(
            events: shown.tomorrow,
            compact: compact,
            showDay: false,
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );

    final yours = compact
        ? 0
        : ref.watch(yourChannelsProvider.select((list) => list.length));
    final list = AnchoredList(
      id: 'today',
      layout: compact || all.isEmpty
          ? null
          : _layoutOf(
              context,
              shown,
              league: league,
              hasFilter: hasFilter,
              yours: yours,
            ),
      playing: () {
        final eventId = ref.read(currentEventProvider)?.id;
        final channelId = ref.read(currentChannelProvider)?.id;
        final index = ref
            .read(yourChannelsProvider)
            .indexWhere((channel) => channel.id == channelId);
        return {
          if (eventId != null)
            for (final part in _Part.values) ((part, league), eventId),
          if (index != -1) ((_Part.yours, league), index),
        };
      },
      child: page,
    );

    return Shortcuts(
      shortcuts: spacePresses,
      child: switch (Theme.of(context).platform) {
        TargetPlatform.android || TargetPlatform.iOS => RefreshIndicator(
            onRefresh: () => _update(context, ref),
            child: list,
          ),
        _ => list,
      },
    );
  }

  /// The size of the text that says that nothing is on.
  static const _emptySize = 14.0;

  /// Where the cards are on a page of some width. With another [league] it is
  /// another list, where no game is to be followed.
  ListLayout Function(double width) _layoutOf(
    BuildContext context,
    TodaySchedule shown, {
    required League? league,
    required bool hasFilter,
    required int yours,
  }) {
    final filter = hasFilter ? 8 + LeagueFilter.height : 0.0;
    final heading = SliverHeading.heightIn(context);
    final firstHeading =
        SliverHeading.heightIn(context, top: hasFilter ? 8 : 14);
    final empty = shown.onNow.isEmpty
        ? (MediaQuery.textScalerOf(context).scale(_emptySize) * cardLineHeight)
            .floorToDouble()
        : 0.0;
    final eventGrid = SliverEvents.gridIn(context);
    final channelGrid = SliverYourChannels.gridIn(context, yours);
    return (width) {
      ListSection events(
        _Part part,
        List<SportEvent> events, {
        required double above,
      }) =>
          ListSection.grid(
            (part, league),
            [for (final event in events) event.id],
            above: above,
            delegate: eventGrid,
            width: width,
          );

      return ListLayout(
        [
          events(
            _Part.onNow,
            shown.onNow,
            above: filter + firstHeading + empty,
          ),
          if (yours > 0)
            ListSection.grid(
              (_Part.yours, league),
              // By their number: the one that was opened goes to the front.
              [for (var i = 0; i < yours; i++) i],
              above: heading,
              delegate: channelGrid,
              width: width,
            ),
          if (shown.laterToday.isNotEmpty)
            events(_Part.laterToday, shown.laterToday, above: heading),
          if (shown.tomorrow.isNotEmpty)
            events(_Part.tomorrow, shown.tomorrow, above: heading),
        ],
        pinned: filter,
        below: 16,
      );
    };
  }

  Future<void> _update(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context)!.refreshListFailed;
    if (await ref.read(eventListUpdaterProvider).updateNow()) return;
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}

/// Where the buttons and cards of [TodayView] will be, while it is loading.
class TodaySkeleton extends StatelessWidget {
  const TodaySkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final headingHeight = MediaQuery.textScalerOf(context).scale(16) * 1.35;
    return Skeleton(
      child: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            sliver: SliverToBoxAdapter(
              child: Row(
                spacing: 8,
                children: [
                  for (var i = 0; i < 5; i++)
                    const Flexible(
                      child: ShimmerBox(width: 76, height: 36, borderRadius: 9),
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            sliver: SliverToBoxAdapter(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ShimmerBox(width: 96, height: headingHeight),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid.builder(
              gridDelegate: MinWidthGridDelegate(
                minWidth: 280,
                height: EventCard.heightIn(context),
              ),
              itemCount: 12,
              itemBuilder: (_, _) => const ShimmerBox(borderRadius: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Instead of the events, for a playlist that mentions none.
class _NoGames extends StatelessWidget {
  const _NoGames({required this.onShowAllChannels});

  final VoidCallback onShowAllChannels;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = FlowColors.of(context).muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Icon(Icons.event_busy, size: 48, color: muted),
          const SizedBox(height: 16),
          Text(
            l10n.noGamesTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.noGamesHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
          const SizedBox(height: 20),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: onShowAllChannels,
            child: Text(l10n.allChannels),
          ),
        ],
      ),
    );
  }
}
