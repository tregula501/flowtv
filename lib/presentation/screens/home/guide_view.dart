import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The TV guide, as a part of the home page on every device.
class GuideView extends ConsumerWidget {
  const GuideView({super.key, this.compact = false});

  /// A list instead of a table, for phones.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
