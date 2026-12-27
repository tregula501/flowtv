import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/guide_provider.dart';
import '../../providers/today_provider.dart';
import '../channel_grid.dart' show iconButtonStyle;
import '../today/event_labels.dart';
import '../today/league_filter.dart' show FilterButton;
import '../video_player_controls.dart' show MenuChoice;
import 'grid_steps.dart';

/// The times one can go to, and which stations to show.
class GuideToolbar extends ConsumerWidget {
  const GuideToolbar({super.key, this.hasTable = false});

  /// Whether the guide below is a table, which can be moved sideways.
  final bool hasTable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scaler = MediaQuery.textScalerOf(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Row(
            children: [
              Expanded(child: _Times(hasTable: hasTable)),
              if (hasTable && width >= scaler.scale(640)) const _Steps(),
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 16),
                child: ConstrainedBox(
                  // Leaves something for the times next to a long name.
                  constraints: BoxConstraints(
                    maxWidth: min(scaler.scale(220), width * 0.45),
                  ),
                  child: const _StationFilter(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// "Now", "Tonight 8:00 PM", "Mon 8:00 PM" in a row that scrolls sideways.
class _Times extends ConsumerWidget {
  const _Times({required this.hasTable});

  final bool hasTable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final now = ref.watch(nowProvider);
    final until = ref.watch(guideEndProvider);
    final chosen = ref.watch(guideTimeProvider);
    // A table can be moved away from it, a list cannot.
    final isThere = !hasTable ||
        ref.watch(guideStandProvider.select((stand) => stand.isAtChosenTime));

    final times = [if (until != null) ...guideJumps(now, until)];
    // Shortly before it comes, it is not offered any more. But something has to
    // say which time is shown.
    if (chosen != null && !times.contains(chosen)) {
      times
        ..add(chosen)
        ..sort();
    }

    Widget button(DateTime? time, String label) => Builder(
          key: ValueKey(time),
          builder: (context) => FilterButton(
            label: label,
            isSelected: isThere && time == chosen,
            onPressed: () {
              _goTo(ref, time);
              // It may have been half hidden at the end of the row.
              Scrollable.ensureVisible(
                context,
                alignment: 0.5,
                duration:
                    context.reduceMotion ? Duration.zero : MotionTokens.base,
              );
            },
          ),
        );

    return ScrollConfiguration(
      // Most mice cannot scroll sideways, so let them drag the row.
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      child: SingleChildScrollView(
        key: const PageStorageKey('guide times'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
        child: Row(
          spacing: 8,
          children: [
            button(null, l10n.now),
            for (final time in times) button(time, _label(context, time, now)),
          ],
        ),
      ),
    );
  }

  String _label(BuildContext context, DateTime time, DateTime now) {
    final label = startLabel(context, time, now);
    // Only another day has a name in there.
    return label == timeLabel(context, time)
        ? AppLocalizations.of(context)!.tonightAt(label)
        : label;
  }

  void _goTo(WidgetRef ref, DateTime? time) {
    final guide = ref.read(guideTimeProvider.notifier);
    // The table may have been moved away since this was chosen. It only hears
    // about a change, so make it one.
    if (ref.read(guideTimeProvider) == time) {
      guide.goTo(time == null ? ref.read(nowProvider) : null);
    }
    guide.goTo(time);
  }
}

/// Moves the table back and forth by what fits on the screen.
class _Steps extends ConsumerWidget {
  const _Steps();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final stand = ref.watch(guideStandProvider);
    Widget button(
      IconData icon,
      String tooltip, {
      required bool isEnabled,
      required void Function(GuideStepNotifier table) move,
    }) =>
        IconButton(
          icon: Icon(icon),
          tooltip: tooltip,
          style: iconButtonStyle(context),
          onPressed: isEnabled
              ? () => move(ref.read(guideStepProvider.notifier))
              : null,
        );

    return MediaQuery(
      // The keyboard stays on a button that has just moved the table to the end.
      // It would go to another one, and the next press do something else.
      data: MediaQuery.of(context)
          .copyWith(navigationMode: NavigationMode.directional),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            Icons.chevron_left,
            l10n.earlier,
            isEnabled: stand.canGoEarlier,
            move: (table) => table.earlier(),
          ),
          button(
            Icons.chevron_right,
            l10n.later,
            isEnabled: stand.canGoLater,
            move: (table) => table.later(),
          ),
        ],
      ),
    );
  }
}

/// "All stations 56". Opens a menu with the categories. Nothing if there is no
/// choice.
class _StationFilter extends ConsumerWidget {
  const _StationFilter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filters = ref.watch(guideFiltersProvider);
    if (filters.length < 2) return const SizedBox.shrink();
    final selected = ref.watch(guideFilterProvider);
    final chosen = filters.firstWhereOrNull((f) => f.key == selected) ??
        filters.first;

    final colors = FlowColors.of(context);
    return OutlinedButton(
      onPressed: () => _choose(context, ref, filters, chosen),
      style: guideButtonStyle(
        context,
        padding: const EdgeInsetsDirectional.only(start: 13, end: 6),
        foreground: Theme.of(context).colorScheme.onSurface,
        border: colors.controlBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              _name(context, chosen),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '${chosen.count}',
            style: TextStyle(color: colors.muted, fontWeight: FontWeight.w400),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    );
  }

  String _name(BuildContext context, GuideFilter filter) {
    final l10n = AppLocalizations.of(context)!;
    return switch (filter.key) {
      null => l10n.allStations,
      favoritesFilterKey => l10n.favorites,
      final category => category,
    };
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    List<GuideFilter> filters,
    GuideFilter chosen,
  ) async {
    final button = context.findRenderObject()! as RenderBox;
    final page =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final corner = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: page,
    );
    final picked = await showMenu<GuideFilter>(
      context: context,
      position:
          RelativeRect.fromRect(corner & Size.zero, Offset.zero & page.size),
      initialValue: chosen,
      items: [
        for (final filter in filters)
          MenuChoice(
            label: '${_name(context, filter)} ${filter.count}',
            isChosen: filter == chosen,
            value: filter,
          ),
      ],
    );
    if (picked == null || !context.mounted) return;
    ref.read(guideFilterProvider.notifier).select(picked.key);
  }
}

/// For an [OutlinedButton] that looks like a [FilterButton].
ButtonStyle guideButtonStyle(
  BuildContext context, {
  required EdgeInsetsGeometry padding,
  required Color foreground,
  required Color border,
  Color? background,
}) {
  final theme = Theme.of(context);
  return OutlinedButton.styleFrom(
    foregroundColor: foreground,
    backgroundColor: background,
    minimumSize: const Size(0, 36),
    padding: padding,
    tapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    textStyle: theme.textTheme.labelLarge
        ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
  ).copyWith(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: theme.colorScheme.onSurface, width: 2)
          : BorderSide(color: border),
    ),
  );
}
