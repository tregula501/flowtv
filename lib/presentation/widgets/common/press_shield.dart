import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Swallows presses for a moment after it has appeared.
///
/// For the top of something that opens where the user has just clicked: the
/// second click of a double click was not meant for it.
class PressShield extends LeafRenderObjectWidget {
  const PressShield({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPressShield(clock.now());
}

class _RenderPressShield extends RenderBox {
  _RenderPressShield(this._since);

  final DateTime _since;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (clock.now().difference(_since) >= kDoubleTapTimeout) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
