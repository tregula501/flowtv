import 'package:flutter/widgets.dart' show FocusNode;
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

/// Has the keyboard when a key has opened the list. Tab then goes on in there,
/// and all other keys still do what they do without the list.
final channelPanelFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode(debugLabel: 'Channel list', skipTraversal: true);
  ref.onDispose(node.dispose);
  return node;
});
