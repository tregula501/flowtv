import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells [position] how far the table goes sideways. The header and all rows go
/// by this one position, so that none of them can get out of step.
class GridExtent extends SingleChildRenderObjectWidget {
  const GridExtent({
    super.key,
    required this.position,
    required this.start,
    required this.end,
    required this.visible,
    required this.wanted,
    required super.child,
  });

  final ViewportOffset position;

  /// From where to where the table goes, and how much of it can be seen.
  final double start;
  final double end;
  final double visible;

  /// Where the table should stand. Asked each time it is laid out: when an hour
  /// gets another width, the same time is at another place.
  final ValueGetter<double> wanted;

  @override
  RenderGridExtent createRenderObject(BuildContext context) =>
      RenderGridExtent(this);

  @override
  void updateRenderObject(BuildContext context, RenderGridExtent renderObject) {
    renderObject
      .._widget = this
      ..markNeedsLayout();
  }
}

class RenderGridExtent extends RenderProxyBox {
  RenderGridExtent(this._widget);

  GridExtent _widget;

  @override
  void performLayout() {
    final GridExtent(:position, :start, :end, :visible, :wanted) = _widget;
    final last = max(start, end - visible);
    final correction = clampDouble(wanted(), start, last) - position.pixels;
    // Not for what gets lost between a place and its time.
    if (correction.abs() > 0.01) position.correctBy(correction);
    position.applyViewportDimension(visible);
    while (!position.applyContentDimensions(start, last)) {}
    super.performLayout();
  }
}

/// The place of a child in a [GridStrip]. It is as high as the strip.
class GridSlot extends ParentDataWidget<GridSlotData> {
  const GridSlot({
    super.key,
    required this.left,
    required this.width,
    this.textStart,
    required super.child,
  });

  final double left;
  final double width;

  /// Where the text of the child starts, if it must not be cut: what the left
  /// edge leaves of "11:30 PM" is another time. The child is not painted then.
  final double? textStart;

  @override
  void applyParentData(RenderObject renderObject) {
    final slot = renderObject.parentData! as GridSlotData;
    if (slot.left == left &&
        slot.width == width &&
        slot.textStart == textStart) {
      return;
    }
    slot
      ..left = left
      ..width = width
      ..textStart = textStart;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => GridStrip;
}

class GridSlotData extends ContainerBoxParentData<RenderBox> {
  double left = 0;
  double width = 0;
  double? textStart;
}

/// A part of the table that [position] moves sideways: the header, or a row.
///
/// Moving it only paints it at another place. Its children keep their size and
/// their picture, except for a [GridBlock] that an edge cuts.
class GridStrip extends MultiChildRenderObjectWidget {
  const GridStrip({super.key, required this.position, super.children});

  final ViewportOffset position;

  @override
  RenderGridStrip createRenderObject(BuildContext context) =>
      RenderGridStrip(position);

  @override
  void updateRenderObject(BuildContext context, RenderGridStrip renderObject) {
    renderObject
      ..position = position
      // [GridExtent] may correct the position in this frame. It cannot tell
      // anyone while a frame is made.
      ..markNeedsLayout();
  }
}

class RenderGridStrip extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, GridSlotData> {
  RenderGridStrip(this._position);

  /// How far a screen reader can go on to what is out of sight.
  static const _beyond = 300.0;

  ViewportOffset _position;
  set position(ViewportOffset value) {
    if (value == _position) return;
    if (attached) {
      _position.removeListener(_onMoved);
      value.addListener(_onMoved);
    }
    _position = value;
  }

  final _clip = LayerHandle<ClipRectLayer>();

  static GridSlotData _slotOf(RenderObject child) =>
      child.parentData! as GridSlotData;

  double _xOf(RenderObject child) => _slotOf(child).left - _position.pixels;

  bool _isInSight(RenderBox child) {
    final x = _xOf(child);
    return x < size.width && x + _slotOf(child).width > 0;
  }

  /// How much of [child] the left edge cuts off.
  double _cutOf(RenderBox child) =>
      _isInSight(child) ? max(0, -_xOf(child)) : 0;

  /// The room for the texts of [block]. The right edge just cuts them off, as
  /// long as there is no button behind them that has to stay in sight.
  double _roomOf(RenderGridBlock block) {
    final width = _slotOf(block).width;
    final end = block._widget.hasButton && _isInSight(block)
        ? min(width, size.width - _xOf(block))
        : width;
    return end - _cutOf(block);
  }

  void _onMoved() {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is! RenderGridBlock) continue;
      if (child._fits(_roomOf(child))) {
        child._cut = _cutOf(child);
      } else {
        markNeedsLayout();
      }
    }
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! GridSlotData) child.parentData = GridSlotData();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position.addListener(_onMoved);
  }

  @override
  void detach() {
    _position.removeListener(_onMoved);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final width = _slotOf(child).width;
      if (child is RenderGridBlock) {
        _layoutBlock(child, width);
      } else {
        child.layout(BoxConstraints.tight(Size(width, size.height)));
      }
    }
  }

  void _layoutBlock(RenderGridBlock block, double width) {
    final visible = _roomOf(block);
    // The least width is the room for its texts. It stays the same for as long
    // as they fit, and then there is nothing to do.
    void layout(double room) => block.layout(
          BoxConstraints(
            minWidth: room,
            maxWidth: width,
            minHeight: size.height,
            maxHeight: size.height,
          ),
          parentUsesSize: true,
        );

    layout(block._fits(visible) ? min(block._room!, width) : visible);
    // It may have got other texts just now.
    if (!block._fits(visible)) layout(visible);
    block._cut = _cutOf(block);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      _paintChildren,
      oldLayer: _clip.layer,
    );
  }

  @override
  bool paintsChild(RenderBox child) {
    final textStart = _slotOf(child).textStart;
    return _isInSight(child) &&
        (textStart == null || _xOf(child) + textStart >= 0);
  }

  void _paintChildren(PaintingContext context, Offset offset) {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (paintsChild(child)) {
        context.paintChild(child, offset + Offset(_xOf(child), 0));
      }
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (var child = lastChild; child != null; child = childBefore(child)) {
      final box = child;
      final isHit = result.addWithPaintOffset(
        offset: Offset(_xOf(box), 0),
        position: position,
        hitTest: (result, position) => box.hitTest(result, position: position),
      );
      if (isHit) return true;
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.translateByDouble(_xOf(child), 0, 0, 1);

  @override
  Rect describeApproximatePaintClip(RenderObject child) => Offset.zero & size;

  @override
  Rect describeSemanticsClip(RenderObject? child) =>
      Rect.fromLTRB(-_beyond, 0, size.width + _beyond, size.height);

  /// A screen reader has gone on to something that is out of sight.
  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (descendant != null) {
      final place = MatrixUtils.transformRect(
        descendant.getTransformTo(this),
        rect ?? descendant.semanticBounds,
      );
      final distance = place.left < 0
          ? place.left
          : max(0.0, min(place.left, place.right - size.width));
      if (distance != 0) {
        _position.moveTo(
          _position.pixels + distance,
          duration: duration,
          curve: curve,
        );
      }
    }
    super.showOnScreen(
      descendant: descendant,
      rect: rect,
      duration: duration,
      curve: curve,
    );
  }
}

/// How much of the width of a program is over. That much gets a line in [color]
/// at the bottom. At its end, the line in [lineColor] that goes through all rows
/// is only seen above and below the texts, or nobody could read them.
typedef GridNow = ({double elapsed, Color color, Color lineColor});

/// A program in a [GridStrip]. If the left edge cuts it, its box and its texts
/// start at the edge.
///
/// That happens while painting, because there is one of these in every row and
/// it changes with every step the table moves.
class GridBlock extends SingleChildRenderObjectWidget {
  const GridBlock({
    super.key,
    required this.fill,
    required this.border,
    this.now,
    required this.label,
    required this.isFocused,
    this.hasButton = false,
    required this.onTap,
    required this.onLongPress,
    required super.child,
  });

  final Color fill;
  final BorderSide border;

  /// Only for what is on now.
  final GridNow? now;

  /// What screen readers say instead of the texts.
  final String label;
  final bool isFocused;

  /// Whether [child] has something to press as well.
  final bool hasButton;

  /// For screen readers. The row takes care of everybody else.
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  RenderGridBlock createRenderObject(BuildContext context) =>
      RenderGridBlock(this);

  @override
  void updateRenderObject(BuildContext context, RenderGridBlock renderObject) {
    // The button changes the room for the texts.
    if (renderObject._widget.hasButton != hasButton) {
      renderObject.markNeedsLayout();
    }
    renderObject
      .._widget = this
      ..markNeedsPaint()
      ..markNeedsSemanticsUpdate();
  }
}

class RenderGridBlock extends RenderShiftedBox {
  RenderGridBlock(this._widget) : super(null);

  /// Half of the gap between two blocks.
  static const _margin = 1.0;
  static const _radius = Radius.circular(8);
  static const _elapsedHeight = 3.0;

  /// How much of the line for now is seen at the top and at the bottom. The texts
  /// begin after 14 pixels.
  static const _tickHeight = 8.0;

  GridBlock _widget;

  /// How wide the texts were allowed to be, and how wide they are.
  double? _room;
  double _textWidth = 0;

  /// Whether the texts would look the same if they had [room].
  bool _fits(double room) {
    final given = _room;
    if (given == null) return false;
    // Texts that take all of it may have been cut short.
    final isWhole = _textWidth < given - 0.01;
    return isWhole ? _textWidth <= room : (room - given).abs() < 0.01;
  }

  /// How much of the block the left edge cuts off.
  double _cutWidth = 0;
  set _cut(double value) {
    if (value == _cutWidth) return;
    _cutWidth = value;
    _shiftChild();
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  void _shiftChild() =>
      (child!.parentData! as BoxParentData).offset = Offset(_cutWidth, 0);

  Rect get _visible =>
      Rect.fromLTRB(min(_cutWidth, size.width), 0, size.width, size.height);

  @override
  bool get isRepaintBoundary => true;

  @override
  void performLayout() {
    size = constraints.biggest;
    final room = _room = constraints.minWidth;
    child!.layout(
      BoxConstraints(
        maxWidth: room,
        minHeight: size.height,
        maxHeight: size.height,
      ),
      parentUsesSize: true,
    );
    _textWidth = child!.size.width;
    _shiftChild();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = _visible.deflate(_margin).shift(offset);
    if (box.width <= 0) return;
    final canvas = context.canvas;
    final shape = RRect.fromRectAndRadius(box, _radius);
    canvas.drawRRect(shape, Paint()..color = _widget.fill);

    if (_widget.now case (:final elapsed, :final color, :final lineColor)) {
      final x = offset.dx + elapsed;
      final line = Paint()..color = lineColor;
      canvas
        ..save()
        ..clipRRect(shape)
        ..drawRect(Rect.fromLTWH(x - 1, box.top, 2, _tickHeight), line)
        ..drawRect(
          Rect.fromLTWH(x - 1, box.bottom - _tickHeight, 2, _tickHeight),
          line,
        )
        ..drawRect(
          Rect.fromLTRB(
            box.left,
            box.bottom - _elapsedHeight,
            max(box.left, x),
            box.bottom,
          ),
          Paint()..color = color,
        )
        ..restore();
    }
    final border = _widget.border;
    canvas.drawRRect(shape.deflate(border.width / 2), border.toPaint());
    super.paint(context, offset);
  }

  @override
  bool hitTestSelf(Offset position) => _visible.contains(position);

  @override
  Rect get semanticBounds => _visible;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true
      ..isButton = true
      ..isFocused = _widget.isFocused
      ..textDirection = TextDirection.ltr
      ..label = _widget.label
      ..onTap = _widget.onTap
      ..onLongPress = _widget.onLongPress;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_widget.hasButton) super.visitChildrenForSemantics(visitor);
  }
}
