import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../../widgets/buffering_indicator.dart';
import '../../widgets/cast_button.dart';
import '../../widgets/cast_overlay.dart';
import '../../widgets/today/event_card.dart' show SliverHeading;
import '../../widgets/today/event_tile.dart';
import '../../widgets/today/feed_bar.dart';
import '../../widgets/today/player_title.dart';
import '../../widgets/video_player_controls.dart';

/// The player next to the list: the video at the top, under it what can be done
/// with it and what else is on.
class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  /// Enough of the panel stays free under the video for its buttons.
  static const _minBelowVideo = 104.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final hasChannel =
        ref.watch(currentChannelProvider.select((channel) => channel != null));

    if (!hasChannel) {
      return Material(
        color: colors.bar,
        child: Center(
          child: Text(
            AppLocalizations.of(context)!.selectChannel,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.muted),
          ),
        ),
      );
    }

    return Material(
      color: colors.bar,
      child: Shortcuts(
        shortcuts: spacePresses,
        // Its node would swallow all loose texts, the title among them.
        includeSemantics: false,
        child: FocusTraversalGroup(
          child: Column(
            children: [
              const _Header(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final height = constraints.maxHeight;
                    final maxVideo = max(height / 2, height - _minBelowVideo);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight:
                                min(constraints.maxWidth * 9 / 16, maxVideo),
                            maxHeight: maxVideo,
                          ),
                          child: const _VideoBox(),
                        ),
                        const Expanded(child: _BelowVideo()),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PlayerButtonTheme(
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            const Expanded(child: PlayerTitle()),
            const PlayerFavoriteButton(),
            // Only there where casting is supported, i.e. on Android.
            const CastButton(),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: AppLocalizations.of(context)!.closePlayer,
              onPressed: () {
                ref.read(currentChannelProvider.notifier).select(null);
                ref.read(playerControllerProvider.notifier).stop();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// The video, or the state of the cast in the same place. As low as it may be,
/// unless the texts about the cast need more.
class _VideoBox extends ConsumerWidget {
  const _VideoBox();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // Always there and always first, so that it is never built anew.
        const Positioned.fill(child: PlayerVideo()),
        if (isCasting)
          const _PanelCastOverlay()
        else ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onDoubleTap: () =>
                ref.read(playerControllerProvider.notifier).toggleFullscreen(),
            child: const SizedBox(),
          ),
          const Positioned.fill(child: PlayerStatus()),
        ],
      ],
    );
  }
}

class _PanelCastOverlay extends ConsumerWidget {
  const _PanelCastOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final castState = ref.watch(castControllerProvider);
    return CastOverlay(
      deviceName: castState.connectedDevice?.name ?? '',
      playbackState: castState.playbackState,
      failure: castState.failure,
      onRetry: () => _watchAgain(ref),
      onStop: () => ref.read(watchControllerProvider).bringBack(),
    );
  }
}

void _watchAgain(WidgetRef ref) {
  final channel = ref.read(currentChannelProvider);
  if (channel != null) ref.read(watchControllerProvider).watch(channel);
}

/// The picture, in the shape that the user has set.
///
/// All players on a large screen use this. Whatever changes about it, the
/// widgets around [Video] stay the same: building it anew interrupts the stream.
class PlayerVideo extends ConsumerWidget {
  const PlayerVideo({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode =
        ref.watch(playerControllerProvider.select((s) => s.aspectRatioMode));
    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final box = constraints.biggest;
          final ratio = mode.aspectRatio;
          return Center(
            child: SizedBox.fromSize(
              size: ratio == null
                  ? box
                  : applyBoxFit(BoxFit.contain, Size(ratio, 1), box)
                      .destination,
              child: Video(
                controller:
                    ref.read(playerControllerProvider.notifier).videoController,
                controls: NoVideoControls,
                fit: mode == AspectRatioMode.fill
                    ? BoxFit.cover
                    : BoxFit.contain,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// What there is to say about the stream, over the video: that it is loading, or
/// why it is not playing.
class PlayerStatus extends ConsumerWidget {
  const PlayerStatus({super.key});

  /// Players that are narrower have the button for another feed next to the
  /// video.
  static const _minWidthForFeeds = 480.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final s = ref.watch(playerControllerProvider.select((s) => (
          isPrebuffering: s.isPrebuffering,
          isReconnecting: s.isReconnecting,
          isWaitingForConnection: s.isWaitingForConnection,
          isBuffering: s.isBuffering,
          // Changes all the time, and is only shown here.
          buffered: s.isPrebuffering ? s.bufferedDuration : Duration.zero,
          bufferSize: s.bufferSize,
          retryAttempt: s.retryAttempt,
          maxRetries: s.maxRetries,
          hasFailed: s.error != null,
          hadPicture: s.hadPicture,
        )));

    // Each state is a single keyed child, so that AnimatedSwitcher can cross-fade
    // between them. They lie over the Video, which is never wrapped or rebuilt.
    final Widget status;
    if (s.isPrebuffering) {
      final seconds = s.bufferSize.durationSeconds;
      status = _StatusCard(
        key: const ValueKey('prebuffer'),
        color: Colors.white,
        title: l10n.prebuffering,
        detail: '${s.buffered.inSeconds}s / ${seconds}s',
        progress: seconds > 0
            ? (s.buffered.inMilliseconds / (seconds * 1000)).clamp(0.0, 1.0)
            : 0.0,
      );
    } else if (s.isReconnecting) {
      status = _StatusCard(
        key: const ValueKey('reconnect'),
        color: Colors.orange,
        title: l10n.reconnecting,
        detail: s.isWaitingForConnection
            ? l10n.waitingForConnection
            : l10n.retryAttempt(s.retryAttempt, s.maxRetries),
      );
    } else if (s.isBuffering) {
      status = const BufferingIndicator(key: ValueKey('buffer'));
    } else {
      status = const SizedBox.shrink(key: ValueKey('none'));
    }

    final hasFailed = s.hasFailed && !s.isReconnecting;
    final duration = context.reduceMotion ? Duration.zero : MotionTokens.base;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Only the error has something to press. The rest must not get in the
        // way of taps on the video.
        IgnorePointer(
          child: AnimatedSwitcher(duration: duration, child: status),
        ),
        AnimatedSwitcher(
          duration: duration,
          child: hasFailed
              ? LayoutBuilder(
                  key: const ValueKey('error'),
                  builder: (context, constraints) => _ErrorCard(
                    hadPicture: s.hadPicture,
                    canChangeFeed: constraints.maxWidth >= _minWidthForFeeds,
                  ),
                )
              : const SizedBox.shrink(key: ValueKey('noerror')),
        ),
      ],
    );
  }
}

/// Makes [child] smaller where the video is too low for it.
class _Shrinking extends StatelessWidget {
  const _Shrinking({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    super.key,
    required this.color,
    required this.title,
    required this.detail,
    this.progress,
  });

  final Color color;
  final String title;
  final String detail;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return _Shrinking(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: color),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            if (progress != null)
              Container(
                width: 150,
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(
                  value: progress,
                  color: Colors.white,
                  backgroundColor: Colors.white24,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Never shows the error itself: it may contain the address of the stream, and
/// with it the login. The log has it, without them.
class _ErrorCard extends ConsumerWidget {
  const _ErrorCard({required this.hadPicture, required this.canChangeFeed});

  final bool hadPicture;
  final bool canChangeFeed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final hasMoreFeeds = ref.watch(
      currentEventProvider.select((event) => (event?.feeds.length ?? 0) > 1),
    );
    final buttonStyle = ElevatedButton.styleFrom(
      minimumSize: const Size(0, 40),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );
    // It can still be pressed while it fades out. The second press of a double
    // click would go on to yet another feed.
    VoidCallback ifFailed(VoidCallback action) => () {
          if (ref.read(playerControllerProvider).error != null) action();
        };
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                const Icon(Icons.error_outline, color: Colors.orange),
                Flexible(
                  child: Text(
                    l10n.playbackError,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Scrolls if the video is too low for all of it. The buttons below
            // must not.
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: Text(
                  [
                    if (hadPicture) l10n.connectionLost,
                    l10n.channelUnavailable,
                  ].join(' '),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                if (canChangeFeed && hasMoreFeeds)
                  FilledButton(
                    style: buttonStyle,
                    onPressed: ifFailed(() => watchNextFeed(ref)),
                    child: Text(l10n.tryAnotherFeed),
                  ),
                ElevatedButton(
                  style: buttonStyle,
                  onPressed: ifFailed(() => _watchAgain(ref)),
                  child: Text(l10n.retry),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The buttons, the feeds and what else is on. The buttons stay in view while
/// the list scrolls, unless there would be next to nothing left of the list.
class _BelowVideo extends ConsumerStatefulWidget {
  const _BelowVideo();

  @override
  ConsumerState<_BelowVideo> createState() => _BelowVideoState();
}

class _BelowVideoState extends ConsumerState<_BelowVideo> {
  static const _minForFixedButtons = 280.0;

  final _clicks = DoubleClickFilter();

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentEventProvider);
    final onNow =
        ref.watch(todayScheduleProvider).value?.onNow ?? const <SportEvent>[];
    final others = [
      for (final isSameLeague in const [true, false])
        for (final event in onNow)
          if (event.id != current?.id &&
              (event.league == current?.league) == isSameLeague)
            event,
    ];

    const buttons = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [VideoPlayerControls(), FeedBar()],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final canFixButtons = constraints.maxHeight >=
            MediaQuery.textScalerOf(context).scale(_minForFixedButtons);
        return CustomScrollView(
          key: const PageStorageKey('player-also-on-now'),
          // The page next to the panel has a list of its own.
          primary: false,
          slivers: [
            if (canFixButtons)
              PinnedHeaderSliver(
                child: Material(
                  color: FlowColors.of(context).bar,
                  child: buttons,
                ),
              )
            else
              const SliverToBoxAdapter(child: buttons),
            if (others.isNotEmpty) ...[
              SliverHeading(
                AppLocalizations.of(context)!.alsoOnNow,
                top: 12,
                compact: true,
              ),
              SliverList.builder(
                itemCount: others.length,
                itemBuilder: (context, index) => _OtherEvent(
                  key: ValueKey(others[index].id),
                  event: others[index],
                  onTap: () {
                    if (_clicks.accepts()) openEvent(ref, others[index]);
                  },
                ),
              ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
            ],
          ],
        );
      },
    );
  }
}

class _OtherEvent extends ConsumerWidget {
  const _OtherEvent({super.key, required this.event, required this.onTap});

  final SportEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      EventTile(event: event, now: ref.watch(nowProvider), onTap: onTap);
}
