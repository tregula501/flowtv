import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Moves the table of the guide sideways: by what fits on the screen, less one
/// hour, so that the eye finds something it knows.
///
/// The number itself means nothing. The table goes on for each step up and back
/// for each step down.
class GuideStepNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void earlier() => state--;

  void later() => state++;
}

final guideStepProvider =
    NotifierProvider<GuideStepNotifier, int>(GuideStepNotifier.new);

/// Where the table of the guide stands, for the buttons that move it.
typedef GuideStand = ({
  /// Whether it is where the chosen time has put it. False once the user has
  /// moved it.
  bool isAtChosenTime,

  /// Whether there is something in that direction.
  bool canGoEarlier,
  bool canGoLater,
});

/// Kept up to date by the table that is shown. Without one, nobody has moved
/// anything.
class GuideStandNotifier extends Notifier<GuideStand> {
  static const _unknown =
      (isAtChosenTime: true, canGoEarlier: true, canGoLater: true);

  Object? _table;

  @override
  GuideStand build() => _unknown;

  void report(Object table, GuideStand stand) {
    _table = table;
    if (stand != state) state = stand;
  }

  /// Not if another table has taken the place of this one.
  void leave(Object table) {
    if (!ref.mounted || _table != table) return;
    _table = null;
    if (state != _unknown) state = _unknown;
  }
}

final guideStandProvider =
    NotifierProvider<GuideStandNotifier, GuideStand>(GuideStandNotifier.new);
