import 'dart:io';
import 'dart:ui' as ui;

import 'package:flowtv/core/themes/app_theme.dart';
import 'package:flowtv/core/themes/flow_colors.dart';
import 'package:flowtv/presentation/widgets/common/flow_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Where the logo has color, on a grid of 54 by 54.
  Future<Set<(int, int)>> drawn(WidgetTester tester) async {
    final painter = tester
        .widget<CustomPaint>(find.descendant(
            of: find.byType(FlowLogo), matching: find.byType(CustomPaint)))
        .painter!;
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), const Size.square(216));
    final image = await recorder.endRecording().toImage(216, 216);
    final bytes = (await image.toByteData())!;
    image.dispose();
    return {
      for (var x = 0; x < 54; x++)
        for (var y = 0; y < 54; y++)
          if (bytes.getUint8(((y * 4 + 2) * 216 + x * 4 + 2) * 4 + 3) > 127)
            (x, y),
    };
  }

  /// The same for the shapes of the file, all of which are absolute.
  Set<(int, int)> inFile() {
    final path = Path();
    final svg = File('design/flowtv-mark.svg').readAsStringSync();
    for (final shape in RegExp(r'<path d="([^"]+)"').allMatches(svg)) {
      var x = 0.0, y = 0.0;
      for (final part in RegExp(r'([MLHVCZ])([^MLHVCZ]*)').allMatches(shape[1]!)) {
        final n = [
          for (final number in RegExp(r'[\d.]+').allMatches(part[2]!))
            double.parse(number[0]!),
        ];
        switch (part[1]) {
          case 'M':
            path.moveTo(x = n[0], y = n[1]);
          case 'L':
            path.lineTo(x = n[0], y = n[1]);
          case 'H':
            path.lineTo(x = n[0], y);
          case 'V':
            path.lineTo(x, y = n[0]);
          case 'C':
            path.cubicTo(n[0], n[1], n[2], n[3], x = n[4], y = n[5]);
          case 'Z':
            path.close();
        }
      }
    }
    return {
      for (var x = 0; x < 54; x++)
        for (var y = 0; y < 54; y++)
          // The middle of the pixel that is looked at above
          if (path.contains(Offset(x * 2 + 1.25 - 4, y * 2 + 1.25))) (x, y),
    };
  }

  for (final (theme, color) in [
    (AppTheme.darkTheme, FlowColors.dark.accent),
    (AppTheme.lightTheme, FlowColors.light.accent),
  ]) {
    testWidgets('the logo in the ${theme.brightness.name} theme',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: const Center(child: FlowLogo(size: 40)),
      ));
      expect(tester.getSize(find.byType(FlowLogo)), const Size.square(40));
      expect(find.byType(FlowLogo), paints..path(color: color));
    });
  }

  testWidgets('the app draws the same logo as the icons are made of',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(child: FlowLogo())));
    final file = inFile();
    expect(file.length, greaterThan(1000));
    final app = (await tester.runAsync(() => drawn(tester)))!;
    // Points right on an edge may fall on either side.
    expect(app.difference(file).length + file.difference(app).length,
        lessThan(20));
  });
}
