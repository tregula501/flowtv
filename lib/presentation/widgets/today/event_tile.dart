import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import 'event_labels.dart';

/// One event as a row: time, teams, league. Used in lists on every device.
class EventTile extends StatelessWidget {
  const EventTile({
    super.key,
    required this.event,
    required this.now,
    required this.onTap,
    this.isPlaying = false,
    this.showFeedCount = false,
    this.showDay = true,
  });

  final SportEvent event;
  final DateTime now;
  final VoidCallback onTap;
  final bool isPlaying;
  final bool showFeedCount;

  /// See [startLabel].
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    final small = TextStyle(
      color: isPlaying ? colors.onSelected : colors.muted,
      fontSize: 12,
    );
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    // Grows with the text, or the time would wrap.
    final timeWidth = 66 * scale;

    final names = EventNames(event: event, fontSize: 15);
    final details = [
      Text(
        leagueLabel(l10n, event.league),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: small,
      ),
      if (isPlaying || showFeedCount)
        Text(
          isPlaying ? l10n.eventPlaying : l10n.feedCount(event.feeds.length),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: isPlaying
              ? small.copyWith(fontWeight: FontWeight.w600)
              : small,
        ),
    ];

    return Pressable(
      onTap: onTap,
      isSelected: isPlaying ? true : null,
      color: isPlaying ? colors.selected : Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.cardBorder)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // About 48 for the details and 175 for the names, enough for
            // "Minnesota Timberwolves". With less, the names get a line of
            // their own.
            if (constraints.maxWidth < timeWidth + 24 + (48 + 175) * scale) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [_time(context, lines: 1), ...details],
                  ),
                  names,
                ],
              );
            }
            return Row(
              spacing: 12,
              children: [
                SizedBox(width: timeWidth, child: _time(context, lines: 2)),
                Expanded(child: names),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 96),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: details,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// On two [lines] "Started" is above "4:05 PM", or "Sun" above "1:00 PM".
  Widget _time(BuildContext context, {required int lines}) {
    final label = startLabel(context, event.start, now, showDay: showDay);
    final time = timeLabel(context, event.start);
    return Text(
      lines == 1 ? label : label.replaceFirst(' $time', '\n$time'),
      semanticsLabel: label,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: event.start.isAfter(now)
            ? Theme.of(context).colorScheme.onSurface
            : startedColor(context, isPlaying: isPlaying),
        fontSize: 13,
        fontWeight: FontWeight.w700,
        height: 1.3,
      ),
    );
  }
}

/// The two teams on a line each, or the title of an event without teams.
class EventNames extends StatelessWidget {
  const EventNames({super.key, required this.event, required this.fontSize});

  final SportEvent event;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: Theme.of(context).colorScheme.onSurface,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.35,
    );
    if (event.teams.isEmpty) {
      return Text(
        event.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final team in event.teams)
          Text(team, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
      ],
    );
  }
}

/// The color of "Started 4:05 PM". In the light theme green is too pale to read
/// on the fill of the event that is playing.
Color startedColor(BuildContext context, {required bool isPlaying}) {
  final colors = FlowColors.of(context);
  return isPlaying && Theme.of(context).brightness == Brightness.light
      ? colors.onSelected
      : colors.live;
}

/// The space bar presses what has the focus. It does so without this as well, but
/// then the home screen, which listens in between, also pauses the player.
const spacePresses = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
};

/// A surface that can be pressed with a finger, the mouse or the keyboard, and
/// has a thick outline while it has the keyboard focus.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onTap,
    required this.child,
    this.isSelected,
    this.color = Colors.transparent,
    this.border = BorderSide.none,
    this.borderRadius = BorderRadius.zero,
  });

  final VoidCallback onTap;
  final Widget child;

  /// For screen readers. Null if being selected means nothing here.
  final bool? isSelected;
  final Color color;
  final BorderSide border;
  final BorderRadius borderRadius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: widget.isSelected,
        child: FocusableActionDetector(
          shortcuts: spacePresses,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          onShowFocusHighlight: (value) => setState(() => _isFocused = value),
          child: Material(
            color: widget.color,
            clipBehavior: Clip.antiAlias,
            animationDuration:
                context.reduceMotion ? Duration.zero : MotionTokens.instant,
            shape: RoundedRectangleBorder(
              borderRadius: widget.borderRadius,
              side: _isFocused
                  ? BorderSide(
                      color: Theme.of(context).colorScheme.onSurface,
                      width: 2,
                    )
                  : widget.border,
            ),
            child: InkWell(
              onTap: widget.onTap,
              canRequestFocus: false,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
