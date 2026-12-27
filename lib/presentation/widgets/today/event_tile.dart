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
  });

  final SportEvent event;
  final DateTime now;
  final VoidCallback onTap;
  final bool isPlaying;
  final bool showFeedCount;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    final secondary = isPlaying ? colors.onSelected : colors.muted;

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
        child: Row(
          children: [
            SizedBox(
              // With the gap 78. Grows with the text, or the time would wrap.
              width: MediaQuery.textScalerOf(context).scale(66),
              child: _time(context, l10n),
            ),
            const SizedBox(width: 12),
            Expanded(child: EventNames(event: event, fontSize: 15)),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    leagueLabel(l10n, event.league),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: secondary, fontSize: 12),
                  ),
                  if (isPlaying || showFeedCount)
                    Text(
                      isPlaying
                          ? l10n.eventPlaying
                          : l10n.feedCount(event.feeds.length),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: secondary,
                        fontSize: 12,
                        fontWeight: isPlaying ? FontWeight.w600 : null,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _time(BuildContext context, AppLocalizations l10n) {
    final time = timeLabel(context, event.start);
    final hasStarted = !event.start.isAfter(now);
    return Text(
      hasStarted ? l10n.startedAt(time).replaceFirst(' $time', '\n$time') : time,
      semanticsLabel: hasStarted ? l10n.startedAt(time) : time,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: hasStarted
            ? startedColor(context, isPlaying: isPlaying)
            : Theme.of(context).colorScheme.onSurface,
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
