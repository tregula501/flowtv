import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/themes/app_theme.dart';
import '../../core/themes/flow_colors.dart';
import '../../core/themes/motion.dart';
import '../../l10n/app_localizations.dart';
import '../providers/cast_provider.dart';
import '../providers/channel_panel_provider.dart';
import '../providers/channel_provider.dart';
import '../providers/player_provider.dart';
import '../providers/today_provider.dart';
import '../providers/watch_controller.dart';
import 'today/feed_bar.dart' show watchNextFeed;
import 'today/player_title.dart';

/// Behind texts and buttons that lie over the video. Dark enough to read white
/// on it whatever the picture shows.
final overVideoShade = Colors.black.withValues(alpha: 0.62);

/// The buttons of the player in one row: under the video in the side panel, over
/// it in fullscreen.
class VideoPlayerControls extends ConsumerWidget {
  /// In the colors of the panel.
  const VideoPlayerControls({super.key}) : isFullscreen = false;

  /// In white, and with the buttons for what is next to the video in the panel:
  /// another feed and the channel list.
  const VideoPlayerControls.fullscreen({super.key}) : isFullscreen = true;

  final bool isFullscreen;

  static const _volumeWidth = 120.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Most buttons act on the player of this device. While casting it is off,
    // and starting it would take the connection away from the TV.
    final isCasting =
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    final hasPrevious =
        ref.watch(previousChannelProvider.select((channel) => channel != null));
    final hasMoreFeeds = isFullscreen &&
        ref.watch(currentEventProvider
            .select((event) => (event?.feeds.length ?? 0) > 1));
    final buttons = (isCasting ? 0 : 5) +
        (hasPrevious ? 1 : 0) +
        (hasMoreFeeds ? 1 : 0) +
        (isFullscreen ? 1 : 0);
    if (buttons == 0) return const SizedBox.shrink();

    final scaler = MediaQuery.textScalerOf(context);
    // Phones and tablets have keys for the volume.
    final canHaveVolume =
        !isCasting && (isFullscreen || !Platform.isAndroid && !Platform.isIOS);

    return PlayerButtonTheme(
      overVideo: isFullscreen,
      child: Padding(
        padding: isFullscreen
            ? const EdgeInsets.symmetric(horizontal: 20, vertical: 18)
            : const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Every button is there on any width. What is left goes to the
            // labels and the volume, the most useful one first.
            final side = min(48.0, constraints.maxWidth / buttons);
            var left = constraints.maxWidth - side * buttons;
            bool take(double width) {
              if (left < width) return false;
              left -= width;
              return true;
            }

            final feedLabelWidth = scaler.scale(130);
            final hasFeedLabel = hasMoreFeeds && take(feedLabelWidth);
            final hasPreviousLabel = hasPrevious && take(scaler.scale(90));
            final listLabelWidth = scaler.scale(90);
            final hasListLabel = isFullscreen && take(listLabelWidth);
            final hasVolume = canHaveVolume && take(_volumeWidth);

            Widget square(Widget button) =>
                SizedBox(width: side, height: 48, child: button);
            Widget labeled(Widget button, {required double maxWidth}) =>
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: isFullscreen
                        ? SizedBox(height: 48, child: button)
                        : button,
                  ),
                );

            return Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (!isCasting) square(const PlayPauseButton()),
                      if (hasPreviousLabel)
                        Flexible(
                          child: labeled(
                            const PreviousChannelButton(),
                            maxWidth: 240,
                          ),
                        )
                      else if (hasPrevious)
                        square(const PreviousChannelButton(showLabel: false)),
                      if (hasFeedLabel)
                        labeled(
                          const _NextFeedButton(),
                          maxWidth: side + feedLabelWidth,
                        )
                      else if (hasMoreFeeds)
                        square(const _NextFeedButton(showLabel: false)),
                      if (!isCasting) ...[
                        square(const RefreshButton()),
                        square(const MuteButton()),
                        if (hasVolume)
                          const SizedBox(
                            width: _volumeWidth,
                            // Left to itself a slider is as high as the screen.
                            height: 48,
                            child: _VolumeSlider(),
                          ),
                      ],
                    ],
                  ),
                ),
                if (hasListLabel)
                  labeled(
                    const ChannelListButton(),
                    maxWidth: side + listLabelWidth,
                  )
                else if (isFullscreen)
                  square(const ChannelListButton(showLabel: false)),
                if (!isCasting) ...[
                  square(const _SettingsButton()),
                  square(_FullscreenButton(isFullscreen: isFullscreen)),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The look of the buttons around the video, with a clear outline for the one
/// that has the keyboard focus.
class PlayerButtonTheme extends StatelessWidget {
  const PlayerButtonTheme({
    super.key,
    this.overVideo = false,
    required this.child,
  });

  /// White on dark, also if the app is light.
  final bool overVideo;
  final Widget child;

  /// The picture can have any color. The accent and a gray outline would not
  /// stand out on all of them.
  static final _overVideo = AppTheme.darkTheme.copyWith(
    extensions: [
      FlowColors(
        bar: FlowColors.dark.bar,
        card: FlowColors.dark.card,
        cardBorder: FlowColors.dark.cardBorder,
        controlBorder: Colors.white.withValues(alpha: 0.6),
        muted: FlowColors.dark.muted,
        accent: Colors.white,
        selected: FlowColors.dark.selected,
        onSelected: FlowColors.dark.onSelected,
        live: FlowColors.dark.live,
        logoPlate: FlowColors.dark.logoPlate,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final foreground =
        overVideo ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final buttons = IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: foreground,
          minimumSize: const Size.square(48),
          // Buttons are smaller on a PC by default.
          visualDensity: VisualDensity.standard,
          shape: _playerButtonShape,
        ).copyWith(side: _outlineIfFocused(foreground)),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: foreground),
        child: child,
      ),
    );
    return overVideo ? Theme(data: _overVideo, child: buttons) : buttons;
  }
}

const _playerButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
);

WidgetStateProperty<BorderSide?> _outlineIfFocused(Color color) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: color, width: 2)
          : null,
    );

/// A filled button with an icon and, where there is room for it, a [label].
/// Belongs in a [PlayerButtonTheme].
class _LabeledButton extends StatelessWidget {
  const _LabeledButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.showLabel,
    required this.onPressed,
    this.isOn,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final bool showLabel;
  final VoidCallback onPressed;

  /// For a button that switches something on and off.
  final bool? isOn;

  @override
  Widget build(BuildContext context) {
    final colors = FlowColors.of(context);
    final isOn = this.isOn ?? false;
    final foreground =
        isOn ? colors.onSelected : IconTheme.of(context).color!;

    // The tooltip has to be inside, or for screen readers it would belong to
    // something around the button that cannot be pressed.
    return MergeSemantics(
      child: Semantics(
        toggled: this.isOn,
        child: Tooltip(
          message: tooltip,
          // Or the same would be read twice.
          excludeFromSemantics: showLabel && tooltip == label,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: foreground,
              backgroundColor: isOn
                  ? colors.selected
                  : foreground.withValues(alpha: 0.12),
              minimumSize: const Size(48, 40),
              padding: EdgeInsets.symmetric(horizontal: showLabel ? 12 : 0),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
              shape: _playerButtonShape,
              textStyle: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
            ).copyWith(side: _outlineIfFocused(foreground)),
            onPressed: onPressed,
            child: showLabel
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      Icon(icon, size: 22),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  )
                : Icon(icon, size: 22),
          ),
        ),
      ),
    );
  }
}

/// Goes back to what was on before. Nothing if there was nothing.
class PreviousChannelButton extends ConsumerWidget {
  const PreviousChannelButton({super.key, this.showLabel = true});

  final bool showLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channel = ref.watch(previousChannelProvider);
    if (channel == null) return const SizedBox.shrink();

    final event = eventWatchedOn(
      channel,
      ref.watch(eventsByChannelProvider),
      ref.watch(nowProvider),
    );
    final name = channelTitle(channel, event);
    return _LabeledButton(
      icon: Icons.swap_horiz,
      label: name,
      tooltip: AppLocalizations.of(context)!.backToChannel(name),
      showLabel: showLabel,
      onPressed: () {
        // Read again: with a second press the user wants to come back.
        final previous = ref.read(previousChannelProvider);
        if (previous != null) ref.read(watchControllerProvider).watch(previous);
      },
    );
  }
}

/// "Try another feed", for when the picture is frozen. The panel has a button
/// with this text in its row about the feeds.
class _NextFeedButton extends ConsumerWidget {
  const _NextFeedButton({this.showLabel = true});

  final bool showLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = AppLocalizations.of(context)!.tryAnotherFeed;
    return _LabeledButton(
      icon: Icons.switch_video_outlined,
      label: label,
      tooltip: label,
      showLabel: showLabel,
      onPressed: () => watchNextFeed(ref),
    );
  }
}

/// Opens and closes the list of channels next to the video.
class ChannelListButton extends ConsumerWidget {
  const ChannelListButton({super.key, this.showLabel = true});

  final bool showLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isOpen = ref.watch(channelPanelOpenProvider);
    return _LabeledButton(
      icon: Icons.format_list_bulleted,
      label: l10n.channels,
      tooltip: isOpen ? l10n.closeChannelList : l10n.channelList,
      showLabel: showLabel,
      isOn: isOpen,
      onPressed: () => ref.read(channelPanelOpenProvider.notifier).toggle(),
    );
  }
}

class PlayPauseButton extends ConsumerStatefulWidget {
  const PlayPauseButton({super.key});

  @override
  ConsumerState<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends ConsumerState<PlayPauseButton>
    with SingleTickerProviderStateMixin {
  // Drives the play <-> pause icon morph. 1.0 = pause icon, 0.0 = play icon.
  late final AnimationController _icon;

  @override
  void initState() {
    super.initState();
    _icon = AnimationController(
      vsync: this,
      duration: MotionTokens.base,
      value: ref.read(playerControllerProvider).isActive ? 1.0 : 0.0,
    );
  }

  @override
  void dispose() {
    _icon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isActive =
        ref.watch(playerControllerProvider.select((s) => s.isActive));

    // Morph the play/pause icon when playback state changes. Presentation only:
    // it never triggers playback; the button's onPressed still drives playPause.
    ref.listen(playerControllerProvider.select((s) => s.isActive), (_, active) {
      if (context.reduceMotion) {
        _icon.value = active ? 1.0 : 0.0;
      } else if (active) {
        _icon.forward();
      } else {
        _icon.reverse();
      }
    });

    return IconButton(
      icon: AnimatedIcon(
        icon: AnimatedIcons.play_pause,
        progress: _icon,
        size: 30,
      ),
      tooltip: isActive ? l10n.pause : l10n.play,
      onPressed: () => ref.read(playerControllerProvider.notifier).playPause(),
    );
  }
}

class MuteButton extends ConsumerWidget {
  const MuteButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isMuted =
        ref.watch(playerControllerProvider.select((s) => s.isMuted));
    final isLoud =
        ref.watch(playerControllerProvider.select((s) => s.volume > 0.5));
    return IconButton(
      icon: Icon(
        isMuted
            ? Icons.volume_off
            : isLoud
                ? Icons.volume_up
                : Icons.volume_down,
      ),
      tooltip: isMuted ? l10n.unmute : l10n.mute,
      onPressed: () => ref.read(playerControllerProvider.notifier).toggleMute(),
    );
  }
}

class _VolumeSlider extends ConsumerWidget {
  const _VolumeSlider();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMuted =
        ref.watch(playerControllerProvider.select((s) => s.isMuted));
    final volume = ref.watch(playerControllerProvider.select((s) => s.volume));
    final color = IconTheme.of(context).color!;
    return MergeSemantics(
      child: Semantics(
        label: AppLocalizations.of(context)!.volume,
        child: Slider(
          value: isMuted ? 0 : volume,
          activeColor: color,
          inactiveColor: color.withValues(alpha: 0.3),
          onChanged: (value) {
            final controller = ref.read(playerControllerProvider.notifier);
            // Or there would be sound with the slider still at zero.
            if (ref.read(playerControllerProvider).isMuted) {
              controller.toggleMute();
            }
            controller.setVolume(value);
          },
        ),
      ),
    );
  }
}

class RefreshButton extends ConsumerWidget {
  const RefreshButton({super.key, this.isSilent = false});

  /// Without a message, which on a phone would cover the buttons.
  final bool isSilent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final currentChannel = ref.watch(currentChannelProvider);
    final isBuffering =
        ref.watch(playerControllerProvider.select((s) => s.isBuffering));

    if (currentChannel == null) {
      return const SizedBox.shrink();
    }

    return IconButton(
      icon: Icon(
        Icons.refresh,
        color: isBuffering ? FlowColors.of(context).accent : null,
      ),
      tooltip: l10n.refreshStream,
      // Stays enabled while buffering: a frozen stream is what it is for.
      onPressed: () async {
        final controller = ref.read(playerControllerProvider.notifier);
        await controller.refreshChannel(currentChannel);
        if (!isSilent && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.refreshingChannel(currentChannel.name)),
              duration: const Duration(seconds: 1),
            ),
          );
        }
      },
    );
  }
}

class _FullscreenButton extends ConsumerWidget {
  const _FullscreenButton({required this.isFullscreen});

  final bool isFullscreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return IconButton(
      icon: Icon(isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
      tooltip: isFullscreen ? l10n.exitFullscreen : l10n.fullscreen,
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).toggleFullscreen(),
    );
  }
}

class _SettingsButton extends ConsumerWidget {
  const _SettingsButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final ps = ref.watch(playerControllerProvider.select((s) => (
          audioTracks: s.audioTracks,
          videoTracks: s.videoTracks,
          subtitleTracks: s.subtitleTracks,
          currentAudioTrack: s.currentAudioTrack,
          currentVideoTrack: s.currentVideoTrack,
          currentSubtitleTrack: s.currentSubtitleTrack,
          aspectRatioMode: s.aspectRatioMode,
          playbackSpeed: s.playbackSpeed,
          bufferSize: s.bufferSize,
        )));
    final controller = ref.read(playerControllerProvider.notifier);
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    final hasSubtitles = ps.currentSubtitleTrack != null &&
        ps.currentSubtitleTrack != 'no';

    // Every entry has what it does as its value.
    return PopupMenuButton<VoidCallback>(
      icon: const Icon(Icons.tune),
      tooltip: l10n.qualitySettings,
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        // These need a window, or a program to hand the stream to.
        if (isDesktop) ...[
          _MenuAction(
            icon: Icons.picture_in_picture,
            label: l10n.pictureInPicture,
            value: controller.togglePiPMode,
          ),
          _MenuAction(
            icon: Icons.launch,
            label: l10n.openExternalPlayer,
            value: () => _openExternally(context, ref),
          ),
          const PopupMenuDivider(),
        ],

        if (ps.audioTracks.length > 1) ...[
          _MenuSection(l10n.audioSection),
          for (final track in ps.audioTracks)
            MenuChoice(
              label: track.displayName,
              isChosen: ps.currentAudioTrack == track.id,
              value: () => controller.setAudioTrack(track.id),
            ),
          const PopupMenuDivider(),
        ],

        if (ps.videoTracks.length > 1) ...[
          _MenuSection(l10n.videoQualitySection),
          for (final track in ps.videoTracks)
            MenuChoice(
              label: track.displayName,
              isChosen: ps.currentVideoTrack == track.id,
              value: () => controller.setVideoTrack(track.id),
            ),
          const PopupMenuDivider(),
        ],

        if (ps.subtitleTracks.isNotEmpty) ...[
          _MenuSection(l10n.subtitlesSection),
          MenuChoice(
            label: l10n.subtitleOff,
            isChosen: !hasSubtitles,
            value: () => controller.setSubtitleTrack(null),
          ),
          for (final track in ps.subtitleTracks)
            MenuChoice(
              label: track.displayName,
              isChosen: ps.currentSubtitleTrack == track.id,
              value: () => controller.setSubtitleTrack(track.id),
            ),
          const PopupMenuDivider(),
        ],

        _MenuSection(l10n.aspectRatioSection),
        for (final mode in AspectRatioMode.values)
          MenuChoice(
            label: mode.displayName,
            isChosen: ps.aspectRatioMode == mode,
            value: () => controller.setAspectRatioMode(mode),
          ),
        const PopupMenuDivider(),

        _MenuSection(l10n.playbackSpeedSection),
        for (final speed in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          MenuChoice(
            label: '${speed}x${speed == 1.0 ? ' (Normal)' : ''}',
            isChosen: ps.playbackSpeed == speed,
            value: () => controller.setPlaybackSpeed(speed),
          ),

        // Buffer size section (desktop only: a setting of mpv)
        if (isDesktop) ...[
          const PopupMenuDivider(),
          _MenuSection(l10n.bufferSizeSection),
          for (final size in BufferSize.values)
            MenuChoice(
              label: size.displayName,
              isChosen: ps.bufferSize == size,
              value: () => controller.setBufferSize(size),
            ),
        ],
      ],
    );
  }

  Future<void> _openExternally(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = AppLocalizations.of(context)!.externalPlayerError;
    final controller = ref.read(playerControllerProvider.notifier);
    if (await controller.openInExternalPlayer()) return;
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }
}

/// The title of a part of a menu.
class _MenuSection extends PopupMenuItem<VoidCallback> {
  _MenuSection(String title)
      : super(
          enabled: false,
          height: 32,
          child: Builder(
            builder: (context) => Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: FlowColors.of(context).muted,
              ),
            ),
          ),
        );
}

/// An entry of a menu that does something.
class _MenuAction extends PopupMenuItem<VoidCallback> {
  _MenuAction({
    required IconData icon,
    required String label,
    required VoidCallback super.value,
  }) : super(child: _MenuLabel(icon: icon, label: label));
}

/// One of several choices in a menu.
class MenuChoice<T> extends PopupMenuItem<T> {
  MenuChoice({
    super.key,
    required String label,
    required bool isChosen,
    required T super.value,
  }) : super(
          child: Semantics(
            selected: isChosen,
            child: _MenuLabel(
              icon: isChosen ? Icons.check : Icons.radio_button_unchecked,
              label: label,
              isChosen: isChosen,
            ),
          ),
        );
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel({
    required this.icon,
    required this.label,
    this.isChosen = false,
  });

  final IconData icon;
  final String label;
  final bool isChosen;

  @override
  Widget build(BuildContext context) {
    final colors = FlowColors.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: isChosen ? colors.accent : colors.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(label)),
      ],
    );
  }
}

/// For players with their controls over the video: they go away once nothing has
/// been pressed for a while, and come back when the user does something.
mixin AutoHideControls<T extends StatefulWidget> on State<T> {
  static const _hideDelay = Duration(seconds: 3);

  /// Keys that move between buttons or press them. The first one only shows the
  /// controls: hidden buttons must not be pressed by accident.
  static final _keys = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.space,
  };

  bool controlsVisible = true;
  Timer? _hideTimer;

  /// Whether the controls may go away now.
  bool get mayHideControls => true;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    scheduleHide();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _hideTimer?.cancel();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent && _keys.contains(event.logicalKey)) {
      showControls();
    }
    return false;
  }

  void scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, () {
      if (mounted && controlsVisible && mayHideControls) {
        setState(() => controlsVisible = false);
      }
    });
  }

  void showControls() {
    if (!controlsVisible) setState(() => controlsVisible = true);
    scheduleHide();
  }

  void toggleControls() {
    setState(() => controlsVisible = !controlsVisible);
    scheduleHide();
  }

  /// [child] with the controls staying up for as long as it is being used.
  Widget keepsControls({required Widget child}) => Listener(
        onPointerDown: (_) {
          showControls();
          _hideTimer?.cancel();
        },
        onPointerUp: (_) => scheduleHide(),
        onPointerCancel: (_) => scheduleHide(),
        onPointerSignal: (_) => showControls(),
        child: child,
      );
}
