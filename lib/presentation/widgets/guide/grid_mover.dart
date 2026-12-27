import 'dart:async';

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/motion.dart';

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

/// Where the user has left the table, for when it comes back after the video was
/// in fullscreen.
class GridPlace {
  /// The time at the left edge. Null as long as the table is where the chosen
  /// time has put it.
  DateTime? left;

  /// The time that was chosen then.
  DateTime? chosen;

  /// How far the stations were scrolled, and which ones.
  double top = 0;
  int? playlistId;
  String? filter;
}

final gridPlaceProvider = Provider((ref) => GridPlace());
