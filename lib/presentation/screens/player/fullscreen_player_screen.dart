import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/themes/motion.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/buffering_indicator.dart';
import '../../widgets/video_player_controls.dart';

class FullscreenPlayerScreen extends ConsumerStatefulWidget {
  const FullscreenPlayerScreen({super.key});

  @override
  ConsumerState<FullscreenPlayerScreen> createState() =>
      _FullscreenPlayerScreenState();
}

class _FullscreenPlayerScreenState
    extends ConsumerState<FullscreenPlayerScreen> {
  static const _hideDelay = Duration(seconds: 3);

  bool _showControls = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _scheduleHide();
    if (Platform.isAndroid || Platform.isIOS) {
      // Sticky: a swipe from the edge shows the bars, then they hide again.
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }
    super.dispose();
  }

  /// Hide the title and controls once nothing has been touched for a while.
  /// They stay up while the video is paused.
  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, () {
      if (mounted && ref.read(playerControllerProvider).isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _onActivity() {
    if (!_showControls) setState(() => _showControls = true);
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isPrebuffering = ref.watch(
      playerControllerProvider.select((s) => s.isPrebuffering),
    );
    final isReconnecting = ref.watch(
      playerControllerProvider.select((s) => s.isReconnecting),
    );
    final isBuffering = ref.watch(
      playerControllerProvider.select((s) => s.isBuffering),
    );
    final error = ref.watch(playerControllerProvider.select((s) => s.error));
    final retryAttempt = ref.watch(
      playerControllerProvider.select((s) => s.retryAttempt),
    );
    final maxRetries = ref.watch(
      playerControllerProvider.select((s) => s.maxRetries),
    );
    final bufferedDuration = ref.watch(
      playerControllerProvider.select((s) => s.bufferedDuration),
    );
    final bufferSize = ref.watch(
      playerControllerProvider.select((s) => s.bufferSize),
    );
    ref.listen(playerControllerProvider.select((s) => s.isPlaying), (
      _,
      playing,
    ) {
      if (playing) _scheduleHide();
    });
    final playerController = ref.read(playerControllerProvider.notifier);
    final currentChannel = ref.watch(currentChannelProvider);
    // Keep the video edge-to-edge but offset the control overlays so they
    // clear system status bar / nav bar / cutouts on devices that render
    // edge-to-edge (Android 15+, foldables like ZFold6).
    final mediaPadding = MediaQuery.of(context).padding;

    if (currentChannel == null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(
            l10n.selectChannel,
            style: const TextStyle(color: Colors.white54),
          ),
        ),
      );
    }

    // Status overlay (prebuffering / reconnecting / buffering) as a single keyed
    // child for AnimatedSwitcher cross-fade. Sibling overlays only — the
    // Positioned.fill Video below is never wrapped or rebuilt.
    final Widget statusOverlay;
    if (isPrebuffering) {
      statusOverlay = Center(
        key: const ValueKey('prebuffer'),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.white),
              const SizedBox(height: 16),
              Text(
                l10n.prebuffering,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${bufferedDuration.inSeconds}s / ${bufferSize.durationSeconds}s',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: 150,
                child: LinearProgressIndicator(
                  value: bufferSize.durationSeconds > 0
                      ? (bufferedDuration.inMilliseconds /
                                (bufferSize.durationSeconds * 1000))
                            .clamp(0.0, 1.0)
                      : 0.0,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.blue),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (isReconnecting) {
      statusOverlay = Center(
        key: const ValueKey('reconnect'),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.orange),
              const SizedBox(height: 16),
              Text(
                l10n.reconnecting,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.retryAttempt(retryAttempt, maxRetries),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    } else if (isBuffering) {
      statusOverlay = const Center(
        key: ValueKey('buffer'),
        child: BufferingIndicator(),
      );
    } else {
      statusOverlay = const SizedBox.shrink(key: ValueKey('none'));
    }

    final Widget errorOverlay = (error != null && !isReconnecting)
        ? Center(
            key: const ValueKey('error'),
            child: Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: Colors.white,
                    size: 48,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.playbackError,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    error,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () {
                      playerController.playChannel(currentChannel);
                    },
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            ),
          )
        : const SizedBox.shrink(key: ValueKey('noerror'));

    // System back is handled in app.dart. This screen is not a route, so
    // popping from here would remove the only page of the app.
    return Scaffold(
      backgroundColor: Colors.black,
      body: MouseRegion(
        cursor: _showControls ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _onActivity(),
        child: Stack(
          // Without this the stack takes the size of its only unpositioned
          // children, the overlays, and is 0x0 whenever they are empty.
          fit: StackFit.expand,
          children: [
            // Video fills entire screen
            Positioned.fill(
              child: Video(
                controller: playerController.videoController,
                controls: NoVideoControls,
              ),
            ),

            // Behind the controls, not around them: their buttons would have
            // to wait for a possible double tap, and lose to it.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _showControls = !_showControls);
                  _scheduleHide();
                },
                onDoubleTap: () => playerController.toggleFullscreen(),
              ),
            ),

            // Buffering / reconnecting / prebuffering — cross-faded
            AnimatedSwitcher(duration: MotionTokens.base, child: statusOverlay),

            // Error message — cross-faded
            AnimatedSwitcher(duration: MotionTokens.base, child: errorOverlay),

            // Top bar with channel info (animated). Offset by the system
            // top inset (status bar / cutout) so the overlay sits flush
            // below it on edge-to-edge devices.
            AnimatedPositioned(
              duration: MotionTokens.base,
              top: _showControls ? mediaPadding.top : -80,
              left: mediaPadding.left,
              right: mediaPadding.right,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.7),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            currentChannel.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (currentChannel.group != null)
                            Text(
                              currentChannel.group!,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    // Exit fullscreen hint (desktop only — has ESC key)
                    if (!Platform.isAndroid && !Platform.isIOS)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          l10n.escToExitFullscreen,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Bottom controls (animated). Lift by the system bottom inset
            // (nav bar / gesture area) so play/pause/volume/refresh remain
            // visible on edge-to-edge devices (Android 15+, foldables like
            // ZFold6).
            AnimatedPositioned(
              duration: MotionTokens.base,
              bottom: _showControls ? mediaPadding.bottom : -80,
              left: mediaPadding.left,
              right: mediaPadding.right,
              // Using the controls keeps them on screen.
              child: Listener(
                onPointerDown: (_) => _hideTimer?.cancel(),
                onPointerUp: (_) => _scheduleHide(),
                onPointerCancel: (_) => _scheduleHide(),
                child: const VideoPlayerControls(autoHide: false),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
