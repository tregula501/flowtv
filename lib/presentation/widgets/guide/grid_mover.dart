import 'dart:async';

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/motion.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/guide.dart';
import '../common/list_place.dart';

/// Scrolls a view, and knows where it will be in the end. Whoever presses "Later"
/// twice wants to go twice as far, even if the first time is still under way.
class GridMover {
  GridMover({double initial = 0, this.onStopped})
      : controller = ScrollController(
          initialScrollOffset: initial,
          keepScrollOffset: false,
        );

  final ScrollController controller;

  /// Called when an animation has ended, also if the user has stopped it on the
  /// way.
  final VoidCallback? onStopped;

  double? _goal;
  int _moves = 0;

  bool get isMoving => _goal != null;

  /// Where the view will be, which is where it is unless [isMoving].
  double get goal => _goal ?? controller.offset;

  /// Go to [target], or as far as possible.
  void moveTo(double target, {required bool isAnimated}) {
    final position = controller.position;
    final end = clampDouble(
      target,
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final move = ++_moves;
    if (!isAnimated || (end - position.pixels).abs() < 1) {
      _goal = null;
      position.jumpTo(end);
      return;
    }
    _goal = end;
    unawaited(() async {
      await position.animateTo(
        end,
        duration: MotionTokens.emphasized,
        curve: MotionTokens.exit,
      );
      if (move != _moves) return;
      _goal = null;
      onStopped?.call();
    }());
  }
}

/// Where the user has left the guide, for when it comes back after the video was
/// in fullscreen, or as a list instead of a table.
class GridPlace {
  /// The time at the left edge. Null as long as the table is where the chosen
  /// time has put it.
  DateTime? left;

  /// The time that was chosen then.
  DateTime? chosen;

  final _rows = <(int?, String?), ListPlace>{};

  /// How far the stations were scrolled. Each filter of each playlist has a place
  /// of its own.
  ListPlace rowsOf(int? playlistId, String? filter) =>
      _rows.putIfAbsent((playlistId, filter), ListPlace.new);
}

/// The rows of the guide, the same for the table and the list. The [header] of
/// the table covers its first pixels.
ListLayout guideRows(
  List<GuideStation> stations, {
  double header = 0,
  required double rowHeight,
}) =>
    ListLayout(
      [
        ListSection(
          _stations,
          [for (final station in stations) station.guideId],
          above: header,
          rowHeight: rowHeight,
        ),
      ],
      pinned: header,
    );

/// Those of [guideRows] that show [channel].
Set<ListItem> rowsWith(Channel? channel, List<GuideStation> stations) => {
      for (final station in stations)
        if (station.channels.any((other) => other.id == channel?.id))
          (_stations, station.guideId),
    };

const _stations = 'stations';

final gridPlaceProvider = Provider((ref) => GridPlace());
