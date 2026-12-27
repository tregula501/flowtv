import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../video_player_controls.dart' show MenuChoice, PlayerButtonTheme;

/// Watch [channel]. If it is on already it is left alone, as opening it again
/// would only interrupt it, unless it has failed or was paused.
void openChannel(WidgetRef ref, Channel channel) {
  final isCurrent = ref.read(currentChannelProvider)?.id == channel.id;
  // The provider is still closing the connection of the TV.
  if (isCurrent && ref.read(watchControllerProvider).isBringingBack) return;
  final isLoaded = isCurrent &&
      // The watch controller knows itself what to do about a TV.
      !ref.read(castControllerProvider).isConnected &&
      ref.read(playerControllerProvider).error == null &&
      ref.read(playerControllerProvider.notifier).currentChannel != null;
  if (!isLoaded) {
    ref.read(watchControllerProvider).watch(channel);
    return;
  }
  final player = ref.read(playerControllerProvider.notifier);
  if (!player.isPlaybackWanted) player.play();
}

/// Watch [event], or stay on it with the feed the user has picked.
void openEvent(WidgetRef ref, SportEvent event) {
  final current = ref.read(currentChannelProvider);
  final isWaiting = event.start.isAfter(ref.read(nowProvider));
  final isOn = ref.read(currentEventProvider)?.id == event.id ||
      isWaiting && event.feedIndexOf(current?.id) != -1;
  // A TV channel can be a feed of two events. If it is on already, it shows the
  // other one.
  final channel = isOn
      ? current
      : event.feeds
          .firstWhereOrNull((feed) => feed.channel.id != current?.id)
          ?.channel;
  if (channel != null) openChannel(ref, channel);
}

/// For lists in which the pressed row moves away. Whoever double clicks would
/// press the one that has taken its place as well.
class DoubleClickFilter {
  DateTime? _last;

  /// Whether this press is one of its own. To be asked once for each.
  bool accepts() {
    final now = clock.now();
    final last = _last;
    _last = now;
    return last == null || now.difference(last) >= kDoubleTapTimeout;
  }
}

/// Go on to the next feed of the current event, after the last one to the first.
void watchNextFeed(WidgetRef ref) {
  // Read now, not when the button was built: with quick presses each one has to
  // go on from the one before.
  final event = ref.read(currentEventProvider);
  if (event == null || event.feeds.length < 2) return;
  final index = event.feedIndexOf(ref.read(currentChannelProvider)?.id);
  final next = event.feeds[(index + 1) % event.feeds.length];
  ref.read(watchControllerProvider).watch(next.channel);
}

/// Which feed of the event is on, and the way to the others. Nothing if there is
/// only one.
class FeedBar extends ConsumerWidget {
  const FeedBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final event = ref.watch(currentEventProvider);
    final channelId =
        ref.watch(currentChannelProvider.select((channel) => channel?.id));
    if (event == null || event.feeds.length < 2) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    return PlayerButtonTheme(
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        alignment: Alignment.center,
        padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.cardBorder)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final hasRoom = constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(350);
            return SizedBox(
              width: double.infinity,
              // On two lines if the texts are too large for one.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _FeedMenu(event: event, channelId: channelId),
                  Padding(
                    // In line with the text of the button to the left of it,
                    // or above it.
                    padding: const EdgeInsets.only(left: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        if (hasRoom)
                          Flexible(
                            child: Text(
                              l10n.pictureFrozen,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(color: colors.muted, fontSize: 13),
                            ),
                          ),
                        const Flexible(child: NextFeedButton()),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// "Feed 1 of 6". Opens a menu with all of them.
class _FeedMenu extends ConsumerWidget {
  const _FeedMenu({required this.event, required this.channelId});

  final SportEvent event;

  /// The channel that is on.
  final int? channelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final foreground = Theme.of(context).colorScheme.onSurface;
    return PopupMenuButton<Channel>(
      tooltip: l10n.chooseFeed,
      icon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              l10n.feedOf(event.feedIndexOf(channelId) + 1, event.feeds.length),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Icon(Icons.arrow_drop_down, color: foreground),
        ],
      ),
      itemBuilder: (context) => [
        for (final feed in event.feeds)
          MenuChoice(
            label: feed.label,
            isChosen: feed.channel.id == channelId,
            value: feed.channel,
          ),
      ],
      onSelected: (channel) => openChannel(ref, channel),
    );
  }
}

/// "Try another feed"
class NextFeedButton extends ConsumerWidget {
  const NextFeedButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final border = FlowColors.of(context).controlBorder;
    final foreground = theme.colorScheme.onSurface;
    return OutlinedButton(
      onPressed: () => watchNextFeed(ref),
      style: OutlinedButton.styleFrom(
        foregroundColor: foreground,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 13),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        textStyle: theme.textTheme.labelLarge
            ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      ).copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: foreground, width: 2)
              : BorderSide(color: border),
        ),
      ),
      child: Text(
        AppLocalizations.of(context)!.tryAnotherFeed,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
