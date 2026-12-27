import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/motion.dart';
import '../../providers/channel_provider.dart';
import '../today/feed_bar.dart' show DoubleClickFilter;
import 'list_place.dart';

/// Goes up when the page that is open is pressed again, in the sidebar or in the
/// bar at the bottom. Its list goes to the top then.
class PageTopNotifier extends Notifier<int> {
  final _clicks = DoubleClickFilter();

  @override
  int build() => 0;

  /// To be told about every press of a page, or a double click on another one
  /// would count as well.
  void press({required bool isOpen}) {
    if (_clicks.accepts() && isOpen) state++;
  }
}

final pageTopProvider =
    NotifierProvider<PageTopNotifier, int>(PageTopNotifier.new);

/// A list that keeps its [ListPlace], also while it is not on the screen.
class AnchoredList extends ConsumerStatefulWidget {
  /// Each [id] has a place of its own, which lasts as long as the page.
  AnchoredList({
    required this.id,
    this.place,
    this.layout,
    this.playing,
    required this.child,
  }) : super(key: ValueKey(id));

  final String id;

  /// Only if something else goes by it as well.
  final ListPlace? place;

  /// For a width. Without it, only the offset is kept.
  final ListLayout Function(double width)? layout;

  /// Which items show what is playing right now.
  final Set<ListItem> Function()? playing;

  /// Has to be the primary scroll view. Nothing in it is built again when only
  /// the width changes.
  final Widget child;

  @override
  ConsumerState<AnchoredList> createState() => _AnchoredListState();
}

class _AnchoredListState extends ConsumerState<AnchoredList> {
  late final ListPlace _place = widget.place ?? _findPlace();
  ScrollController? _controller;

  ListPlace _findPlace() {
    final storage = PageStorage.of(context);
    final known = storage.readState(context, identifier: widget.id);
    if (known is ListPlace) return known;
    final place = ListPlace();
    storage.writeState(context, place, identifier: widget.id);
    return place;
  }

  void _play() {
    if (widget.playing case final playing?) _place.play(playing());
  }

  /// Before the list is laid out, so that it is right in the same frame.
  ScrollController _arrange(BoxConstraints constraints) {
    final known = _controller;
    final position = known?.positions.singleOrNull;
    // Not always told by the listener: the list may have got shorter.
    if (position != null) _place.scrollTo(position.pixels);

    if (widget.layout?.call(constraints.maxWidth) case final layout?) {
      _play();
      final offset = _place.offset;
      _place.follow(layout, viewport: constraints.maxHeight);
      if (_place.offset != offset) {
        position
          ?..correctBy(_place.offset - position.pixels)
          // Or the list is not laid out again if only its items are others.
          ..notifyListeners();
      }
    }
    if (known != null) return known;
    final controller = _controller = ScrollController(
      initialScrollOffset: _place.offset,
      keepScrollOffset: false,
    );
    return controller..addListener(() => _place.scrollTo(controller.offset));
  }

  void _goToTop() {
    final position = _controller?.positions.singleOrNull;
    if (position == null) return;
    if (context.reduceMotion) {
      position.jumpTo(0);
      return;
    }
    // Only the end of a long way is shown. All of it would have to be built.
    final screen = position.viewportDimension;
    if (position.pixels > 2 * screen) position.jumpTo(screen);
    position.animateTo(
      0,
      duration: MotionTokens.emphasized,
      curve: MotionTokens.exit,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Once the player is closed, it is too late to ask.
    ref.listen(currentChannelProvider, (_, _) => _play());
    ref.listen(pageTopProvider, (_, _) => _goToTop());
    return Listener(
      onPointerDown: (event) => _place.press(event.localPosition),
      child: LayoutBuilder(
        builder: (context, constraints) => PrimaryScrollController(
          controller: _arrange(constraints),
          child: widget.child,
        ),
      ),
    );
  }
}
