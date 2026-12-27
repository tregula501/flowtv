import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

/// An item of a list: the name of its section, and what tells it apart there.
typedef ListItem = (Object section, Object id);

/// Items in rows of the same height, maybe below a heading.
@immutable
class ListSection {
  const ListSection(
    this.name,
    this.ids, {
    this.above = 0,
    this.columns = 1,
    this.columnWidth = double.infinity,
    required this.rowHeight,
    this.gap = 0,
  });

  /// As [delegate] places the items on a page that is [width] wide, with a
  /// [margin] on both sides.
  factory ListSection.grid(
    Object name,
    List<Object> ids, {
    double above = 0,
    required SliverGridDelegate delegate,
    required double width,
  }) {
    final grid = delegate.getLayout(SliverConstraints(
      axisDirection: AxisDirection.down,
      growthDirection: GrowthDirection.forward,
      userScrollDirection: ScrollDirection.idle,
      scrollOffset: 0,
      precedingScrollExtent: 0,
      overlap: 0,
      remainingPaintExtent: 0,
      crossAxisExtent: max(0, width - 2 * margin),
      crossAxisDirection: AxisDirection.right,
      viewportMainAxisExtent: 0,
      remainingCacheExtent: 0,
      cacheOrigin: 0,
    )) as SliverGridRegularTileLayout;
    return ListSection(
      name,
      ids,
      above: above,
      columns: grid.crossAxisCount,
      columnWidth: grid.crossAxisStride,
      rowHeight: grid.childMainAxisExtent,
      gap: grid.mainAxisStride - grid.childMainAxisExtent,
    );
  }

  /// At the sides of every grid.
  static const margin = 16.0;

  final Object name;
  final List<Object> ids;

  /// The height of what comes before the first row.
  final double above;
  final int columns;

  /// With the gap after it.
  final double columnWidth;
  final double rowHeight;

  /// Between two rows.
  final double gap;

  double get height => ids.isEmpty
      ? above
      : above + (ids.length / columns).ceil() * (rowHeight + gap) - gap;

  double _topOf(int index) => above + index ~/ columns * (rowHeight + gap);

  bool _hasShapeOf(ListSection other) =>
      name == other.name &&
      ids.length == other.ids.length &&
      above == other.above &&
      columns == other.columns &&
      rowHeight == other.rowHeight &&
      gap == other.gap;
}

/// Where the items of a list are. Told from their number and size alone: most
/// of them have never been built.
@immutable
class ListLayout {
  const ListLayout(this.sections, {this.pinned = 0, this.below = 0});

  final List<ListSection> sections;

  /// How much of the top is always covered.
  final double pinned;

  /// The height of what comes after the last row.
  final double below;

  double get height => sections.map((section) => section.height).sum + below;

  /// Null if [item] is not in the list.
  ({double top, double height})? placeOf(ListItem item) {
    var top = 0.0;
    for (final section in sections) {
      if (section.name == item.$1) {
        final index = section.ids.indexOf(item.$2);
        return index == -1
            ? null
            : (top: top + section._topOf(index), height: section.rowHeight);
      }
      top += section.height;
    }
    return null;
  }

  /// The items whose rows begin between [from] and [to].
  Iterable<ListItem> _itemsBetween(double from, double to) sync* {
    var top = 0.0;
    for (final section in sections) {
      final stride = section.rowHeight + section.gap;
      final row = ((from - top - section.above) / stride).ceil();
      for (var i = max(0, row) * section.columns;
          i < section.ids.length && top + section._topOf(i) < to;
          i++) {
        yield (section.name, section.ids[i]);
      }
      top += section.height;
    }
  }

  /// What is at [place], from the top left corner of the list.
  ListItem? _itemAt(Offset place) {
    var top = 0.0;
    for (final section in sections) {
      final y = place.dy - top - section.above;
      if (y >= 0 && y < section.height - section.above) {
        final row = y ~/ (section.rowHeight + section.gap);
        final column = min(
          max(0.0, place.dx - ListSection.margin) ~/ section.columnWidth,
          section.columns - 1,
        );
        final index = row * section.columns + column;
        final id = section.ids.elementAtOrNull(index);
        return id == null ? null : (section.name, id);
      }
      top += section.height;
    }
    return null;
  }

  /// Whether at most the order of the items is another one.
  bool _hasShapeOf(ListLayout other) =>
      sections.length == other.sections.length &&
      sections.indexed.every((s) => s.$2._hasShapeOf(other.sections[s.$1]));

  bool _isLike(ListLayout other) =>
      _hasShapeOf(other) &&
      sections.indexed
          .every((s) => listEquals(s.$2.ids, other.sections[s.$1].ids));
}

/// Where the user is in a list.
///
/// When the player opens or closes, or the device is turned, the list gets
/// other columns, and something else is at the same offset. So one item stays
/// at its height on the screen: the one that was pressed, or else the one that
/// is playing, or else the first one in sight. It is the same one until the
/// user scrolls, so that whoever drags the edge of the player back and forth
/// ends where it began.
class ListPlace {
  double _offset = 0;
  double get offset => _offset;

  /// As the user has seen it last.
  ListLayout? _layout;
  double _viewport = 0;

  /// Always one of [_layout].
  ListItem? _pressed;

  /// What is playing, or was until the player was closed.
  Set<ListItem> _playing = const {};

  /// What stays at [top] of the viewport, if there is room for that.
  ({ListItem item, double top})? _anchor;

  /// The list was scrolled to [offset].
  void scrollTo(double offset) {
    // What gets lost between two ways to tell the same place.
    if ((offset - _offset).abs() < 0.01) return;
    _offset = offset;
    _pressed = _anchor = null;
  }

  /// A finger or a mouse button went down at [place] of the viewport.
  void press(Offset place) {
    final layout = _layout;
    if (layout == null || place.dy < layout.pinned) return;
    final item = layout._itemAt(place.translate(0, _offset));
    if (item == null || item == _pressed) return;
    _pressed = item;
    _anchor = null;
  }

  void play(Set<ListItem> items) {
    if (items.isEmpty || setEquals(items, _playing)) return;
    _playing = items;
    // It was opened with the keyboard, or somewhere else.
    if (_pressed == null) _anchor = null;
  }

  /// The order was changed on purpose, and no item is to be followed.
  void forget() => _layout = _pressed = _anchor = null;

  void startAtTop() {
    forget();
    _offset = 0;
  }

  /// The list has other rows now, but nobody moves it.
  void stay(ListLayout layout, {required double viewport}) {
    if (_layout case final before? when !layout._isLike(before)) forget();
    _layout = layout;
    _viewport = viewport;
  }

  /// The list has other rows now. Goes to where the same is in sight.
  void follow(ListLayout layout, {required double viewport}) {
    final before = _layout;
    if (before != null && !layout._isLike(before)) {
      // When it comes back, the user is no longer looking at it.
      if (_pressed case final item? when layout.placeOf(item) == null) {
        _pressed = null;
      }
      if (_anchor == null || layout.placeOf(_anchor!.item) == null) {
        // If only the order is another one, there is nothing to make up for.
        final item =
            layout._hasShapeOf(before) ? null : _choose(before, layout);
        _anchor = item == null
            ? null
            : (item: item, top: before.placeOf(item)!.top - _offset);
      }
      if (_anchor case (:final item, :final top)?) {
        final place = layout.placeOf(item)!;
        _offset = clampDouble(
          place.top - min(top, viewport - place.height),
          0,
          max(0, layout.height - viewport),
        );
      }
    }
    _layout = layout;
    _viewport = viewport;
  }

  ListItem? _choose(ListLayout before, ListLayout layout) {
    bool isThere(ListItem item) => layout.placeOf(item) != null;
    bool isInSight(ListItem item) {
      final place = before.placeOf(item);
      return place != null &&
          place.top > _offset + before.pinned - 1 &&
          place.top + place.height < _offset + _viewport + 1;
    }

    if (_pressed != null) return _pressed;
    final playing =
        _playing.firstWhereOrNull((item) => isInSight(item) && isThere(item));
    if (playing != null) return playing;
    // Whoever is at the top wants to see what comes first.
    if (_offset <= 0) return null;
    return before
        ._itemsBetween(_offset + before.pinned, _offset + _viewport)
        .firstWhereOrNull(isThere);
  }
}
