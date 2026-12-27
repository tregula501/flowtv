import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Games and channels that match what the user is searching for.
class SearchResults extends ConsumerWidget {
  const SearchResults({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
