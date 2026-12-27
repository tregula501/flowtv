import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the list of channels is open next to the video in fullscreen.
class ChannelPanelNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;

  /// Players call this when they go away, which may be with the whole app.
  void close() {
    if (ref.mounted) state = false;
  }
}

final channelPanelOpenProvider =
    NotifierProvider<ChannelPanelNotifier, bool>(ChannelPanelNotifier.new);
