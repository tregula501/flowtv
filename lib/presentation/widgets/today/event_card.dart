import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/today_provider.dart';
import '../common/list_place.dart';
import 'event_labels.dart';
import 'event_tile.dart';
import 'feed_bar.dart' show DoubleClickFilter, openEvent;

/// Line height of the texts on a card. Fixed, so that the height of a card can
/// be told from the text size.
const cardLineHeight = 1.35;

/// One event as a card, for wide screens. Has to be given its [heightIn].
class EventCard extends StatelessWidget {
  const EventCard({
    super.key,
    required this.event,
    required this.now,
    required this.onTap,
    this.isPlaying = false,
    this.showDay = true,
  });

  final SportEvent event;
  final DateTime now;
  final VoidCallback onTap;
  final bool isPlaying;

  /// See [startLabel].
  final bool showDay;

  /// The same for all cards: 128, or more if the user has made texts larger.
  static double heightIn(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    // Four lines: start time, two teams, number of feeds.
    final growth = scaler.scale(14) + 2 * scaler.scale(15) + scaler.scale(12) - 56;
    return 128 + max(0, growth) * cardLineHeight;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    final secondary = isPlaying ? colors.onSelected : colors.muted;
    final small = TextStyle(
      color: secondary,
      fontSize: 12,
      height: cardLineHeight,
    );
    final smallBold = small.copyWith(fontWeight: FontWeight.w600);

    return Pressable(
      onTap: onTap,
      isSelected: isPlaying ? true : null,
      color: isPlaying ? colors.selected : colors.card,
      border: BorderSide(color: isPlaying ? colors.accent : colors.cardBorder),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The time matters most: the league gets what is left.
            LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Icon(leagueIcon(event.league), size: 16, color: secondary),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      leagueLabel(l10n, event.league),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: smallBold,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: max(0, constraints.maxWidth - 31),
                    ),
                    child: _start(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 9),
            Expanded(child: EventNames(event: event, fontSize: 15)),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.feedCount(event.feeds.length),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                ),
                if (isPlaying) Text(l10n.eventPlaying, style: smallBold),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _start(BuildContext context) {
    final label = startLabel(context, event.start, now, showDay: showDay);
    if (event.start.isAfter(now)) {
      return Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          height: cardLineHeight,
        ),
      );
    }
    final color = startedColor(context, isPlaying: isPlaying);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: cardLineHeight,
            ),
          ),
        ),
      ],
    );
  }
}

/// For everything on a page that opens a channel. The player that opens next to
/// the page moves all of it, and the second click of a double click would hit
/// something else.
final pageClicksProvider = Provider((ref) => DoubleClickFilter());

/// Events as cards or, on a phone, as rows. Pressing one opens it.
class SliverEvents extends StatelessWidget {
  const SliverEvents({
    super.key,
    required this.events,
    this.compact = false,
    this.showDay = true,
  });

  final List<SportEvent> events;
  final bool compact;

  /// See [startLabel].
  final bool showDay;

  /// How the cards are laid out.
  static SliverGridDelegate gridIn(BuildContext context) =>
      MinWidthGridDelegate(minWidth: 280, height: EventCard.heightIn(context));

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return SliverList.builder(
        itemCount: events.length,
        itemBuilder: _item,
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: ListSection.margin),
      sliver: SliverGrid.builder(
        gridDelegate: gridIn(context),
        itemCount: events.length,
        itemBuilder: _item,
      ),
    );
  }

  Widget _item(BuildContext context, int index) => _Event(
        key: ValueKey(events[index].id),
        event: events[index],
        compact: compact,
        showDay: showDay,
      );
}

class _Event extends ConsumerWidget {
  const _Event({
    super.key,
    required this.event,
    required this.compact,
    required this.showDay,
  });

  final SportEvent event;
  final bool compact;
  final bool showDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider);
    // Not whether one of the feeds is on: a TV channel shows several games a
    // day.
    final isPlaying = ref.watch(
      currentEventProvider.select((current) => current?.id == event.id),
    );
    if (compact) {
      return EventTile(
        event: event,
        now: now,
        isPlaying: isPlaying,
        showFeedCount: true,
        showDay: showDay,
        onTap: () => _open(ref),
      );
    }
    return EventCard(
      event: event,
      now: now,
      isPlaying: isPlaying,
      showDay: showDay,
      onTap: () => _open(ref),
    );
  }

  void _open(WidgetRef ref) {
    if (ref.read(pageClicksProvider).accepts()) openEvent(ref, event);
  }
}

/// "On now 9"
class SliverHeading extends StatelessWidget {
  const SliverHeading(
    this.title, {
    super.key,
    this.count,
    this.top = 14,
    this.compact = false,
  });

  final String title;
  final int? count;

  /// The space above it.
  final double top;
  final bool compact;

  /// The least it can be on a wide page. The font decides whether a line gets a
  /// pixel more.
  static double heightIn(BuildContext context, {double top = 14}) =>
      top + (MediaQuery.textScalerOf(context).scale(16) * 1.35).floor() + 14;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top, 16, compact ? 6 : 14),
        child: Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              text: title,
              children: [
                if (count != null)
                  TextSpan(
                    text: ' $count',
                    style: TextStyle(
                      color: FlowColors.of(context).muted,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
              ],
            ),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ),
      ),
    );
  }
}

/// As many columns as fit when each gets at least [minWidth], but no more than
/// [maxColumns], all rows [height] high.
class MinWidthGridDelegate extends SliverGridDelegate {
  const MinWidthGridDelegate({
    required this.minWidth,
    required this.height,
    this.maxWidth = double.infinity,
    this.maxColumns,
  });

  static const _spacing = 12.0;

  final double minWidth;
  final double height;

  /// Of a column. What is left of the row stays empty.
  final double maxWidth;
  final int? maxColumns;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final fitting = max(1, (width + _spacing) ~/ (minWidth + _spacing));
    final columns = min(fitting, maxColumns ?? fitting);
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisExtent: height,
      mainAxisSpacing: _spacing,
      crossAxisSpacing: _spacing,
    ).getLayout(constraints.copyWith(
      crossAxisExtent: min(width, columns * (maxWidth + _spacing) - _spacing),
    ));
  }

  @override
  bool shouldRelayout(MinWidthGridDelegate oldDelegate) =>
      oldDelegate.minWidth != minWidth ||
      oldDelegate.height != height ||
      oldDelegate.maxWidth != maxWidth ||
      oldDelegate.maxColumns != maxColumns;
}
