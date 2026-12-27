import 'package:flutter/rendering.dart' show ViewportOffset;
import 'package:flutter/widgets.dart';

import 'grid_metrics.dart';

/// What all parts of the table go by: its measures, and how far it was moved.
@immutable
class GridTable {
  const GridTable({
    required this.metrics,
    required this.position,
    required this.left,
  });

  final GridMetrics metrics;
  final ViewportOffset position;

  /// Where the left edge is on the table, for building. [position] says the same,
  /// but when the table gets another size, only after everything is built.
  final ValueGetter<double> left;
}

/// For a part of the table that only builds what is near the visible hours: those
/// and one more on both sides. After it was moved by an hour it is built again.
mixin GridHours<T extends StatefulWidget> on State<T> {
  GridTable get table;

  /// A part of an hour. The rows take turns by it, or all of them would have to
  /// build their next program in the same frame.
  double get shift => 0;

  late ViewportOffset _position;

  /// As of the last build.
  late int _hour;

  int _hourAt(double x) => (x / table.metrics.hourWidth - shift).floor();

  /// The hours to build now.
  ({DateTime from, DateTime to}) hoursToBuild() {
    final GridMetrics(:origin, :timeWidth, :hourWidth) = table.metrics;
    _hour = _hourAt(table.left());
    final from = origin.add(
      Duration(minutes: ((_hour - 1 + shift) * Duration.minutesPerHour).round()),
    );
    final visible = (timeWidth / hourWidth).ceil();
    return (from: from, to: from.add(Duration(hours: visible + 3)));
  }

  @mustCallSuper
  void onMoved() {
    if (_hourAt(_position.pixels) != _hour) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _position = table.position..addListener(onMoved);
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_position == table.position) return;
    _position.removeListener(onMoved);
    _position = table.position..addListener(onMoved);
  }

  @override
  void dispose() {
    _position.removeListener(onMoved);
    super.dispose();
  }
}
