import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../providers/player_provider.dart';

/// Shown over the picture until there is one, with the reason if it takes long.
/// As high as the video.
class BufferingIndicator extends ConsumerWidget {
  const BufferingIndicator({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWaiting = ref.watch(
        playerControllerProvider.select((s) => s.isWaitingForConnection));
    return Column(
      children: [
        const Spacer(),
        CircularProgressIndicator(color: color),
        // Hangs below the middle, so that the circle stays where it is.
        Expanded(
          child: !isWaiting
              ? const SizedBox.shrink()
              : LayoutBuilder(
                  builder: (context, constraints) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: Container(
                      constraints:
                          BoxConstraints(maxWidth: constraints.maxWidth),
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                      child: Text(
                        AppLocalizations.of(context)!.waitingForConnection,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
