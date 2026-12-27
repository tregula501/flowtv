import 'package:flutter/gestures.dart';

/// Whether [event] comes from a mouse.
///
/// A finger "hovers" as well: when it comes down in another place than where it
/// was lifted, the engine reports a movement in between, and [MouseRegion.onHover]
/// passes it on.
bool isFromMouse(PointerEvent event) => event.kind == PointerDeviceKind.mouse;
