import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/event_list_updater.dart';
import '../../providers/today_provider.dart';
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/skeleton.dart';
import '../../widgets/today/event_card.dart';
import '../../widgets/today/event_tile.dart';
import '../../widgets/today/league_filter.dart';
import '../../widgets/today/your_channels.dart';

/// The start screen: what is on now, the user's channels, what comes later.
class TodayView extends ConsumerWidget {
  const TodayView({super.key, this.compact = false});

  /// Rows instead of cards, for phones.
  final bool compact;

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
      return compact ? const SkeletonList() : const SkeletonChannelGrid();
    }
    final counts = all.counts;
    final hasFilter = counts.length > 1;
    final shown = all.only(ref.watch(leagueFilterProvider));

    final list = CustomScrollView(
      key: const PageStorageKey('today'),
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
          const SliverToBoxAdapter(child: _NoGames())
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
                  style: TextStyle(color: FlowColors.of(context).muted),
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
          SliverEvents(events: shown.tomorrow, compact: compact),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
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

  Future<void> _update(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context)!.refreshListFailed;
    if (await ref.read(eventListUpdaterProvider).updateNow()) return;
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}

/// Instead of the events, for a playlist that mentions none.
class _NoGames extends ConsumerWidget {
  const _NoGames();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
            onPressed: () =>
                ref.read(selectedGroupProvider.notifier).select(null),
            child: Text(l10n.allChannels),
          ),
        ],
      ),
    );
  }
}
