import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../providers/player_provider.dart';

/// Shown over the picture until there is one, with the reason if it takes long.
class BufferingIndicator extends ConsumerWidget {
  const BufferingIndicator({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWaiting = ref.watch(
        playerControllerProvider.select((s) => s.isWaitingForConnection));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(color: color),
        if (isWaiting)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Text(
              AppLocalizations.of(context)!.waitingForConnection,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
      ],
    );
  }
}
