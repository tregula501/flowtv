import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the list of channels is open next to the video in fullscreen.
class ChannelPanelNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;

  void close() => state = false;
}

final channelPanelOpenProvider =
    NotifierProvider<ChannelPanelNotifier, bool>(ChannelPanelNotifier.new);
