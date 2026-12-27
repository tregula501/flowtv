import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/themes/flow_colors.dart';
import '../../core/themes/motion.dart';
import '../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../../domain/entities/sport_event.dart';
import '../../l10n/app_localizations.dart';
import '../providers/channel_provider.dart';
import '../providers/today_provider.dart';
import '../providers/watch_controller.dart';
import 'channel_letter_avatar.dart';
import 'common/anchored_list.dart';
import 'common/app_error_view.dart';
import 'common/list_place.dart';
import 'common/skeleton.dart';
import 'today/event_card.dart' show pageClicksProvider;
import 'today/event_labels.dart';
import 'today/event_tile.dart';
import 'today/your_channels.dart' show programDetail;

/// [channels] with the [idle] ones, see [idleChannelIdsProvider], behind all
/// others.
List<Channel> idleLast(List<Channel> channels, Set<int> idle) {
  final byIdle = channels.groupListsBy((channel) => idle.contains(channel.id));
  return [...?byIdle[false], ...?byIdle[true]];
}

/// The channels of the selected list, in the order to show them. The list of all
/// channels keeps the order of the playlist.
final arrangedChannelsProvider = Provider<List<Channel>>((ref) {
  final channels = ref.watch(filteredChannelsProvider);
  final group = ref.watch(selectedGroupProvider);
  return group == null || group == todayFilterKey
      ? channels
      : idleLast(channels, ref.watch(idleChannelIdsProvider));
});

/// What the channels of a list show right now.
@immutable
class OnAir {
  const OnAir({
    required this.now,
    this.events = const {},
    this.programs = const {},
    this.idle = const {},
  });

  final DateTime now;

  /// By channel id, see [eventsByChannelProvider].
  final Map<int, List<SportEvent>> events;

  /// By guide id, see [programsOnNowProvider].
  final Map<String, EpgProgram> programs;

  /// By channel id, see [idleChannelIdsProvider].
  final Set<int> idle;

  SportEvent? eventOf(Channel channel) => eventOn(channel, events, now);

  EpgProgram? programOf(Channel channel) => programs[channel.epgId];

  bool isIdle(Channel channel) => idle.contains(channel.id);
}

/// For lists of channels to watch and hand to their tiles, so that not every
/// tile has to follow the clock.
final onAirProvider = Provider<OnAir>((ref) => OnAir(
      now: ref.watch(nowProvider.select((now) =>
          DateTime(now.year, now.month, now.day, now.hour, now.minute))),
      events: ref.watch(eventsByChannelProvider),
      programs: ref.watch(programsOnNowProvider),
      idle: ref.watch(idleChannelIdsProvider),
    ));

/// What [channel] is called among the feeds of [event] if it is only used for
/// events. Null for a TV channel that shows it: people know that one by its name
/// and logo.
String? eventSlotLabel(Channel channel, SportEvent? event) {
  final feed =
      event?.feeds.firstWhereOrNull((feed) => feed.channel.id == channel.id);
  return feed == null || feed.isNetwork ? null : feed.label;
}

/// What [channel] is called in the layout of a list with the [idle] ones at the
/// end. One that goes there gets another name: the page should not follow it.
int channelItem(Channel channel, Set<int> idle) =>
    idle.contains(channel.id) ? -channel.id : channel.id;

/// The channels of the selected list as tiles.
class ChannelGrid extends ConsumerWidget {
  const ChannelGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channels = ref.watch(arrangedChannelsProvider);
    final group = ref.watch(selectedGroupProvider);
    if (channels.isEmpty) {
      return NoChannels(
        placeholder: const SkeletonChannelGrid(),
        isFavorites: group == favoritesFilterKey,
      );
    }

    final onAir = ref.watch(onAirProvider);
    final currentId =
        ref.watch(currentChannelProvider.select((channel) => channel?.id));

    // The grid moves when the player opens. The second click of a double click
    // would hit another channel, or its star.
    void press(VoidCallback action) {
      if (ref.read(pageClicksProvider).accepts()) action();
    }

    final delegate = channelGridDelegate(context);
    final items = [
      for (final channel in channels) channelItem(channel, onAir.idle),
    ];
    return AnchoredList(
      id: 'channels $group',
      layout: (width) => ListLayout(
        [
          ListSection.grid(
            'channels',
            items,
            above: ListSection.margin,
            delegate: delegate,
            width: width,
          ),
        ],
        below: ListSection.margin,
      ),
      playing: () => {
        if (currentId != null) ('channels', currentId),
      },
      child: GridView.builder(
        primary: true,
        padding: const EdgeInsets.all(ListSection.margin),
        gridDelegate: delegate,
        itemCount: channels.length,
        itemBuilder: (context, index) {
          final channel = channels[index];
          return ChannelTile(
            channel: channel,
            isPlaying: channel.id == currentId,
            onAir: onAir,
            onTap: () => press(
                () => ref.read(watchControllerProvider).watch(channel)),
            onFavoriteToggle: () => press(() =>
                ref.read(channelManagerProvider).toggleFavorite(channel.id)),
          );
        },
      ),
    );
  }
}

/// In place of a list without channels: they are still being read, that has
/// failed, or there are none.
class NoChannels extends ConsumerWidget {
  const NoChannels({
    super.key,
    required this.placeholder,
    this.isFavorites = false,
  });

  /// Shown while the channels are being read.
  final Widget placeholder;
  final bool isFavorites;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final stored = ref.watch(channelsProvider);
    if (stored.hasError) {
      return AppErrorView(
        message: l10n.failedToLoadChannels,
        onRetry: () => ref.invalidate(channelsProvider),
      );
    }
    if (stored.isLoading) return placeholder;

    final theme = Theme.of(context);
    final muted = FlowColors.of(context).muted;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(
              isFavorites ? Icons.star_border : Icons.live_tv,
              size: 48,
              color: muted,
            ),
            const SizedBox(height: 16),
            Text(
              isFavorites ? l10n.noFavorites : l10n.noChannels,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (isFavorites) ...[
              const SizedBox(height: 8),
              Text(
                l10n.tapStarToFavorite,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One channel in a grid: its logo and name, or the event it is used for. Made
/// for the size that [channelGridDelegate] gives it.
class ChannelTile extends StatelessWidget {
  const ChannelTile({
    super.key,
    required this.channel,
    required this.isPlaying,
    required this.onTap,
    required this.onFavoriteToggle,
    this.onAir,
  });

  final Channel channel;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onFavoriteToggle;

  /// Without it, the tile only says which channel it is.
  final OnAir? onAir;

  static const _lineHeight = 1.35;

  @override
  Widget build(BuildContext context) {
    final colors = FlowColors.of(context);
    final event = onAir?.eventOf(channel);
    final slot = eventSlotLabel(channel, event);

    return Stack(
      fit: StackFit.expand,
      children: [
        Pressable(
          onTap: onTap,
          isSelected: isPlaying ? true : null,
          color: isPlaying ? colors.selected : colors.card,
          border: BorderSide(
            color: isPlaying ? colors.accent : colors.cardBorder,
          ),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: slot == null
                  ? _channel(context, event)
                  : _event(context, event!, slot),
            ),
          ),
        ),
        // In a corner of its own, where neither a logo nor a text is.
        PositionedDirectional(
          end: 2,
          bottom: 2,
          child: FavoriteButton(
            isFavorite: channel.isFavorite,
            isOnSelected: isPlaying,
            onPressed: onFavoriteToggle,
          ),
        ),
      ],
    );
  }

  /// A TV channel, with what is on under its name.
  List<Widget> _channel(BuildContext context, SportEvent? event) {
    final isIdle = onAir?.isIdle(channel) ?? false;
    final program = onAir?.programOf(channel);
    final detail = [
      if (isPlaying) AppLocalizations.of(context)!.eventPlaying,
      if (channel.channelNumber != null) '#${channel.channelNumber}',
      if (event != null)
        event.title
      else if (program != null)
        programDetail(context, channel, program),
    ].join(' • ');

    return [
      Expanded(
        child: Opacity(
          opacity: isIdle ? 0.6 : 1,
          child: _Logo(channel: channel),
        ),
      ),
      _bottom([
        Row(
          children: [
            Expanded(
              child: Text(
                channel.name,
                maxLines: detail.isEmpty ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isIdle
                      ? _small(context).color
                      : Theme.of(context).colorScheme.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: _lineHeight,
                ),
              ),
            ),
            if (channel.isLocked)
              Icon(
                Icons.lock,
                size: 14,
                color: Theme.of(context).colorScheme.error,
              ),
          ],
        ),
        if (detail.isNotEmpty)
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _small(context),
          ),
      ]),
    ];
  }

  List<Widget> _event(BuildContext context, SportEvent event, String slot) {
    final l10n = AppLocalizations.of(context)!;
    final small = _small(context);
    final smallBold = small.copyWith(fontWeight: FontWeight.w600);
    final now = onAir!.now;

    return [
      Row(
        children: [
          Icon(leagueIcon(event.league), size: 16, color: small.color),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              leagueLabel(l10n, event.league),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: smallBold,
            ),
          ),
          if (isPlaying)
            Expanded(
              child: Text(
                l10n.eventPlaying,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: smallBold,
              ),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Expanded(
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: EventNames(event: event, fontSize: 15),
        ),
      ),
      _bottom([
        Text(
          startLabel(context, event.start, now),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: event.start.isAfter(now)
              ? smallBold.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontWeight: FontWeight.w700,
                )
              : smallBold.copyWith(
                  color: startedColor(context, isPlaying: isPlaying),
                ),
        ),
        Text(
          slot,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: small,
        ),
      ]),
    ];
  }

  TextStyle _small(BuildContext context) {
    final colors = FlowColors.of(context);
    return TextStyle(
      color: isPlaying ? colors.onSelected : colors.muted,
      fontSize: 12,
      height: _lineHeight,
    );
  }

  /// Two lines next to the star.
  Widget _bottom(List<Widget> lines) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsetsDirectional.fromSTEB(0, 4, 26, 6),
        alignment: AlignmentDirectional.centerStart,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: lines,
        ),
      );
}

/// The logo on a dark plate, as many are white, or a placeholder.
class _Logo extends StatelessWidget {
  const _Logo({required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final placeholder = ChannelPlaceholder(channel: channel, fontSize: 20);
    final url = channel.logoUrl ?? '';
    return ExcludeSemantics(
      child: url.isEmpty
          ? placeholder
          : CachedNetworkImage(
              imageUrl: url,
              fadeInDuration: context.reduceMotion
                  ? Duration.zero
                  : MotionTokens.emphasized,
              imageBuilder: (context, image) => Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: FlowColors.of(context).logoPlate,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Image(image: image, fit: BoxFit.contain),
              ),
              placeholder: (_, _) => const ShimmerLogoPlaceholder(),
              errorWidget: (_, _, _) => placeholder,
            ),
    );
  }
}

/// The star of a channel in a list.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.isFavorite,
    required this.onPressed,
    this.isOnSelected = false,
    this.size = 44,
  });

  final bool isFavorite;
  final VoidCallback onPressed;

  /// Whether it is on the fill of the channel that is playing.
  final bool isOnSelected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    return IconButton(
      icon: Icon(isFavorite ? Icons.star : Icons.star_border),
      iconSize: 20,
      color: isFavorite
          ? colors.accent
          : isOnSelected
              ? colors.onSelected
              : colors.muted,
      tooltip: isFavorite ? l10n.removeFromFavorites : l10n.addToFavorites,
      style: iconButtonStyle(context, size: size),
      onPressed: onPressed,
    );
  }
}

/// For icon buttons of exactly [size], also on a PC, where they are smaller by
/// default. They get a thick outline while they have the keyboard focus.
ButtonStyle iconButtonStyle(BuildContext context, {double size = 44}) {
  final outline = Theme.of(context).colorScheme.onSurface;
  return IconButton.styleFrom(
    minimumSize: Size.square(size),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
  ).copyWith(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: outline, width: 2)
          : null,
    ),
  );
}
