import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The start screen: what is on now, the user's channels, what comes later.
class TodayView extends ConsumerWidget {
  const TodayView({super.key, this.compact = false});

  /// Rows instead of cards, for phones.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
