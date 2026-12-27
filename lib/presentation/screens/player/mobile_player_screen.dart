import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/themes/motion.dart';
import '../../../core/utils/logger.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/watch_controller.dart';
import '../../widgets/buffering_indicator.dart';
import '../../widgets/cast_device_sheet.dart';
import '../../widgets/cast_overlay.dart';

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

class _MobilePlayerScreenState extends ConsumerState<MobilePlayerScreen> {
  /// Channel name to show in the switch overlay (null = hidden)
  String? _switchOverlayText;

  /// Controls the fade-in / fade-out of the channel switch overlay
  double _switchOverlayOpacity = 0.0;

  /// Timer that auto-dismisses the overlay after 2 seconds
  Timer? _switchOverlayTimer;

  /// Whether the top bar / bottom controls are shown. They fade out after
  /// [_controlsHideDelay] of inactivity; tapping the video toggles them.
  bool _controlsVisible = true;
  Timer? _controlsHideTimer;
  static const _controlsHideDelay = Duration(seconds: 3);

  /// Live vertical drag offset for swipe-to-switch feedback: the video
  /// follows the finger (damped) and springs back on release.
  double _dragDy = 0;
  bool _dragging = false;
  static const double _dragMax = 240;
  static const double _dragSwitchDistance = 120;

  @override
  void initState() {
    super.initState();
    _scheduleControlsHide();
    // Fullscreen video: hide status/nav bars. Sticky so a swipe from the edge
    // peeks them temporarily and they re-hide on their own.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _switchOverlayTimer?.cancel();
    _controlsHideTimer?.cancel();
    // Restore normal system bars for the rest of the app.
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  void _scheduleControlsHide() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = Timer(_controlsHideDelay, () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  /// Tap on the video: toggle control visibility.
  void _toggleControls() {
    AppLogger.debug('Player controls: toggle -> ${!_controlsVisible}');
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleControlsHide();
  }

  /// Any control interaction: keep controls up and restart the hide timer.
  void _bumpControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleControlsHide();
  }

  // ------------------------------------------------------------------
  // Channel switching
  // ------------------------------------------------------------------

  /// Switch to the next (+1) or previous (-1) channel in the list.
  void _switchChannel(int direction) {
    final currentChannel = ref.read(currentChannelProvider);
    if (currentChannel == null) return;

    // Use the same list the channel-list tab shows (respects search/filter)
    final channels = ref.read(searchedChannelsProvider);
    if (channels.isEmpty) return;

    final currentIndex = channels.indexWhere((c) => c.id == currentChannel.id);
    if (currentIndex == -1) return;

    // Wrap around at boundaries
    final nextIndex = (currentIndex + direction) % channels.length;
    final nextChannel = channels[nextIndex];

    // Play the new channel
    ref.read(watchControllerProvider).watch(nextChannel);

    // Show the overlay
    _showSwitchOverlay(nextChannel);
  }

  /// Display a brief overlay with the new channel's name, auto-hiding after
  /// 2 seconds with a fade-out animation.
  void _showSwitchOverlay(Channel channel) {
    _switchOverlayTimer?.cancel();

    setState(() {
      _switchOverlayText = channel.channelNumber != null
          ? '${channel.channelNumber}  ${channel.name}'
          : channel.name;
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
    final l10n = AppLocalizations.of(context)!;
    final channel = widget.channel;
    final playerNotifier = ref.read(playerControllerProvider.notifier);
    // Keep the video edge-to-edge (immersive) but offset the control overlays
    // so they clear system status bar / nav bar / cutouts on devices that
    // render edge-to-edge (Android 15+, foldables like ZFold6).
    final mediaPadding = MediaQuery.of(context).padding;

    // While casting, the overlay is the whole UI — never auto-hide the top
    // bar (it holds the back and cast buttons).
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    // While the stream isn't delivering (spinner or error showing), keep the
    // controls pinned so the back button is always visible — a user staring
    // at a stalled stream shouldn't need to know that tapping reveals it.
    final streamNotUp = ref.watch(playerControllerProvider.select((s) =>
        s.isBuffering ||
        s.isPrebuffering ||
        s.isReconnecting ||
        s.error != null,),);
    final controlsShown = _controlsVisible || isCasting || streamNotUp;
    final controlsFade =
        context.reduceMotion ? Duration.zero : MotionTokens.base;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
            // Video player — swipe up/down to switch channels,
            // tap to show/hide the control overlays.
            Positioned.fill(
              child: GestureDetector(
                // Opaque: with the default deferToChild behavior the detector
                // never fires during live playback — the Texture inside Video
                // doesn't hit-test positively, so taps/swipes fall through.
                behavior: HitTestBehavior.opaque,
                onTap: _toggleControls,
                onVerticalDragStart: (_) =>
                    setState(() => _dragging = true),
                onVerticalDragUpdate: (details) => setState(() =>
                    _dragDy = (_dragDy + details.delta.dy)
                        .clamp(-_dragMax, _dragMax)),
                onVerticalDragCancel: () =>
                    setState(() { _dragging = false; _dragDy = 0; }),
                onVerticalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  final distance = _dragDy;
                  setState(() { _dragging = false; _dragDy = 0; });
                  // A flick (velocity) or a deliberate long drag (distance)
                  // both switch; finger up = next channel.
                  if (velocity < -300 || distance < -_dragSwitchDistance) {
                    _switchChannel(1);
                  } else if (velocity > 300 ||
                      distance > _dragSwitchDistance) {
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
            ),

            // Status overlays (use Consumer + .select to avoid full-state rebuilds)
            Consumer(
              builder: (context, ref, _) {
                final isBuffering = ref.watch(playerControllerProvider.select((s) => s.isBuffering));
                final isPrebuffering = ref.watch(playerControllerProvider.select((s) => s.isPrebuffering));
                final isReconnecting = ref.watch(playerControllerProvider.select((s) => s.isReconnecting));
                final error = ref.watch(playerControllerProvider.select((s) => s.error));
                final retryAttempt = ref.watch(playerControllerProvider.select((s) => s.retryAttempt));
                final maxRetries = ref.watch(playerControllerProvider.select((s) => s.maxRetries));

                // Single keyed child so AnimatedSwitcher cross-fades between
                // buffering / error / idle instead of hard-cutting.
                final Widget status;
                if (isPrebuffering || isReconnecting || isBuffering) {
                  status = Center(
                    key: const ValueKey('buffering'),
                    child: BufferingIndicator(
                      color: isReconnecting ? Colors.orange : Colors.white,
                    ),
                  );
                } else if (error != null) {
                  status = Center(
                    key: const ValueKey('error'),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline, color: Colors.orange, size: 48),
                          const SizedBox(height: 16),
                          Text(
                            l10n.playbackError,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            error,
                            style: const TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () => ref.read(playerControllerProvider.notifier).playChannel(channel),
                            child: Text(l10n.retry),
                          ),
                        ],
                      ),
                    ),
                  );
                } else {
                  status = const SizedBox.shrink(key: ValueKey('idle'));
                }

                return Stack(
                  children: [
                    // Only the error card is interactive (retry button); the
                    // spinner/idle states must not block video taps below.
                    IgnorePointer(
                      ignoring: error == null || isReconnecting,
                      child: AnimatedSwitcher(
                        duration: context.reduceMotion
                            ? Duration.zero
                            : MotionTokens.fast,
                        child: status,
                      ),
                    ),
                    if (isReconnecting)
                      Positioned(
                        bottom: 80,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Text(
                            l10n.retryAttempt(retryAttempt, maxRetries),
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),

            // Channel switch overlay — semi-transparent bar at the top
            if (_switchOverlayText != null)
              Positioned(
                top: 56,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _switchOverlayOpacity,
                    duration: MotionTokens.slow,
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 32),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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

            // Cast overlay — replaces the (stopped) local video while a cast
            // session is active. Opaque, so it also blocks the tap/swipe
            // gestures on the video underneath from restarting local playback.
            Positioned.fill(
              child: Consumer(
                builder: (context, ref, _) {
                  final isCasting = ref.watch(
                      castControllerProvider.select((s) => s.isCasting),);
                  final playbackState = ref.watch(
                      castControllerProvider.select((s) => s.playbackState),);
                  final failure = ref.watch(
                      castControllerProvider.select((s) => s.failure),);

                  final deviceName = ref.watch(castControllerProvider
                      .select((s) => s.connectedDevice?.name),);
                  final overlay = !isCasting
                      ? const SizedBox.shrink(key: ValueKey('no-cast'))
                      : CastOverlay(
                    key: const ValueKey('cast'),
                    deviceName: deviceName ?? '',
                    playbackState: playbackState,
                    failure: failure,
                    onRetry: () =>
                        ref.read(watchControllerProvider).watch(channel),
                    onStop: () => ref.read(watchControllerProvider).bringBack(),
                  );

                  // IgnorePointer when not casting — this layer sits above
                  // the video's tap/swipe GestureDetector and must never
                  // swallow its events while invisible.
                  return IgnorePointer(
                    ignoring: !isCasting,
                    child: AnimatedSwitcher(
                      duration: context.reduceMotion
                          ? Duration.zero
                          : MotionTokens.fast,
                      child: overlay,
                    ),
                  );
                },
              ),
            ),

            // Top bar with back button, channel name, and cast button.
            // Offset by the system top inset (status bar / cutout) so the
            // overlay sits flush below it on edge-to-edge devices.
            // Fades out with the rest of the controls after inactivity.
            Positioned(
              top: mediaPadding.top,
              left: mediaPadding.left,
              right: mediaPadding.right,
              child: IgnorePointer(
                ignoring: !controlsShown,
                child: AnimatedOpacity(
                opacity: controlsShown ? 1.0 : 0.0,
                duration: controlsFade,
                child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: widget.onBack,
                    ),
                    Expanded(
                      child: Text(
                        channel.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Chromecast button
                    Consumer(
                      builder: (context, ref, _) {
                        final isSupported = ref.watch(castControllerProvider.select((s) => s.isSupported));
                        final isConnected = ref.watch(castControllerProvider.select((s) => s.isConnected));
                        if (!isSupported) return const SizedBox.shrink();
                        return IconButton(
                          icon: Icon(
                            isConnected ? Icons.cast_connected : Icons.cast,
                            color: isConnected ? Colors.blue : Colors.white,
                          ),
                          onPressed: () => showCastSheet(context, ref, channel),
                        );
                      },
                    ),
                  ],
                ),
                ),
                ),
              ),
            ),

            // Bottom controls. Lift by the system bottom inset (nav bar /
            // gesture area) so play/pause/volume/refresh remain visible on
            // edge-to-edge devices (Android 15+, foldables like ZFold6).
            // Fades out with the rest of the controls after inactivity.
            Positioned(
              bottom: mediaPadding.bottom,
              left: mediaPadding.left,
              right: mediaPadding.right,
              child: IgnorePointer(
                ignoring: !controlsShown,
                child: AnimatedOpacity(
                opacity: controlsShown ? 1.0 : 0.0,
                duration: controlsFade,
                child: Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
                child: Consumer(
                  builder: (context, ref, _) {
                    // Local-player controls are meaningless while casting —
                    // play/pause here would reopen the stream locally and
                    // steal the IPTV connection slot from the cast proxy.
                    final isCasting = ref.watch(
                        castControllerProvider.select((s) => s.isCasting),);
                    if (isCasting) return const SizedBox.shrink();

                    final isPlaying = ref.watch(playerControllerProvider.select((s) => s.isActive));
                    final isMuted = ref.watch(playerControllerProvider.select((s) => s.isMuted));
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Play/Pause
                        IconButton(
                          icon: Icon(
                            isPlaying ? Icons.pause : Icons.play_arrow,
                            color: Colors.white,
                            size: 32,
                          ),
                          onPressed: () {
                            _bumpControls();
                            ref.read(playerControllerProvider.notifier).playPause();
                          },
                        ),
                        const SizedBox(width: 24),
                        // Volume
                        IconButton(
                          icon: Icon(
                            isMuted ? Icons.volume_off : Icons.volume_up,
                            color: Colors.white,
                          ),
                          onPressed: () {
                            _bumpControls();
                            ref.read(playerControllerProvider.notifier).toggleMute();
                          },
                        ),
                        const SizedBox(width: 24),
                        // Refresh
                        IconButton(
                          icon: const Icon(Icons.refresh, color: Colors.white),
                          onPressed: () {
                            _bumpControls();
                            ref.read(playerControllerProvider.notifier).refreshChannel(channel);
                          },
                        ),
                      ],
                    );
                  },
                ),
                ),
                ),
              ),
            ),

        ],
      ),
    );
  }
}
