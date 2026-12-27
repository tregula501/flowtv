import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../core/utils/pointers.dart';
import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/guide_provider.dart';
import '../../providers/today_provider.dart';
import '../common/app_error_view.dart';
import '../common/list_place.dart';
import '../today/event_tile.dart' show spacePresses;
import 'grid_drag.dart';
import 'grid_header.dart';
import 'grid_metrics.dart';
import 'grid_mover.dart';
import 'grid_row.dart';
import 'grid_steps.dart';
import 'grid_strip.dart';
import 'grid_table.dart';
import 'guide_actions.dart';
import 'guide_details.dart';

/// The guide as a table: a row for each station, time from left to right.
///
/// There can be thousands of stations and a week of programs, so only what is
/// near the visible part exists: the rows are a lazy list, and each has the
/// programs of the hours around the time that is shown, see [GridHours].
/// Everything goes sideways by one scroll position, and that only paints, see
/// [GridStrip].
class GuideGrid extends StatelessWidget {
  const GuideGrid({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, constraints) => _Table(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
        ),
      );
}

class _Table extends ConsumerStatefulWidget {
  const _Table({required this.width, required this.height});

  final double width;
  final double height;

  @override
  ConsumerState<_Table> createState() => _TableState();
}

class _TableState extends ConsumerState<_Table> {
  /// How far from the left edge the current time is at first.
  static const _beforeNow = 80.0;

  /// How much more of the guide is read than can be seen, on both sides. The
  /// rows build up to three hours of it, and reading takes a moment.
  static const _ahead = Duration(hours: 4);

  /// After how long in the background the table is at now again.
  static const _longAway = Duration(hours: 1);

  late final GridPlace _place;
  late final GuideStandNotifier _stand;
  late final GridMover _time;

  /// Where [_rows] is, for the stations of [_playlistId] that are shown.
  late ListPlace _rowPlace;
  int? _playlistId;
  bool _hasRows = false;

  /// Not before the first build, which finds out where to start.
  late final GridMover _rows = GridMover(initial: _rowPlace.offset)
    ..controller.addListener(
        () => _rowPlace.scrollTo(_rows.controller.offset));

  /// The first time that can be scrolled to.
  late DateTime _start;
  late final DateTime _origin;

  /// The time at the left edge. Null until the first build.
  DateTime? _left;

  // As of the last build.
  late GridMetrics _metrics;
  late ({DateTime from, DateTime to}) _span;
  late GuideWindow _window;

  /// Null while they are being read.
  Map<String, List<GuideEntry>>? _entries;

  bool _isGoingToChosen = false;
  bool _isTellingStand = false;

  late final AppLifecycleListener _lifecycle;
  DateTime? _hiddenAt;

  final _pointersDown = <int>{};

  /// From the corner of the first row that can be seen.
  Offset? _mouse;
  DateTime? _mouseMovedAt;

  /// After this time a mouse on the table is only lying there: whoever has
  /// clicked on a game is watching it.
  static const _mouseRests = Duration(minutes: 3);

  // The keyboard has two places here, so that it does not take thousands of
  // presses of Tab to get out again: the stations and the programs. The arrow
  // keys move within them.
  late final _stationFocus =
      FocusNode(debugLabel: 'Guide stations', onKeyEvent: _onKeyEvent);
  late final _programFocus =
      FocusNode(debugLabel: 'Guide programs', onKeyEvent: _onKeyEvent);
  late final _infoButtonFocus =
      FocusNode(debugLabel: 'About the program', onKeyEvent: _onKeyEvent);
  bool _showsStationFocus = false;
  bool _showsProgramFocus = false;

  /// The row the keyboard is in, and the start of the program it is on.
  int _row = 0;
  DateTime? _program;

  /// The time it goes by on the way up and down. The programs there start at
  /// other times, but it should not drift away.
  late DateTime _column;

  @override
  void initState() {
    super.initState();
    _origin = _start = ref.read(guideSpanProvider).from;
    _place = ref.read(gridPlaceProvider);
    _stand = ref.read(guideStandProvider.notifier);
    _rowPlace = _findRowPlace();
    _time = GridMover(onStopped: () {
      // It may not have got where it was going to.
      if (mounted && _time.controller.hasClients) _keepPlace();
    });
    _time.controller.addListener(_onTimeMoved);
    _infoButtonFocus.addListener(() => setState(() {}));
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = ref.read(nowProvider),
      onResume: _onResume,
    );
  }

  @override
  void dispose() {
    // Nobody may be told while widgets are taken away.
    final stand = _stand;
    scheduleMicrotask(() => stand.leave(this));
    _lifecycle.dispose();
    _time.controller.dispose();
    _rows.controller.dispose();
    _stationFocus.dispose();
    _programFocus.dispose();
    _infoButtonFocus.dispose();
    super.dispose();
  }

  static int? _playlistIdOf(List<GuideStation> stations) =>
      stations.firstOrNull?.channel.playlistId;

  ListPlace _findRowPlace() => _place.rowsOf(
        _playlistId = _playlistIdOf(_stations),
        ref.read(guideFilterProvider),
      );

  /// There are other stations now.
  void _goToTop() {
    _rowPlace = _findRowPlace()..startAtTop();
    _row = 0;
    _program = null;
    // After a refresh, that can happen in the middle of a frame.
    scheduleMicrotask(() {
      if (mounted && _rows.controller.hasClients) {
        _rows.moveTo(0, isAnimated: false);
      }
    });
  }

  /// The table may start with the station that a list has shown last. After
  /// that, only the user moves it.
  void _placeRows(List<GuideStation> stations) {
    final rows = guideRows(
      stations,
      header: _metrics.headerHeight,
      rowHeight: _metrics.rowHeight,
    );
    if (_hasRows) {
      _rowPlace.stay(rows, viewport: widget.height);
      return;
    }
    _hasRows = true;
    _rowPlace
      ..play(rowsWith(ref.read(currentChannelProvider), stations))
      ..follow(rows, viewport: widget.height);
  }

  /// Where the table stands for the chosen time.
  double _xOfChosen(GridMetrics metrics) {
    final chosen = ref.read(guideTimeProvider);
    final now = ref.read(nowProvider);
    return chosen == null || !chosen.isAfter(now)
        ? metrics.xOf(now) - _beforeNow
        : metrics.xOf(chosen);
  }

  /// Where the user has left the table, unless another time was chosen since or
  /// all of that is over.
  DateTime _firstLeft(GridMetrics metrics) {
    final GridPlace(:left, :chosen) = _place;
    final isSame = chosen == ref.read(guideTimeProvider) || _isPassed(chosen);
    if (!isSame || left != null && left.isBefore(_start)) _place.left = null;
    return _place.left ?? metrics.timeAt(_xOfChosen(metrics));
  }

  /// Whether the clock has caught up with the time that was [chosen]. It counts
  /// as "now" from then on.
  bool _isPassed(DateTime? chosen) =>
      chosen != null &&
      ref.read(guideTimeProvider) == null &&
      !chosen.isAfter(ref.read(nowProvider));

  void _onTimeMoved() {
    final position = _time.controller.position;
    final x = position.pixels;
    final left = _left = _metrics.timeAt(x);
    _keepPlace();
    // The guide has to be read further, or what is over is out of sight now.
    final canGoOn = _start != _span.from && !left.isBefore(_span.from);
    if (canGoOn || _windowAt(x) != _window) setState(() {});
  }

  /// Remembers where the table stands, or will stand in a moment.
  void _keepPlace() {
    final position = _time.controller.position;
    final chosen = clampDouble(
      _xOfChosen(_metrics),
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // The clock may have gone on by a step on the way.
    final isAtChosen = (_time.goal - chosen).abs() < 3;
    _place
      ..left = isAtChosen ? null : _metrics.timeAt(_time.goal)
      ..chosen = ref.read(guideTimeProvider);
    _tellStand();
  }

  /// Tells the buttons that move the table, after this frame.
  void _tellStand() {
    if (_isTellingStand) return;
    _isTellingStand = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _isTellingStand = false;
        if (!mounted) return;
        if (!_time.controller.hasClients) return _stand.leave(this);
        final position = _time.controller.position;
        _stand.report(this, (
          isAtChosenTime: _place.left == null,
          canGoEarlier: _time.goal > position.minScrollExtent + 1,
          canGoLater: _time.goal < position.maxScrollExtent - 1,
        ));
      })
      ..ensureVisualUpdate();
  }

  void _onResume() {
    final hiddenAt = _hiddenAt;
    if (hiddenAt == null) return;
    _hiddenAt = null;
    // The clock has stood still as well, and is set only just now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final away = ref.read(nowProvider).difference(hiddenAt);
      _followClock(wasLongAway: away >= _longAway);
    });
  }

  /// Goes back to now before the current time gets out of sight, but only if the
  /// user has not moved the table and is not doing anything with it.
  ///
  /// If the table [hasOtherWidth], everything moves anyway.
  void _followClock({bool wasLongAway = false, bool hasOtherWidth = false}) {
    if (!mounted ||
        !_time.controller.hasClients ||
        _place.left != null ||
        ref.read(guideTimeProvider) != null ||
        !hasOtherWidth && _isInUse) {
      return;
    }
    final now = _metrics.xOf(ref.read(nowProvider)) - _time.goal;
    if (wasLongAway || now > _metrics.timeWidth - _metrics.hourWidth / 2) {
      _moveTime(_xOfChosen(_metrics), isAnimated: !hasOtherWidth);
    }
  }

  bool get _isInUse =>
      _pointersDown.isNotEmpty ||
      _showsProgramFocus ||
      _infoButtonFocus.hasFocus ||
      _isMouseOnProgram ||
      _time.controller.position.isScrollingNotifier.value ||
      _rows.controller.position.isScrollingNotifier.value;

  void _onMouse(PointerEvent event) {
    if (!isFromMouse(event)) return;
    _mouse = event.localPosition;
    _mouseMovedAt = ref.read(nowProvider);
  }

  bool get _isMouseOnProgram {
    final mouse = _mouse;
    if (mouse == null || mouse.dx < _metrics.stationWidth) return false;
    final rests = ref.read(nowProvider).difference(_mouseMovedAt!);
    if (rests >= _mouseRests) return false;
    final row = (_rows.controller.offset + mouse.dy) ~/ _metrics.rowHeight;
    final time = _metrics
        .timeAt(_time.controller.offset + mouse.dx - _metrics.stationWidth);
    return _entriesIn(row).any((entry) => entry.isOnAt(time));
  }

  /// Which part of the guide to read when [left] is the left edge.
  GuideWindow _windowAt(double left) {
    final first = _metrics.timeAt(left).subtract(_ahead);
    final last = _metrics.timeAt(left + _metrics.timeWidth).add(_ahead);
    return guideWindow(
      first.isBefore(_start) ? _start : first,
      last.isAfter(_span.to) ? _span.to : last,
    );
  }

  /// Where the left edge is on the table: at [_left], as far as that is possible.
  double _leftEdge() {
    final start = _metrics.xOf(_start);
    final end = _metrics.xOf(_span.to);
    return clampDouble(
      _metrics.xOf(_left!),
      start,
      max(start, end - _metrics.timeWidth),
    );
  }

  void _onTimeChosen(DateTime? before, DateTime? time) {
    // Nobody has pressed anything, so nothing may move.
    if (time == null && _isPassed(before)) return;
    if (_isGoingToChosen) return;
    // The toolbar sets the time twice to go to the chosen one again.
    _isGoingToChosen = true;
    scheduleMicrotask(() {
      _isGoingToChosen = false;
      if (!mounted) return;
      if (_time.controller.hasClients) {
        _moveTime(_xOfChosen(_metrics));
      } else {
        setState(() => _left = _place.left = null);
      }
    });
  }

  void _moveTime(double x, {bool isAnimated = true}) {
    final position = _time.controller.position;
    final distance = clampDouble(
          x,
          position.minScrollExtent,
          position.maxScrollExtent,
        ) -
        position.pixels;
    // Only the end of a long way is shown. For the rest, the guide of all the
    // days in between would have to be read.
    final width = _metrics.timeWidth;
    if (distance.abs() > 2 * width) {
      position.jumpTo(position.pixels + distance - distance.sign * width);
    }
    // Below another page nothing is animated. It would only start when the user
    // comes back, and go to where now was at the time.
    final isInFront = TickerMode.getValuesNotifier(context).value.enabled;
    _time.moveTo(
      x,
      isAnimated: isAnimated && isInFront && !context.reduceMotion,
    );
    _keepPlace();
  }

  void _moveRows(double y, {bool isAnimated = true}) =>
      _rows.moveTo(y, isAnimated: isAnimated && !context.reduceMotion);

  /// Earlier or later by what can be seen. One hour of it stays in sight.
  void _step(int direction) {
    if (!_time.controller.hasClients) return;
    final width = _metrics.timeWidth;
    final distance = max(width - _metrics.hourWidth, width / 2);
    _moveTime(_time.goal + direction * distance);
  }

  /// An hour has got another width. What is still moving goes to a place where
  /// something else is now.
  void _keepGoal(GridMetrics before, GridMetrics metrics) {
    if (!_time.isMoving) return;
    final goal = _place.left == null ? null : before.timeAt(_time.goal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _time.controller.hasClients) {
        _time.moveTo(
          goal == null ? _xOfChosen(metrics) : metrics.xOf(goal),
          isAnimated: false,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      guideTimeProvider,
      (before, time) => _onTimeChosen(before, time),
    );
    ref.listen(
      guideStepProvider,
      (before, step) => _step((step - (before ?? step)).sign),
    );
    ref.listen(guideFilterProvider, (_, _) => _goToTop());
    ref.listen(visibleStationsProvider.select(_playlistIdOf), (_, playlistId) {
      // There are none for a moment when the playlist changes.
      if (playlistId != null && playlistId != _playlistId) _goToTop();
    });
    ref.listen(nowProvider, (_, _) {
      // The end of the guide may move on with it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _followClock());
    });

    final span = _span = ref.watch(guideSpanProvider);
    final stations = ref.watch(visibleStationsProvider);
    final metrics =
        GridMetrics.of(context, width: widget.width, origin: _origin);
    if (_left != null && _metrics.hourWidth != metrics.hourWidth) {
      _keepGoal(_metrics, metrics);
    }
    if (_left != null && _metrics.timeWidth != metrics.timeWidth) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _followClock(hasOtherWidth: true));
    }
    _metrics = metrics;
    _placeRows(stations);

    final left = _left ??= _firstLeft(metrics);
    // It moves on every half hour. That must not push away what the user is
    // looking at, so until then the table goes back to where it did.
    if (!left.isBefore(span.from)) _start = span.from;

    _tellStand();

    _window = _windowAt(_leftEdge());
    final programs = ref.watch(guideProgramsProvider(_window));
    if (programs.hasError && !programs.hasValue) {
      return AppErrorView(
        message: AppLocalizations.of(context)!.failedToLoadGuide,
        onRetry: () => readGuideAgain(ref),
      );
    }
    _entries = programs.value;
    // There was nothing in sight for the keyboard until now.
    if (_program == null && _programFocus.hasFocus) {
      _program = _entryInSight(_row)?.start;
    }

    // [GridDrag] does the dragging.
    final behavior = ScrollConfiguration.of(context)
        .copyWith(dragDevices: const <PointerDeviceKind>{});
    final table = GridDrag(
      horizontal: _time.controller,
      vertical: _rows.controller,
      child: ScrollConfiguration(
        // The stations would be stretched as well.
        behavior: behavior.copyWith(overscroll: false),
        child: Scrollable(
          axisDirection: AxisDirection.right,
          controller: _time.controller,
          physics: const ClampingScrollPhysics(),
          viewportBuilder: (context, position) {
            final table = GridTable(
              metrics: metrics,
              position: position,
              left: _leftEdge,
            );
            return GridExtent(
              position: position,
              start: metrics.xOf(_start),
              end: metrics.xOf(span.to),
              visible: metrics.timeWidth,
              wanted: _leftEdge,
              child: Column(
                children: [
                  GridHeader(table: table),
                  Expanded(
                    child: MouseRegion(
                      opaque: false,
                      onEnter: _onMouse,
                      onHover: _onMouse,
                      onExit: (_) => _mouse = null,
                      child: Stack(
                        children: [
                          Positioned.fill(child: _buildFocusAreas()),
                          Positioned.fill(
                            left: metrics.stationWidth,
                            child: _NowLine(table),
                          ),
                          ScrollConfiguration(
                            behavior: behavior,
                            child: ListView.builder(
                              controller: _rows.controller,
                              padding: EdgeInsets.zero,
                              itemExtent: metrics.rowHeight,
                              itemCount: stations.length,
                              itemBuilder: (_, index) => GridRow(
                                key: ValueKey(stations[index].guideId),
                                table: table,
                                shift: index % 4 / 4,
                                station: stations[index],
                                entries: _entries == null
                                    ? null
                                    : _entriesOf(stations[index]),
                                focus: _focusIn(index),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    return Listener(
      onPointerDown: (event) => _pointersDown.add(event.pointer),
      onPointerUp: (event) => _pointersDown.remove(event.pointer),
      onPointerCancel: (event) => _pointersDown.remove(event.pointer),
      // The wheel moves the program away from its tooltip.
      onPointerSignal: (_) => Tooltip.dismissAllToolTips(),
      child: table,
    );
  }

  /// Behind the rows, so that Tab, and the arrow keys from outside, find the
  /// stations and the programs where they are.
  Widget _buildFocusAreas() {
    Widget area(
      FocusNode node, {
      required bool isStation,
      required ValueChanged<bool> onShow,
      required VoidCallback onPress,
    }) =>
        FocusableActionDetector(
          focusNode: node,
          includeFocusSemantics: false,
          shortcuts: spacePresses,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onPress();
                return null;
              },
            ),
          },
          onShowFocusHighlight: (value) => setState(() => onShow(value)),
          onFocusChange: (hasFocus) {
            if (hasFocus) {
              setState(() => _putFocusInSight(isStation: isStation));
            }
          },
          child: const SizedBox.expand(),
        );

    return Row(
      children: [
        SizedBox(
          width: _metrics.stationWidth,
          child: area(
            _stationFocus,
            isStation: true,
            onShow: (value) => _showsStationFocus = value,
            onPress: () {
              if (_stations.elementAtOrNull(_row) case final station?) {
                openStation(ref, station);
              }
            },
          ),
        ),
        Expanded(
          child: area(
            _programFocus,
            isStation: false,
            onShow: (value) => _showsProgramFocus = value,
            onPress: () {
              if (_focused case final entry?) {
                openEntry(context, ref, _stations[_row], entry);
              }
            },
          ),
        ),
      ],
    );
  }

  GridFocus? _focusIn(int row) {
    if (row != _row) return null;
    final isOnInfoButton = _infoButtonFocus.hasPrimaryFocus;
    final program =
        _showsProgramFocus || isOnInfoButton ? _focused?.start : null;
    if (program == null && !_showsStationFocus) return null;
    return (
      program: program,
      infoButton: _infoButtonFocus,
      isOnInfoButton: isOnInfoButton,
    );
  }

  List<GuideStation> get _stations => ref.read(visibleStationsProvider);

  List<GuideEntry> _entriesOf(GuideStation station) =>
      _entries?[station.guideId] ?? const [];

  /// The programs of a row that can be scrolled to, as far as they are loaded.
  List<GuideEntry> _entriesIn(int row) => [
        if (_stations.elementAtOrNull(row) case final station?)
          for (final entry in _entriesOf(station))
            if (entry.end.isAfter(_start)) entry,
      ];

  /// The program of [row] at [_column], or the one next to it. None if there is
  /// nothing in sight: the table should not go somewhere else because of it.
  GuideEntry? _entryInSight(int row) => minBy(
        _entriesIn(row).where((entry) => _inSight(entry) > 0),
        (entry) => entry.isOnAt(_column)
            ? -1
            : min(
                entry.start.difference(_column).inSeconds.abs(),
                entry.end.difference(_column).inSeconds.abs(),
              ),
      );

  /// The program the keyboard is on. If a new guide has none that starts then,
  /// another one takes its place.
  GuideEntry? get _focused => _program == null
      ? null
      : _entriesIn(_row).firstWhereOrNull((e) => e.start == _program) ??
          _entryInSight(_row);

  /// How much of [entry] will be in sight when nothing moves any more.
  double _inSight(GuideEntry entry) {
    final left = _time.goal;
    return min(_metrics.xOf(entry.end), left + _metrics.timeWidth) -
        max(_metrics.xOf(entry.start), left);
  }

  /// Put the keyboard where the user is looking: the table may have been moved
  /// since it was here.
  void _putFocusInSight({required bool isStation}) {
    if (!_rows.controller.hasClients) return;
    final height = _metrics.rowHeight;
    final top = _rows.goal;
    final bottom = top + _rows.controller.position.viewportDimension;
    if (_row * height < top - 1 || (_row + 1) * height > bottom + 1) {
      _row = (top / height).ceil();
      _program = null;
    }
    final last = max(0, _stations.length - 1);
    _row = min(_row, last);
    if (isStation) return;

    final focused = _focused;
    if (focused != null && _inSight(focused) > 0) return;
    final now = ref.read(nowProvider);
    _column = _isInSight(now) ? now : _metrics.timeAt(_time.goal);
    var row = _row;
    while (_entryInSight(row) == null && row < last) {
      row++;
    }
    _program = _entryInSight(row)?.start;
    if (_program != null) _row = row;
  }

  bool _isInSight(DateTime time) {
    final x = _metrics.xOf(time) - _time.goal;
    return x >= 0 && x < _metrics.timeWidth;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        !_rows.controller.hasClients ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final isStation = node == _stationFocus;
    // While a key is held, the next step comes before the last one has ended.
    final isHeld = event is KeyRepeatEvent;
    final rowsInSight =
        _rows.controller.position.viewportDimension ~/ _metrics.rowHeight;

    bool goDown(int count) =>
        _goDown(count, isStation: isStation, isAnimated: !isHeld);

    final bool isDone;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        isDone = goDown(-1);
      case LogicalKeyboardKey.arrowDown:
        isDone = goDown(1);
      case LogicalKeyboardKey.pageUp:
        isDone = goDown(-max(1, rowsInSight - 1));
      case LogicalKeyboardKey.pageDown:
        isDone = goDown(max(1, rowsInSight - 1));
      case LogicalKeyboardKey.arrowLeft when !isStation:
        isDone = _goAcross(-1, isAnimated: !isHeld);
      case LogicalKeyboardKey.arrowRight when !isStation:
        isDone = _goAcross(1, isAnimated: !isHeld);
      case LogicalKeyboardKey.arrowRight:
        _programFocus.requestFocus();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.contextMenu when !isStation:
        final entry = _focused;
        if (entry == null) return KeyEventResult.ignored;
        showGuideDetails(context, _stations[_row], entry);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    // The button goes away with the program it belongs to.
    if (isDone && node == _infoButtonFocus) _programFocus.requestFocus();
    // At the edge the key moves on to the toolbar or the sidebar, but only when
    // it is pressed for that.
    return isDone || isHeld ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Returns whether there is a row to go to.
  bool _goDown(int count, {required bool isStation, required bool isAnimated}) {
    final last = _stations.length - 1;
    var row = max(0, min(_row + count, last));
    if (!isStation) {
      if (!_isInSight(_column)) _column = _metrics.timeAt(_time.goal);
      // There may be nothing to press in a row. So go further, or less far if
      // there is nothing any more.
      bool isEmpty() => row >= 0 && row <= last && _entryInSight(row) == null;
      final wanted = row;
      while (isEmpty()) {
        row += count.sign;
      }
      if (row < 0 || row > last) row = wanted;
      while (row != _row && isEmpty()) {
        row -= count.sign;
      }
    }
    if (row == _row) return false;
    setState(() => _row = row);
    if (!isStation) {
      final entry = _entryInSight(row)!;
      _program = entry.start;
      _bringIntoSight(entry, isAnimated: isAnimated);
    }

    final height = _metrics.rowHeight;
    final top = row * height;
    final viewport = _rows.controller.position.viewportDimension;
    if (top < _rows.goal) {
      _moveRows(top, isAnimated: isAnimated);
    } else if (top + height > _rows.goal + viewport) {
      _moveRows(top + height - viewport, isAnimated: isAnimated);
    }
    return true;
  }

  /// The program after the one the keyboard is on, or before it. If it is on none
  /// because nothing was in sight, the first one in that direction.
  GuideEntry? _neighbor(int step) {
    final entries = _entriesIn(_row);
    if (_focused case final focused?) {
      final next = entries.indexOf(focused) + step;
      return next < 0 ? null : entries.elementAtOrNull(next);
    }
    final edge = _metrics.timeAt(_time.goal);
    return _entryInSight(_row) ??
        (step < 0
            ? entries.lastWhereOrNull((entry) => entry.start.isBefore(edge))
            : entries.firstWhereOrNull((entry) => entry.start.isAfter(edge)));
  }

  /// To the next program, or the one before. There is always something to do: if
  /// no program is known there, the table moves on, and the stations are at its
  /// left end.
  bool _goAcross(int step, {required bool isAnimated}) {
    if (_neighbor(step) case final entry?) {
      _bringIntoSight(entry, isAnimated: isAnimated);
      setState(() {
        _program = entry.start;
        _column = _isInSight(entry.start)
            ? entry.start
            : _metrics.timeAt(_time.goal);
      });
      return true;
    }
    if (step < 0 &&
        _time.goal <= _time.controller.position.minScrollExtent + 1) {
      _stationFocus.requestFocus();
    } else {
      _moveTime(
        _time.goal + step * _metrics.timeWidth / 2,
        isAnimated: isAnimated,
      );
    }
    return true;
  }

  /// Not all of a long program: its title moves along anyway.
  void _bringIntoSight(GuideEntry entry, {required bool isAnimated}) {
    final left = _metrics.xOf(entry.start);
    final right = _metrics.xOf(entry.end);
    if (_inSight(entry) >= min(right - left, 160) - 1) return;
    final width = _metrics.timeWidth;
    _moveTime(
      left < _time.goal ? max(left, right - width) : min(left, right - width),
      isAnimated: isAnimated,
    );
  }
}

/// The current time behind the rows. What is on now has it in its own box.
class _NowLine extends ConsumerWidget {
  const _NowLine(this.table);

  final GridTable table;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IgnorePointer(
        child: GridStrip(
          position: table.position,
          children: [
            GridSlot(
              left: table.metrics.xOf(ref.watch(nowProvider)) - 1,
              width: 2,
              child: ColoredBox(color: FlowColors.of(context).live),
            ),
          ],
        ),
      );
}
