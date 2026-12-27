import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The guide as a table: a row for each station, time from left to right.
class GuideGrid extends ConsumerStatefulWidget {
  const GuideGrid({super.key});

  @override
  ConsumerState<GuideGrid> createState() => _GuideGridState();
}

class _GuideGridState extends ConsumerState<GuideGrid> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
