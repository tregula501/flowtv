import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/epg_provider.dart';
import '../../providers/guide_provider.dart';
import '../../widgets/channel_grid.dart' show iconButtonStyle;
import '../../widgets/common/app_error_view.dart';
import '../../widgets/common/skeleton.dart';
import '../../widgets/guide/grid_metrics.dart';
import '../../widgets/guide/guide_actions.dart';
import '../../widgets/guide/guide_grid.dart';
import '../../widgets/guide/guide_list.dart';
import '../../widgets/guide/guide_toolbar.dart';
import '../../widgets/today/event_tile.dart' show spacePresses;

/// The TV guide, as a part of the home page on every device.
class GuideView extends ConsumerWidget {
  const GuideView({super.key, this.compact = false});

  /// A list instead of a table, for phones.
  final bool compact;

  /// With less, a table would show too little of each program.
  static const _minTableWidth = 560.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not the stations themselves: they change whenever a channel is watched.
    final (:hasFailed, :isEmpty) = ref.watch(guideStationsProvider.select(
      (stored) => (
        hasFailed: stored.hasError && !stored.hasValue,
        isEmpty: stored.value?.isEmpty,
      ),
    ));
    if (hasFailed) {
      return AppErrorView(
        message: AppLocalizations.of(context)!.failedToLoadGuide,
        onRetry: () => readGuideAgain(ref),
      );
    }
    if (isEmpty ?? false) return const _NoGuide();

    return Shortcuts(
      shortcuts: spacePresses,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hasTable = !compact && constraints.maxWidth >= _minTableWidth;
          if (isEmpty == null) return GuideSkeleton(hasTable: hasTable);
          return Column(
            children: [
              FocusTraversalGroup(child: GuideToolbar(hasTable: hasTable)),
              Expanded(
                child: FocusTraversalGroup(
                  child: hasTable ? const GuideGrid() : const GuideList(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Downloads the guide again.
class GuideRefreshButton extends ConsumerWidget {
  const GuideRefreshButton({super.key, this.compact = false});

  /// Like the other buttons in the app bar of a phone.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLoading = ref.watch(epgLoadingProvider);
    return IconButton(
      icon: isLoading ? const _Progress() : const Icon(Icons.refresh),
      iconSize: compact ? 24 : 18,
      color: compact ? null : FlowColors.of(context).muted,
      tooltip: AppLocalizations.of(context)!.refreshGuide,
      style: iconButtonStyle(context, size: compact ? 48 : 44),
      // Without an action, it would lose the keyboard.
      onPressed: isLoading ? () {} : () => refreshGuide(context, ref),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
        dimension: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}

/// Instead of the stations, as long as the guide has nothing about any of them.
class _NoGuide extends ConsumerWidget {
  const _NoGuide();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = FlowColors.of(context).muted;
    final isLoading = ref.watch(epgLoadingProvider);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(Icons.calendar_month_outlined, size: 48, color: muted),
            const SizedBox(height: 16),
            Text(
              l10n.epgNotLoaded,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.epgNotLoadedHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                visualDensity: VisualDensity.standard,
              ),
              onPressed: isLoading ? null : () => refreshGuide(context, ref),
              icon: isLoading ? const _Progress() : const Icon(Icons.refresh),
              label: Text(l10n.refreshGuide),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the buttons, stations and programs of [GuideView] will be, while it is
/// loading.
class GuideSkeleton extends StatelessWidget {
  const GuideSkeleton({super.key, required this.hasTable});

  final bool hasTable;

  /// How wide the programs of a row are compared to each other.
  static const _rows = [
    [2, 3, 2],
    [1, 1, 3],
    [3, 2, 1],
    [2, 2, 2],
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Skeleton(
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                for (final width in const [56.0, 128.0, 108.0])
                  Flexible(
                    child:
                        ShimmerBox(width: width, height: 36, borderRadius: 9),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: hasTable ? Skeleton(child: _table()) : const SkeletonList(),
        ),
      ],
    );
  }

  Widget _table() => LayoutBuilder(
        builder: (context, constraints) => ListView.builder(
          padding: const EdgeInsets.only(top: 36),
          physics: const NeverScrollableScrollPhysics(),
          itemExtent: 64,
          itemCount: 12,
          itemBuilder: (_, index) => Row(
            children: [
              ShimmerBox(
                width: GridMetrics.stationWidthIn(constraints.maxWidth) - 4,
                height: 60,
                margin: const EdgeInsets.all(2),
              ),
              for (final flex in _rows[index % _rows.length])
                Expanded(
                  flex: flex,
                  child: const ShimmerBox(
                    height: 60,
                    margin: EdgeInsets.all(2),
                  ),
                ),
            ],
          ),
        ),
      );
}
