import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import '../channel_grid.dart' show iconButtonStyle;
import '../today/event_card.dart' show cardLineHeight;
import '../today/event_labels.dart';
import 'grid_metrics.dart';
import 'grid_strip.dart';

enum GridPhase { over, onNow, later }

/// A program in the table: its title, below it when it is on.
class GridProgram extends StatelessWidget {
  const GridProgram({
    super.key,
    required this.entry,
    required this.stationName,
    required this.phase,
    required this.left,
    required this.width,
    required this.isStationOf,
    required this.onOpen,
    required this.onShowDetails,
    this.isPressed = false,
    this.isHovered = false,
    this.infoButtonFocus,
    this.isInfoButtonFocused = false,
  });

  final GuideEntry entry;
  final String stationName;
  final GridPhase phase;

  /// Where it is on the table.
  final double left;
  final double width;

  /// Whether a channel belongs to the station of this program.
  final bool Function(Channel? channel) isStationOf;

  final VoidCallback onOpen;
  final VoidCallback onShowDetails;

  final bool isPressed;
  final bool isHovered;

  /// Only if the keyboard is on this program. Then the button can be reached
  /// with Tab.
  final FocusNode? infoButtonFocus;
  final bool isInfoButtonFocused;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    final foreground = Theme.of(context).colorScheme.onSurface;
    final isOnNow = phase == GridPhase.onNow;
    final hasFocus = infoButtonFocus != null && !isInfoButtonFocused;
    final hasButton = isHovered || infoButtonFocus != null;

    final texts = _Texts(
      entry: entry,
      titleColor: phase == GridPhase.over ? colors.muted : foreground,
      detailColor: isOnNow ? colors.onSelected : colors.muted,
      hasFocus: hasFocus,
      onShowDetails: hasButton ? onShowDetails : null,
      buttonFocus: infoButtonFocus,
    );
    Widget block(GridNow? now, {bool isPlaying = false}) => GridSlot(
          left: left,
          width: width,
          child: GridBlock(
            fill: Color.alphaBlend(
              foreground.withValues(
                alpha: isPressed ? 0.12 : (isHovered ? 0.06 : 0),
              ),
              isOnNow ? colors.selected : colors.card,
            ),
            border: hasFocus
                ? BorderSide(color: foreground, width: 2)
                : isPlaying
                    ? BorderSide(color: colors.accent, width: 2)
                    : BorderSide(color: colors.cardBorder),
            now: now,
            label: [
              entry.title,
              _timeRange(context, entry),
              stationName,
              if (isOnNow) l10n.onNow,
            ].join(', '),
            isFocused: hasFocus,
            hasButton: hasButton,
            onTap: onOpen,
            onLongPress: onShowDetails,
            child: texts,
          ),
        );

    if (!isOnNow) return block(null);
    return Consumer(
      builder: (context, ref, _) {
        final elapsed = ref.watch(nowProvider).difference(entry.start);
        final length = entry.end.difference(entry.start);
        return block(
          (
            elapsed: width * elapsed.inMicroseconds / length.inMicroseconds,
            color: colors.accent,
            lineColor: colors.live,
          ),
          isPlaying: ref.watch(currentChannelProvider.select(isStationOf)),
        );
      },
    );
  }
}

/// "8:00 PM to 11:00 PM"
String _timeRange(BuildContext context, GuideEntry entry) =>
    AppLocalizations.of(context)!.timeRange(
      timeLabel(context, entry.start),
      timeLabel(context, entry.end),
    );

class _Texts extends StatelessWidget {
  const _Texts({
    required this.entry,
    required this.titleColor,
    required this.detailColor,
    required this.hasFocus,
    required this.onShowDetails,
    required this.buttonFocus,
  });

  /// With less, the button would leave nothing of the texts.
  static const _minWidthForButton = 104.0;
  static const _buttonWidth = 44.0;
  static const _padding = 10.0;

  /// Of the icon of a game, with the gap after it.
  static const _iconWidth = 19.0;

  final GuideEntry entry;
  final Color titleColor;
  final Color detailColor;
  final bool hasFocus;

  /// There is a button for it if this is set.
  final VoidCallback? onShowDetails;
  final FocusNode? buttonFocus;

  @override
  Widget build(BuildContext context) {
    final title = entry.title;
    final time = _timeRange(context, entry);
    final titleStyle = TextStyle(
      color: titleColor,
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: cardLineHeight,
    );
    final timeStyle = TextStyle(
      color: detailColor,
      fontSize: 12,
      height: cardLineHeight,
    );
    final event = entry.event;
    final timeLine = Text(
      time,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: timeStyle,
    );

    // It may get no width at all, when almost nothing of the program is left.
    final texts = Padding(
      padding: const EdgeInsets.symmetric(horizontal: _padding),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          if (event == null)
            timeLine
          else
            Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: _iconWidth),
                  child: timeLine,
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Icon(
                    leagueIcon(event.league),
                    size: 14,
                    color: detailColor,
                  ),
                ),
              ],
            ),
        ],
      ),
    );

    final onShowDetails = this.onShowDetails;
    if (onShowDetails == null) return texts;
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasButton = constraints.maxWidth >= _minWidthForButton;
        final room = constraints.maxWidth -
            2 * _padding -
            (hasButton ? _buttonWidth : 0);
        final isCut = textWidth(context, title, titleStyle) > room ||
            textWidth(context, time, timeStyle) >
                room - (event == null ? 0 : _iconWidth);
        return Row(
          children: [
            Expanded(
              child: isCut
                  ? _FullTexts(
                      message: '$title\n$time',
                      hasFocus: hasFocus,
                      child: ExcludeSemantics(child: texts),
                    )
                  : ExcludeSemantics(child: texts),
            ),
            if (hasButton)
              ExcludeFocus(
                excluding: buttonFocus == null,
                child: IconButton(
                  focusNode: buttonFocus,
                  icon: const Icon(Icons.info_outline, size: 20),
                  color: detailColor,
                  tooltip: AppLocalizations.of(context)!.aboutProgram,
                  style: iconButtonStyle(context, size: _buttonWidth),
                  onPressed: onShowDetails,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Texts that are cut, with all of them in a tooltip. The keyboard shows it right
/// away: a program of a few minutes is only an empty box.
class _FullTexts extends StatefulWidget {
  const _FullTexts({
    required this.message,
    required this.hasFocus,
    required this.child,
  });

  final String message;
  final bool hasFocus;
  final Widget child;

  @override
  State<_FullTexts> createState() => _FullTextsState();
}

class _FullTextsState extends State<_FullTexts> {
  final _tooltip = GlobalKey<TooltipState>();

  @override
  void initState() {
    super.initState();
    if (widget.hasFocus) _show();
  }

  @override
  void didUpdateWidget(_FullTexts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasFocus && !oldWidget.hasFocus) _show();
  }

  void _show() => WidgetsBinding.instance.addPostFrameCallback(
        (_) => _tooltip.currentState?.ensureTooltipVisible(),
      );

  @override
  Widget build(BuildContext context) => Tooltip(
        key: _tooltip,
        message: widget.message,
        // Screen readers have it already.
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 500),
        triggerMode: TooltipTriggerMode.manual,
        child: widget.child,
      );
}
