import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../../../domain/entities/sport_event.dart';
import '../../../domain/services/event_schedule.dart' show channelLabel;
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import 'event_labels.dart';
import 'your_channels.dart' show programDetail;

/// What the user knows [channel] by: the [event] it shows, or its name.
String channelTitle(Channel channel, SportEvent? event) =>
    event?.title ?? channelLabel(channel.name);

/// What the guide says is on, or else the category of [channel].
String? channelDetail(
  BuildContext context,
  Channel channel,
  EpgProgram? program,
) {
  if (program != null) return programDetail(context, channel, program);
  final group = channel.group ?? '';
  return group.isEmpty ? null : group;
}

/// What is playing: "Raiders at Titans" and "NFL, started 4:05 PM", or the name
/// of the channel and what the guide says is on.
class PlayerTitle extends ConsumerWidget {
  const PlayerTitle({super.key, this.overVideo = false});

  /// Larger and white, for the players that fill the screen. Also with the
  /// number of the feed, which the panel has below the video.
  final bool overVideo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channel = ref.watch(currentChannelProvider);
    if (channel == null) return const SizedBox.shrink();

    final event = ref.watch(currentEventProvider);
    final program = ref.watch(
      programsOnNowProvider.select((programs) => programs[channel.epgId]),
    );
    final feeds = event?.feeds.length ?? 0;
    final feedIndex = event?.feedIndexOf(channel.id) ?? -1;
    final detail = event == null
        ? channelDetail(context, channel, program)
        : [
            if (overVideo && feeds > 1 && feedIndex != -1)
              AppLocalizations.of(context)!.feedOf(feedIndex + 1, feeds),
            eventDetail(context, event, ref.watch(nowProvider)),
          ].join(', ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          channelTitle(channel, event),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: overVideo
                ? Colors.white
                : Theme.of(context).colorScheme.onSurface,
            fontSize: overVideo ? 18 : 16,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        if (detail != null)
          Text(
            detail,
            // On a narrow phone the number of the feed takes the room.
            maxLines: overVideo ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: overVideo ? Colors.white : FlowColors.of(context).muted,
              fontSize: overVideo ? 14 : 12,
              height: 1.35,
            ),
          ),
      ],
    );
  }
}

/// The star of the channel that is playing.
class PlayerFavoriteButton extends ConsumerWidget {
  const PlayerFavoriteButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final channel = ref.watch(currentChannelProvider);
    if (channel == null) return const SizedBox.shrink();

    return IconButton(
      isSelected: channel.isFavorite,
      icon: const Icon(Icons.star_border),
      selectedIcon: Icon(Icons.star, color: FlowColors.of(context).accent),
      tooltip:
          channel.isFavorite ? l10n.removeFromFavorites : l10n.addToFavorites,
      onPressed: () =>
          ref.read(channelManagerProvider).toggleFavorite(channel.id),
    );
  }
}
