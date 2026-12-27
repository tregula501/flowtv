import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/channel_provider.dart';
import 'list_place.dart';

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
    final before = _controller;
    final position =
        before != null && before.hasClients ? before.position : null;
    // Not always told by the listener: the list may have got shorter.
    if (position != null) _place.scrollTo(position.pixels);

    if (widget.layout?.call(constraints.maxWidth) case final layout?) {
      _play();
      final offset = _place.offset;
      _place.follow(layout, viewport: constraints.maxHeight);
      if (_place.offset != offset) {
        position?.correctBy(_place.offset - position.pixels);
      }
    }
    if (before != null) return before;
    final controller = _controller = ScrollController(
      initialScrollOffset: _place.offset,
      keepScrollOffset: false,
    );
    return controller..addListener(() => _place.scrollTo(controller.offset));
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
