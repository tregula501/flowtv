import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../core/utils/pointers.dart';
import '../../../domain/entities/guide.dart';
import '../../providers/today_provider.dart';
import 'grid_program.dart';
import 'grid_station.dart';
import 'grid_strip.dart';
import 'grid_table.dart';
import 'guide_actions.dart';
import 'guide_details.dart';

/// What the keyboard is on in a row: the program that starts at [program], or
/// the station if that is null.
typedef GridFocus = ({
  DateTime? program,
  FocusNode infoButton,
  bool isOnInfoButton,
});

/// A station and its programs.
class GridRow extends ConsumerStatefulWidget {
  const GridRow({
    super.key,
    required this.table,
    required this.shift,
    required this.station,
    required this.entries,
    required this.focus,
  });

  final GridTable table;

  /// See [GridHours.shift].
  final double shift;
  final GuideStation station;

  /// Null while they are being read.
  final List<GuideEntry>? entries;

  /// Null if the keyboard is somewhere else.
  final GridFocus? focus;

  @override
  ConsumerState<GridRow> createState() => _GridRowState();
}

class _GridRowState extends ConsumerState<GridRow> with GridHours {
  static const _noEntries = <GuideEntry>[];

  static final _notMouse = PointerDeviceKind.values.toSet()
    ..remove(PointerDeviceKind.mouse);

  /// The station and the programs by their start, each with what it was made of.
  /// The row is built again for every hour the table moves, and most of what is
  /// in it stays the same. A widget that is the same is not built again.
  (Object, Widget)? _station;
  var _programs = <DateTime, (Object, Widget)>{};

  /// Where the mouse is, from the left edge of the programs.
  double? _mouseX;

  /// The start of the program below the mouse, and of the one that is pressed.
  DateTime? _hovered;
  DateTime? _pressed;
  Timer? _release;

  List<GuideEntry> get _entries => widget.entries ?? _noEntries;

  @override
  GridTable get table => widget.table;

  @override
  double get shift => widget.shift;

  @override
  void onMoved() {
    super.onMoved();
    // The mouse may stand still, but the table moves below it.
    _hover();
  }

  GuideEntry? _entryAt(double x) {
    final time = table.metrics.timeAt(table.position.pixels + x);
    return _entries.firstWhereOrNull((entry) => entry.isOnAt(time));
  }

  void _hover() {
    final x = _mouseX;
    final hovered = x == null ? null : _entryAt(x)?.start;
    if (hovered != _hovered) setState(() => _hovered = hovered);
  }

  void _press(DateTime? start) {
    _release?.cancel();
    if (start != _pressed) setState(() => _pressed = start);
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  void _open(GuideEntry entry) =>
      openEntry(context, ref, widget.station, entry);

  void _showDetails(GuideEntry? entry) {
    if (entry != null) showGuideDetails(context, widget.station, entry);
  }

  /// How many of the programs are over, and whether the next one is on now. The
  /// time itself changes twice a minute, but this does not.
  (int, bool) _progressAt(DateTime now) {
    final entries = _entries;
    final next = entries.indexWhere((entry) => entry.end.isAfter(now));
    return next == -1
        ? (entries.length, false)
        : (next, entries[next].isOnAt(now));
  }

  Widget _buildStation() {
    final station = widget.station;
    final focus = widget.focus;
    final isNarrow = table.metrics.stationWidth < 150;
    final isFocused = focus != null && focus.program == null;
    final parts = (station, isNarrow, isFocused);
    if (_station case (final known, final built) when known == parts) {
      return built;
    }
    final built = GridStation(
      station: station,
      isNarrow: isNarrow,
      isFocused: isFocused,
    );
    _station = (parts, built);
    return built;
  }

  List<Widget> _buildPrograms(int over, bool isNextOn) {
    final GridRow(:station, :focus) = widget;
    final metrics = table.metrics;
    final (:from, :to) = hoursToBuild();
    final stationName = station.name;
    final built = <DateTime, (Object, Widget)>{};
    for (final (i, entry) in _entries.indexed) {
      final start = entry.start;
      if (!entry.end.isAfter(from)) continue;
      if (!start.isBefore(to)) break;

      final left = metrics.xOf(start);
      final width = metrics.xOf(entry.end) - left;
      final phase = switch (i - over) {
        < 0 => GridPhase.over,
        0 when isNextOn => GridPhase.onNow,
        _ => GridPhase.later,
      };
      final isFocused = focus?.program == start;
      final isOnInfoButton = isFocused && focus!.isOnInfoButton;
      final isHovered = _hovered == start;
      final isPressed = _pressed == start;
      final parts = (
        entry,
        stationName,
        phase,
        left,
        width,
        isFocused,
        isOnInfoButton,
        isHovered,
        isPressed,
      );
      final known = _programs[start];
      built[start] = known != null && known.$1 == parts
          ? known
          : (
              parts,
              GridProgram(
                key: ValueKey(start),
                entry: entry,
                stationName: stationName,
                phase: phase,
                left: left,
                width: width,
                isStationOf: (channel) => widget.station.channels
                    .any((other) => other.id == channel?.id),
                onOpen: () => _open(entry),
                onShowDetails: () => _showDetails(entry),
                isPressed: isPressed,
                isHovered: isHovered,
                infoButtonFocus: isFocused ? focus!.infoButton : null,
                isInfoButtonFocused: isOnInfoButton,
              ),
            );
    }
    _programs = built;
    return [for (final (_, program) in built.values) program];
  }

  @override
  Widget build(BuildContext context) {
    final (over, isNextOn) = ref.watch(nowProvider.select(_progressAt));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: table.metrics.stationWidth, child: _buildStation()),
        Expanded(
          child: _buildStrip(widget.entries == null
              ? _buildPlaceholders()
              : _buildPrograms(over, isNextOn)),
        ),
      ],
    );
  }

  Widget _buildStrip(List<Widget> programs) => MouseRegion(
        cursor: _hovered == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: _onMouse,
        onHover: _onMouse,
        onExit: (_) => _onMouse(null),
        // The row takes all presses. That is a lot less than something to
        // press in each program, and works at the same places.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (details) =>
              _press(_entryAt(details.localPosition.dx)?.start),
          onTapCancel: () => _press(null),
          onTapUp: (details) {
            // A short tap only begins when it ends, and nobody would see it.
            _release = Timer(MotionTokens.instant, () => _press(null));
            final entry = _entryAt(details.localPosition.dx);
            if (entry != null) _open(entry);
          },
          onSecondaryTapUp: (details) =>
              _showDetails(_entryAt(details.localPosition.dx)),
          child: GestureDetector(
            // A mouse has another button for that, and may be held down for
            // a while before it drags the table.
            supportedDevices: _notMouse,
            excludeFromSemantics: true,
            onLongPressStart: (details) {
              final entry = _entryAt(details.localPosition.dx);
              if (entry == null) return;
              Feedback.forLongPress(context);
              _showDetails(entry);
            },
            child: GridStrip(
              position: table.position,
              children: programs,
            ),
          ),
        ),
      );

  /// An empty row would say that the station has nothing. They look like
  /// programs, so that only the texts are missing.
  List<Widget> _buildPlaceholders() {
    final colors = FlowColors.of(context);
    final metrics = table.metrics;
    final (:from, :to) = hoursToBuild();
    return [
      for (var hour = from;
          hour.isBefore(to);
          hour = hour.add(const Duration(hours: 1)))
        GridSlot(
          key: ValueKey(hour),
          left: metrics.xOf(hour),
          width: metrics.hourWidth,
          child: Container(
            margin: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              color: colors.card,
              border: Border.all(color: colors.cardBorder),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
    ];
  }

  void _onMouse(PointerEvent? event) {
    if (event != null && !isFromMouse(event)) return;
    _mouseX = event?.localPosition.dx;
    _hover();
  }
}
