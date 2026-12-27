import 'dart:ui' show PointerDeviceKind;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/today_provider.dart';
import 'event_labels.dart';

/// Buttons to see only the events of one league, in a row that scrolls sideways.
class LeagueFilter extends ConsumerWidget {
  const LeagueFilter({super.key, required this.counts});

  /// Of what can be pressed.
  static const height = kMinInteractiveDimension;

  /// The leagues to offer, with the number of their events.
  final Map<League, int> counts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final selected = ref.watch(leagueFilterProvider);

    Widget button(League? league, String label, int count) => FilterButton(
          label: label,
          count: count,
          isSelected: league == selected,
          onPressed: () {
            ref.read(leagueFilterProvider.notifier).select(league);
            // It is another list now, so start at its top.
            Scrollable.maybeOf(context)?.position.jumpTo(0);
          },
        );

    return ScrollConfiguration(
      // Most mice cannot scroll sideways, so let them drag the row.
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      child: SingleChildScrollView(
        key: const PageStorageKey('today-leagues'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 8,
          children: [
            button(null, l10n.leagueAll, counts.values.sum),
            for (final MapEntry(key: league, value: count) in counts.entries)
              button(league, leagueLabel(l10n, league), count),
          ],
        ),
      ),
    );
  }
}

/// "NFL 9": one of several buttons in a row that each select a list.
class FilterButton extends StatelessWidget {
  const FilterButton({
    super.key,
    required this.label,
    this.count,
    required this.isSelected,
    required this.onPressed,
  });

  final String label;
  final int? count;
  final bool isSelected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FlowColors.of(context);
    final foreground =
        isSelected ? colors.onSelected : theme.colorScheme.onSurface;

    return MergeSemantics(
      child: Semantics(
        selected: isSelected,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            backgroundColor: isSelected ? colors.selected : null,
            foregroundColor: foreground,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            // Looks 36 high but can be pressed on 48, also on a PC, where both
            // are smaller by default.
            tapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? BorderSide(color: theme.colorScheme.onSurface, width: 2)
                  : BorderSide(
                      color:
                          isSelected ? colors.selected : colors.controlBorder,
                    ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (count != null)
                Text(
                  '$count',
                  style: TextStyle(
                    color: isSelected ? foreground : colors.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
