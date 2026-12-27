import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/today_provider.dart';
import '../today/event_card.dart' show cardLineHeight;
import '../today/event_labels.dart';
import 'grid_metrics.dart';
import 'grid_strip.dart';
import 'grid_table.dart';

/// Above the table: the day at the left, and the time every half hour.
class GridHeader extends StatefulWidget {
  const GridHeader({super.key, required this.table});

  final GridTable table;

  @override
  State<GridHeader> createState() => _GridHeaderState();
}

class _GridHeaderState extends State<GridHeader> with GridHours {
  /// The day at the left edge, as of the last build.
  late DateTime _day;

  @override
  GridTable get table => widget.table;

  @override
  void onMoved() {
    super.onMoved();
    final time = table.metrics.timeAt(table.position.pixels);
    if (!DateUtils.isSameDay(time, _day)) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final metrics = table.metrics;
    final (:from, :to) = hoursToBuild();
    _day = DateUtils.dateOnly(metrics.timeAt(table.left()));
    return Container(
      height: metrics.headerHeight,
      foregroundDecoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: FlowColors.of(context).cardBorder),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: metrics.stationWidth, child: _Day(_day)),
          Expanded(
            // Screen readers get the time of each program with its title.
            child: ExcludeSemantics(
              child: _Times(table: table, from: from, to: to),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Today", or "Mon, Dec 28"
class _Day extends ConsumerWidget {
  const _Day(this.day);

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isToday = ref.watch(
      nowProvider.select((now) => DateUtils.isSameDay(day, now)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      // The date matters more than its size.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          isToday ? l10n.today : DateFormat.MMMEd(l10n.localeName).format(day),
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurface,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: cardLineHeight,
          ),
        ),
      ),
    );
  }
}

class _Times extends ConsumerWidget {
  const _Times({required this.table, required this.from, required this.to});

  static const _step = Duration(minutes: 30);

  /// From the start of a half hour to its time.
  static const _padding = 8.0;

  final GridTable table;

  /// On a half hour, like everything the table starts with.
  final DateTime from;
  final DateTime to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GridTable(:metrics, :position) = table;
    final colors = FlowColors.of(context);
    final style = TextStyle(
      color: colors.muted,
      fontSize: 12,
      height: cardLineHeight,
    );
    final nowStyle =
        style.copyWith(color: colors.live, fontWeight: FontWeight.w700);

    final now = ref.watch(nowProvider);
    final nowLabel = timeLabel(context, now);
    final nowWidth = textWidth(context, nowLabel, nowStyle) + 2;
    final nowLeft = metrics.xOf(now) - nowWidth / 2;

    /// Whether a [label] at [left] would touch the current time.
    bool isInTheWay(String label, double left) =>
        left < nowLeft + nowWidth + 6 &&
        left + metrics.hourWidth > nowLeft &&
        left + textWidth(context, label, style) > nowLeft - 6;

    Widget time(DateTime time) {
      final left = metrics.xOf(time);
      final label = timeLabel(context, time);
      return GridSlot(
        key: ValueKey(time),
        left: left,
        width: metrics.hourWidth / 2,
        textStart: _padding,
        child: Container(
          alignment: AlignmentDirectional.centerStart,
          // The border takes the first one of it.
          padding: const EdgeInsets.only(left: _padding - 1),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: colors.cardBorder)),
          ),
          child: isInTheWay(label, left + _padding)
              ? null
              : Text(label, maxLines: 1, style: style),
        ),
      );
    }

    return GridStrip(
      position: position,
      children: [
        for (var t = from; t.isBefore(to); t = t.add(_step)) time(t),
        GridSlot(
          key: const ValueKey('now'),
          left: nowLeft,
          width: nowWidth,
          textStart: 1,
          child: Center(child: Text(nowLabel, maxLines: 1, style: nowStyle)),
        ),
      ],
    );
  }
}
