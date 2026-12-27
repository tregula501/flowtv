import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Moves two scroll views, one inside the other, by dragging anywhere on them.
/// They must not have any [ScrollBehavior.dragDevices] themselves.
///
/// Scroll views can do that on their own, but then:
/// - the inner one is out of reach as long as the outer one still moves, so a
///   swipe down right after a swipe to the side does nothing;
/// - a mouse drags after two pixels already, and a click with a hand that is not
///   perfectly still opens nothing.
///
/// A finger moves one of them at a time, a mouse both.
class GridDrag extends StatefulWidget {
  const GridDrag({
    super.key,
    required this.horizontal,
    required this.vertical,
    required this.child,
  });

  final ScrollController horizontal;
  final ScrollController vertical;
  final Widget child;

  @override
  State<GridDrag> createState() => _GridDragState();
}

class _GridDragState extends State<GridDrag> {
  static final _notMouse = PointerDeviceKind.values.toSet()
    ..remove(PointerDeviceKind.mouse);

  /// Both end when something else moves the scroll view.
  final _holds = <Axis, ScrollHoldController>{};
  final _drags = <Axis, Drag>{};

  ScrollPosition? _positionOf(Axis axis) {
    final controller = switch (axis) {
      Axis.horizontal => widget.horizontal,
      Axis.vertical => widget.vertical,
    };
    return controller.hasClients ? controller.position : null;
  }

  void _down(List<Axis> axes) {
    for (final axis in axes) {
      final hold = _positionOf(axis)?.hold(() => _holds.remove(axis));
      if (hold != null) _holds[axis] = hold;
    }
  }

  void _start(List<Axis> axes, DragStartDetails details) {
    for (final axis in axes) {
      final position = _positionOf(axis);
      if (position == null) continue;
      if (position.physics.shouldAcceptUserOffset(position)) {
        _drags[axis] = position.drag(details, () => _drags.remove(axis));
      } else {
        _holds[axis]?.cancel();
      }
    }
  }

  void _update(List<Axis> axes, DragUpdateDetails details) {
    for (final axis in axes) {
      final delta = _only(axis, details.delta);
      _drags[axis]?.update(DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: delta,
        primaryDelta: delta.dx + delta.dy,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ));
    }
  }

  void _end(List<Axis> axes, DragEndDetails details) {
    for (final axis in axes) {
      final velocity = _only(axis, details.velocity.pixelsPerSecond);
      _drags[axis]?.end(DragEndDetails(
        velocity: Velocity(pixelsPerSecond: velocity),
        primaryVelocity: velocity.dx + velocity.dy,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ));
    }
  }

  void _cancel(List<Axis> axes) {
    for (final axis in axes) {
      _holds[axis]?.cancel();
      _drags[axis]?.cancel();
    }
  }

  static Offset _only(Axis axis, Offset offset) => switch (axis) {
        Axis.horizontal => Offset(offset.dx, 0),
        Axis.vertical => Offset(0, offset.dy),
      };

  GestureRecognizerFactory _recognizer<T extends DragGestureRecognizer>(
    T Function() create,
    List<Axis> axes,
  ) {
    final behavior = ScrollConfiguration.of(context);
    return GestureRecognizerFactoryWithHandlers<T>(
      create,
      (recognizer) => recognizer
        ..onDown = ((_) => _down(axes))
        ..onStart = ((details) => _start(axes, details))
        ..onUpdate = ((details) => _update(axes, details))
        ..onEnd = ((details) => _end(axes, details))
        ..onCancel = (() => _cancel(axes))
        ..velocityTrackerBuilder = behavior.velocityTrackerBuilder(context)
        ..multitouchDragStrategy = behavior.getMultitouchDragStrategy(context)
        ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        // Screen readers scroll the views themselves.
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        gestures: {
          HorizontalDragGestureRecognizer: _recognizer(
            () => HorizontalDragGestureRecognizer(supportedDevices: _notMouse),
            const [Axis.horizontal],
          ),
          VerticalDragGestureRecognizer: _recognizer(
            () => VerticalDragGestureRecognizer(supportedDevices: _notMouse),
            const [Axis.vertical],
          ),
          _MouseDragRecognizer: _recognizer(
            _MouseDragRecognizer.new,
            Axis.values,
          ),
        },
        child: widget.child,
      );
}

class _MouseDragRecognizer extends PanGestureRecognizer {
  _MouseDragRecognizer()
      : super(supportedDevices: const {PointerDeviceKind.mouse});

  /// How far a mouse may move during a click.
  static const _slop = 8.0;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved.abs() > _slop;
}
