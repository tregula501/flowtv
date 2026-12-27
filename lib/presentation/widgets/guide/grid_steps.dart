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
