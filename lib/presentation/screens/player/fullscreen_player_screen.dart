import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/motion.dart';
import '../../../core/utils/pointers.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_panel_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/cast_button.dart';
import '../../widgets/today/channel_panel.dart';
import '../../widgets/today/event_tile.dart' show spacePresses;
import '../../widgets/today/player_title.dart';
import '../../widgets/video_player_controls.dart';
import 'player_screen.dart';

class FullscreenPlayerScreen extends ConsumerStatefulWidget {
  const FullscreenPlayerScreen({super.key});

  @override
  ConsumerState<FullscreenPlayerScreen> createState() =>
      _FullscreenPlayerScreenState();
}

class _FullscreenPlayerScreenState extends ConsumerState<FullscreenPlayerScreen>
    with AutoHideControls {
  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      // Sticky: a swipe from the edge shows the bars, then they hide again.
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }
    super.dispose();
  }

  /// They stay up while the video is paused.
  @override
  bool get mayHideControls => ref.read(playerControllerProvider).isPlaying;

  @override
  Widget build(BuildContext context) {
    ref.listen(playerControllerProvider.select((s) => s.isPlaying), (
      _,
      playing,
    ) {
      if (playing) scheduleHide();
    });
    final hasChannel =
        ref.watch(currentChannelProvider.select((channel) => channel != null));

    if (!hasChannel) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(
            AppLocalizations.of(context)!.selectChannel,
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }

    // System back is handled in app.dart. This screen is not a route, so
    // popping from here would remove the only page of the app.
    return Scaffold(
      backgroundColor: Colors.black,
      body: MouseRegion(
        cursor: controlsVisible ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (event) {
          if (isFromMouse(event)) showControls();
        },
        child: Shortcuts(
          shortcuts: spacePresses,
          // Its node would swallow all loose texts, the title among them.
          includeSemantics: false,
          child: PlayerWithChannelList(
            player: _buildPlayer(),
            list: keepsControls(child: const ChannelPanel()),
          ),
        ),
      ),
    );
  }

  /// The video with everything that lies over it.
  Widget _buildPlayer() {
    return Stack(
      fit: StackFit.expand,
      children: [
        const PlayerVideo(),

        // Behind the controls, not around them: their buttons would have
        // to wait for a possible double tap, and lose to it.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toggleControls,
          onDoubleTap: () =>
              ref.read(playerControllerProvider.notifier).toggleFullscreen(),
        ),

        const PlayerStatus(),

        _buildBar(
          alignment: Alignment.topCenter,
          child: const _TitleBar(),
        ),
        _buildBar(
          alignment: Alignment.bottomCenter,
          child: const VideoPlayerControls.fullscreen(),
        ),
      ],
    );
  }

  /// A bar at the top or bottom edge that slides out of the screen when it is
  /// not needed. The video goes to the edges, but the buttons stay clear of the
  /// system bars and cutouts of devices that draw under them (Android 15+,
  /// foldables like ZFold6).
  Widget _buildBar({required Alignment alignment, required Widget child}) {
    return Align(
      alignment: alignment,
      child: AnimatedSlide(
        offset: controlsVisible ? Offset.zero : Offset(0, alignment.y),
        duration: context.reduceMotion ? Duration.zero : MotionTokens.base,
        child: ExcludeFocus(
          excluding: !controlsVisible,
          child: keepsControls(
            child: ColoredBox(
              color: overVideoShade,
              child: SafeArea(
                top: alignment.y < 0,
                bottom: alignment.y > 0,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TitleBar extends ConsumerWidget {
  const _TitleBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The key closes the list first.
    final escLeavesFullscreen = !Platform.isAndroid &&
        !Platform.isIOS &&
        !ref.watch(channelPanelOpenProvider);
    return PlayerButtonTheme(
      overVideo: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 20, 16),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              const Expanded(child: PlayerTitle(overVideo: true)),
              if (escLeavesFullscreen &&
                  constraints.maxWidth >=
                      MediaQuery.textScalerOf(context).scale(560))
                const _EscHint(),
              const PlayerFavoriteButton(),
              const CastButton(iconColor: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

class _EscHint extends StatelessWidget {
  const _EscHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        AppLocalizations.of(context)!.escToExitFullscreen,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}
