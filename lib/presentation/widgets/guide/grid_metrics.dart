import 'dart:math';

import 'package:flutter/material.dart';

import '../today/event_card.dart' show cardLineHeight;

/// The measures of the table, and where on it a time is.
///
/// Places go by real time from [origin] on, not by the clock: in the night the
/// clocks change, an hour is as wide as any other.
@immutable
class GridMetrics {
  const GridMetrics({
    required this.origin,
    required this.stationWidth,
    required this.timeWidth,
    required this.hourWidth,
    required this.headerHeight,
    required this.rowHeight,
  });

  /// For a table that is [width] wide.
  factory GridMetrics.of(
    BuildContext context, {
    required double width,
    required DateTime origin,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    double growth(double fontSize) =>
        max(0, scaler.scale(fontSize) - fontSize) * cardLineHeight;
    final stationWidth = stationWidthIn(width);
    return GridMetrics(
      origin: origin,
      stationWidth: stationWidth,
      timeWidth: max(0, width - stationWidth),
      hourWidth: width < 900 ? 220 : 260,
      headerHeight: 36 + growth(13),
      rowHeight: 64 + growth(14) + growth(12),
    );
  }

  /// How wide the column of the stations is in a table that is [width] wide.
  static double stationWidthIn(double width) => width < 700 ? 112 : 188;

  /// The place 0. The table goes on to the left of it.
  final DateTime origin;

  final double stationWidth;

  /// Of the part that shows the programs.
  final double timeWidth;
  final double hourWidth;
  final double headerHeight;
  final double rowHeight;

  double xOf(DateTime time) =>
      time.difference(origin).inMicroseconds /
      Duration.microsecondsPerHour *
      hourWidth;

  DateTime timeAt(double x) => origin.add(Duration(
        microseconds: (x / hourWidth * Duration.microsecondsPerHour).round(),
      ));
}

/// How wide [text] is on one line, in the text size of the user.
double textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
