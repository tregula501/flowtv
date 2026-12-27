import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../providers/player_provider.dart';

const _circleSize = 36.0;

/// Shown over the picture until there is one, with the reason if it takes long.
/// As high as the video.
class BufferingIndicator extends ConsumerWidget {
  const BufferingIndicator({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWaiting = ref.watch(
        playerControllerProvider.select((s) => s.isWaitingForConnection));
    return LayoutBuilder(
      builder: (context, constraints) => CustomSingleChildLayout(
        delegate: const _CircleInTheMiddle(),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: _circleSize,
                  child: CircularProgressIndicator(color: color),
                ),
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
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps the circle where it is when a text appears below it, unless the text
/// is so large that it needs more room.
class _CircleInTheMiddle extends SingleChildLayoutDelegate {
  const _CircleInTheMiddle();

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
        (size.width - childSize.width) / 2,
        max(
          0,
          min((size.height - _circleSize) / 2, size.height - childSize.height),
        ),
      );

  @override
  bool shouldRelayout(_CircleInTheMiddle oldDelegate) => false;
}
