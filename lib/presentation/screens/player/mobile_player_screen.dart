import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/themes/motion.dart';
import '../../../core/utils/logger.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/sport_event.dart';
import '../../../domain/services/event_names.dart' show isIdleSlot;
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_panel_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../../widgets/cast_button.dart';
import '../../widgets/cast_overlay.dart';
import '../../widgets/today/channel_panel.dart';
import '../../widgets/today/feed_bar.dart';
import '../../widgets/today/player_title.dart';
import '../../widgets/video_player_controls.dart';
import 'player_screen.dart' show PlayerStatus;

/// Mobile fullscreen player with swipe-to-switch-channel support
class MobilePlayerScreen extends ConsumerStatefulWidget {
  final Channel channel;
  final VoidCallback onBack;

  const MobilePlayerScreen({
    super.key,
    required this.channel,
    required this.onBack,
  });

  @override
  ConsumerState<MobilePlayerScreen> createState() => _MobilePlayerScreenState();
}

/// The top bar / bottom controls fade out after some seconds of inactivity;
/// tapping the video toggles them.
class _MobilePlayerScreenState extends ConsumerState<MobilePlayerScreen>
    with AutoHideControls {
  /// Name to show in the switch overlay (null = hidden)
  String? _switchOverlayText;

  /// Controls the fade-in / fade-out of the channel switch overlay
  double _switchOverlayOpacity = 0.0;

  /// Timer that auto-dismisses the overlay after 2 seconds
  Timer? _switchOverlayTimer;

  /// Live vertical drag offset for swipe-to-switch feedback: the video
  /// follows the finger (damped) and springs back on release.
  double _dragDy = 0;
  bool _dragging = false;
  static const double _dragMax = 240;
  static const double _dragSwitchDistance = 120;

  /// The height of the top bar, and of the bottom one if it has one line.
  static const double _barHeight = 64;

  @override
  void initState() {
    super.initState();
    // Fullscreen video: hide status/nav bars. Sticky so a swipe from the edge
    // peeks them temporarily and they re-hide on their own.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _switchOverlayTimer?.cancel();
    // Restore normal system bars for the rest of the app.
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  // ------------------------------------------------------------------
  // Channel switching
  // ------------------------------------------------------------------

  /// Go on (+1) or back (-1): through the events that are on while watching one
  /// of them, otherwise through the channels. Wraps around at the ends.
  void _switchChannel(int direction) {
    final onNow =
        ref.read(todayScheduleProvider).value?.onNow ?? const <SportEvent>[];
    final currentId = ref.read(currentEventProvider)?.id;
    final index = onNow.indexWhere((event) => event.id == currentId);
    if (index != -1 && onNow.length > 1) {
      final next = onNow[(index + direction) % onNow.length];
      openEvent(ref, next);
      _showSwitchOverlay(next.title);
      return;
    }

    final channel = _channelAfterCurrent(direction);
    if (channel == null) return;
    ref.read(watchControllerProvider).watch(channel);
    final event = eventOn(
      channel,
      ref.read(eventsByChannelProvider),
      ref.read(nowProvider),
    );
    final title = channelTitle(channel, event);
    _showSwitchOverlay(
      channel.channelNumber != null
          ? '${channel.channelNumber}  $title'
          : title,
    );
  }

  /// The next channel in [direction] that is not waiting for an event.
  Channel? _channelAfterCurrent(int direction) {
    // Use the same list the channel-list tab shows (respects search/filter)
    final channels = ref.read(searchedChannelsProvider);
    final currentId = ref.read(currentChannelProvider)?.id;
    final from = channels.indexWhere((c) => c.id == currentId);
    if (from == -1) return null;

    for (var steps = 1; steps < channels.length; steps++) {
      final channel = channels[(from + direction * steps) % channels.length];
      if (!isIdleSlot(channel.name)) return channel;
    }
    return null;
  }

  /// Display a brief overlay with what is on now, auto-hiding after 2 seconds
  /// with a fade-out animation.
  void _showSwitchOverlay(String title) {
    _switchOverlayTimer?.cancel();

    setState(() {
      _switchOverlayText = title;
      _switchOverlayOpacity = 1.0;
    });

    _switchOverlayTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _switchOverlayOpacity = 0.0);
      }
    });
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isListOpen = ref.watch(channelPanelOpenProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final Size(:width, :height) = constraints.biggest;
          final isLandscape = width > height;
          // The channel list comes up like a sheet or, where there is no height
          // to spare, at the side. The video makes room for it in one jump.
          final sideWidth = isListOpen && isLandscape
              ? min(
                  channelPanelWidth + MediaQuery.paddingOf(context).right,
                  width * 0.55,
                )
              : 0.0;
          final sheetHeight = isListOpen && !isLandscape ? height * 0.55 : 0.0;

          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                top: 0,
                right: sideWidth,
                bottom: sheetHeight,
                child: MediaQuery.removePadding(
                  context: context,
                  removeRight: isListOpen && isLandscape,
                  removeBottom: isListOpen && !isLandscape,
                  child: Consumer(
                    builder: (context, ref, _) => _buildPlayer(context, ref),
                  ),
                ),
              ),
              if (isListOpen)
                Positioned(
                  left: isLandscape ? null : 0,
                  top: isLandscape ? 0 : null,
                  right: 0,
                  bottom: 0,
                  width: isLandscape ? sideWidth : null,
                  height: isLandscape ? null : sheetHeight,
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: isLandscape,
                    removeTop: !isLandscape,
                    child: ClipRRect(
                      borderRadius: isLandscape
                          ? BorderRadius.zero
                          : const BorderRadius.vertical(
                              top: Radius.circular(16),
                            ),
                      child: keepsControls(child: const ChannelPanel()),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// The video with everything that lies over it.
  Widget _buildPlayer(BuildContext context, WidgetRef ref) {
    final channel = widget.channel;
    final playerNotifier = ref.read(playerControllerProvider.notifier);
    // Keep the video edge-to-edge (immersive) but offset the control overlays
    // so they clear system status bar / nav bar / cutouts on devices that
    // render edge-to-edge (Android 15+, foldables like ZFold6).
    final mediaPadding = MediaQuery.of(context).padding;

    // While casting, the overlay is the whole UI: never auto-hide the bars
    // (they hold the back and cast buttons).
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    // While the stream isn't delivering (spinner or error showing), keep the
    // controls pinned so the back button is always visible. A user staring
    // at a stalled stream shouldn't need to know that tapping reveals it.
    final streamNotUp = ref.watch(playerControllerProvider.select((s) =>
        s.isBuffering ||
        s.isPrebuffering ||
        s.isReconnecting ||
        s.error != null));
    final controlsShown = controlsVisible || isCasting || streamNotUp;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Video player: swipe up/down to switch channels,
        // tap to show/hide the control overlays.
        GestureDetector(
          // Opaque: with the default deferToChild behavior the detector
          // never fires during live playback, because the Texture inside
          // Video doesn't hit-test positively and taps/swipes fall through.
          behavior: HitTestBehavior.opaque,
          onTap: () {
            toggleControls();
            AppLogger.debug('Player controls: toggle -> $controlsVisible');
          },
          onVerticalDragStart: (_) => setState(() => _dragging = true),
          onVerticalDragUpdate: (details) => setState(() => _dragDy =
              (_dragDy + details.delta.dy).clamp(-_dragMax, _dragMax)),
          onVerticalDragCancel: () => setState(() {
            _dragging = false;
            _dragDy = 0;
          }),
          onVerticalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            final distance = _dragDy;
            setState(() {
              _dragging = false;
              _dragDy = 0;
            });
            // A flick (velocity) or a deliberate long drag (distance)
            // both switch; finger up = next channel.
            if (velocity < -300 || distance < -_dragSwitchDistance) {
              _switchChannel(1);
            } else if (velocity > 300 || distance > _dragSwitchDistance) {
              _switchChannel(-1);
            }
          },
          // Follows the finger with a damped offset + subtle dim while
          // dragging (duration zero), then springs back on release.
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: _dragDy),
            duration: _dragging || context.reduceMotion
                ? Duration.zero
                : MotionTokens.base,
            curve: MotionTokens.standard,
            builder: (context, dy, child) => Transform.translate(
              offset: Offset(0, dy * 0.35),
              child: Opacity(
                opacity: 1.0 - (dy.abs() / _dragMax) * 0.3,
                child: child,
              ),
            ),
            child: Video(
              controller: playerNotifier.videoController,
              controls: NoVideoControls,
              fit: BoxFit.contain,
              fill: Colors.black,
              filterQuality: FilterQuality.low,
            ),
          ),
        ),

        // Channel switch overlay: semi-transparent bar at the top
        if (_switchOverlayText != null)
          Positioned(
            top: mediaPadding.top + _barHeight + 8,
            left: mediaPadding.left,
            right: mediaPadding.right,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _switchOverlayOpacity,
                duration: context.reduceMotion
                    ? Duration.zero
                    : MotionTokens.slow,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _switchOverlayText!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),

        // Cast overlay: replaces the (stopped) local video while a cast
        // session is active. Opaque, so it also blocks the tap/swipe
        // gestures on the video underneath from restarting local playback.
        Positioned.fill(
          // IgnorePointer when not casting: this layer sits above the
          // video's tap/swipe GestureDetector and must never swallow its
          // events while invisible.
          child: IgnorePointer(
            ignoring: !isCasting,
            child: AnimatedSwitcher(
              duration:
                  context.reduceMotion ? Duration.zero : MotionTokens.fast,
              child: isCasting
                  ? _buildCastOverlay(ref, channel, mediaPadding)
                  : const SizedBox.shrink(key: ValueKey('no-cast')),
            ),
          ),
        ),

        // Fade out with the rest of the controls after inactivity.
        _FadingBar(
          isShown: controlsShown,
          alignment: Alignment.topCenter,
          child: keepsControls(child: _TopBar(onBack: widget.onBack)),
        ),
        _FadingBar(
          isShown: controlsShown,
          alignment: Alignment.bottomCenter,
          child: keepsControls(child: const _BottomBar()),
        ),

        // Over the bars: on a small screen they come close to each other,
        // and the button to try again has to stay free.
        if (!isCasting) const PlayerStatus(),
      ],
    );
  }

  Widget _buildCastOverlay(
    WidgetRef ref,
    Channel channel,
    EdgeInsets mediaPadding,
  ) {
    final castState = ref.watch(castControllerProvider);
    return CastOverlay(
      key: const ValueKey('cast'),
      deviceName: castState.connectedDevice?.name ?? '',
      playbackState: castState.playbackState,
      failure: castState.failure,
      padding: mediaPadding +
          const EdgeInsets.only(top: _barHeight, bottom: _barHeight),
      onRetry: () => ref.read(watchControllerProvider).watch(channel),
      onStop: () => ref.read(watchControllerProvider).bringBack(),
    );
  }
}

/// A bar over the video at one of its edges.
class _FadingBar extends StatelessWidget {
  const _FadingBar({
    required this.isShown,
    required this.alignment,
    required this.child,
  });

  final bool isShown;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: IgnorePointer(
        ignoring: !isShown,
        child: ExcludeFocus(
          excluding: !isShown,
          child: AnimatedOpacity(
            opacity: isShown ? 1.0 : 0.0,
            duration: context.reduceMotion ? Duration.zero : MotionTokens.base,
            child: ColoredBox(
              color: overVideoShade,
              child: SafeArea(
                top: alignment.y < 0,
                bottom: alignment.y > 0,
                child: PlayerButtonTheme(overVideo: true, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Back button, title, star, and cast button.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: AppLocalizations.of(context)!.closePlayer,
            onPressed: onBack,
          ),
          const SizedBox(width: 4),
          const Expanded(child: PlayerTitle(overVideo: true)),
          const FavoriteButton(),
          const CastButton(),
        ],
      ),
    );
  }
}

/// The buttons on one line or, on a narrow screen, with the ones that have a
/// label on a line of their own.
class _BottomBar extends ConsumerWidget {
  const _BottomBar();

  static const _minWidthForOneLine = 560.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Local-player controls are meaningless while casting: play/pause here
    // would reopen the stream locally and steal the IPTV connection slot from
    // the cast proxy.
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    final hasPrevious =
        ref.watch(previousChannelProvider.select((channel) => channel != null));
    final hasMoreFeeds = ref.watch(
      currentEventProvider.select((event) => (event?.feeds.length ?? 0) > 1),
    );

    final local = [
      if (!isCasting) ...const [
        PlayPauseButton(),
        RefreshButton(isSilent: true),
        MuteButton(),
      ],
    ];

    return Padding(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= _minWidthForOneLine) {
            return Row(
              spacing: 8,
              children: [
                ...local,
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    // Or the bar would be as high as the screen.
                    heightFactor: 1,
                    child: hasPrevious ? const PreviousChannelButton() : null,
                  ),
                ),
                if (hasMoreFeeds)
                  ConstrainedBox(
                    constraints:
                        BoxConstraints(maxWidth: constraints.maxWidth * 0.4),
                    child: const NextFeedButton(),
                  ),
                const ChannelListButton(showLabel: false),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasPrevious || hasMoreFeeds)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    if (hasPrevious) const PreviousChannelButton(),
                    if (hasMoreFeeds) const NextFeedButton(),
                  ],
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ...local,
                  const ChannelListButton(showLabel: false),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
