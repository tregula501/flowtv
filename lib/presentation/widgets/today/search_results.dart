import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../channel_grid.dart';
import '../common/anchored_list.dart';
import '../common/app_error_view.dart';
import '../common/list_place.dart';
import '../common/skeleton.dart';
import 'event_card.dart';
import 'event_tile.dart';
import 'your_channels.dart';

/// Games and channels that match what the user is searching for.
class SearchResults extends ConsumerWidget {
  const SearchResults({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final query = ref.watch(channelSearchQueryProvider).trim();
    final events = ref.watch(searchedEventsProvider);
    final channels = ref.watch(searchedChannelsProvider);

    if (events.isEmpty && channels.isEmpty) {
      // That only means "nothing found" once the channels have been read.
      final stored = ref.watch(channelsProvider);
      if (stored.hasError && !stored.hasValue) {
        return AppErrorView(
          message: l10n.failedToLoadChannels,
          onRetry: () => ref.invalidate(channelsProvider),
        );
      }
      if (!stored.hasValue) {
        return compact ? const SkeletonList() : const SkeletonChannelGrid();
      }
      return _NothingFound(query: query);
    }

    final page = CustomScrollView(
      primary: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (events.isNotEmpty) ...[
          SliverHeading(l10n.games, count: events.length, compact: compact),
          SliverEvents(events: events, compact: compact),
        ],
        if (channels.isNotEmpty) ...[
          SliverHeading(
            l10n.channels,
            count: channels.length,
            compact: compact,
          ),
          _SliverChannels(channels: channels, compact: compact),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );
    return Shortcuts(
      shortcuts: spacePresses,
      child: AnchoredList(
        // Another search starts at the top again.
        id: 'search $query',
        layout: compact ? null : _layoutOf(context, ref, events, channels),
        playing: () => {
          if (ref.read(currentEventProvider) case final event?)
            ('games', event.id),
          if (ref.read(currentChannelProvider) case final channel?)
            ('channels', channel.id),
        },
        child: page,
      ),
    );
  }

  ListLayout Function(double width) _layoutOf(
    BuildContext context,
    WidgetRef ref,
    List<SportEvent> events,
    List<Channel> channels,
  ) {
    final heading = SliverHeading.heightIn(context);
    final eventGrid = SliverEvents.gridIn(context);
    final channelGrid = channelGridDelegate(context);
    final idle = ref.watch(idleChannelIdsProvider);
    final channelItems = [
      for (final channel in channels) channelItem(channel, idle),
    ];
    return (width) => ListLayout(
          [
            if (events.isNotEmpty)
              ListSection.grid(
                'games',
                [for (final event in events) event.id],
                above: heading,
                delegate: eventGrid,
                width: width,
              ),
            if (channels.isNotEmpty)
              ListSection.grid(
                'channels',
                channelItems,
                above: heading,
                delegate: channelGrid,
                width: width,
              ),
          ],
          below: 16,
        );
  }
}

class _SliverChannels extends ConsumerWidget {
  const _SliverChannels({required this.channels, required this.compact});

  final List<Channel> channels;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentId =
        ref.watch(currentChannelProvider.select((channel) => channel?.id));
    final onAir = compact ? null : ref.watch(onAirProvider);

    Widget item(BuildContext context, int index) {
      final channel = channels[index];
      final isPlaying = channel.id == currentId;
      void watch() {
        if (!ref.read(pageClicksProvider).accepts()) return;
        ref.read(watchControllerProvider).watch(channel);
      }

      void toggleFavorite() {
        if (!ref.read(pageClicksProvider).accepts()) return;
        ref.read(channelManagerProvider).toggleFavorite(channel.id);
      }

      if (compact) {
        return _ChannelRow(
          key: ValueKey(channel.id),
          channel: channel,
          isPlaying: isPlaying,
          onTap: watch,
          onFavoriteToggle: toggleFavorite,
        );
      }
      return ChannelTile(
        key: ValueKey(channel.id),
        channel: channel,
        isPlaying: isPlaying,
        onAir: onAir,
        onTap: watch,
        onFavoriteToggle: toggleFavorite,
      );
    }

    if (compact) {
      return SliverList.builder(itemCount: channels.length, itemBuilder: item);
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: ListSection.margin),
      sliver: SliverGrid.builder(
        gridDelegate: channelGridDelegate(context),
        itemCount: channels.length,
        itemBuilder: item,
      ),
    );
  }
}

/// A channel as a row: logo, name, what is on, star.
class _ChannelRow extends ConsumerWidget {
  const _ChannelRow({
    super.key,
    required this.channel,
    required this.isPlaying,
    required this.onTap,
    required this.onFavoriteToggle,
  });

  final Channel channel;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback onFavoriteToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final program = ref.watch(
      programsOnNowProvider.select((programs) => programs[channel.epgId]),
    );
    final detail = program == null
        ? channel.group
        : programDetail(context, channel, program);

    return Material(
      color: isPlaying ? colors.selected : Colors.transparent,
      shape: Border(bottom: BorderSide(color: colors.cardBorder)),
      child: Row(
        children: [
          Expanded(
            child: Pressable(
              onTap: onTap,
              isSelected: isPlaying ? true : null,
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    ChannelLogo(channel: channel),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            channel.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              height: cardLineHeight,
                            ),
                          ),
                          if (detail != null)
                            Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isPlaying
                                    ? colors.onSelected
                                    : colors.muted,
                                fontSize: 12,
                                height: cardLineHeight,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          FavoriteButton(
            isFavorite: channel.isFavorite,
            isOnSelected: isPlaying,
            size: 48,
            onPressed: onFavoriteToggle,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _NothingFound extends StatelessWidget {
  const _NothingFound({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    return Center(
      // The keyboard may leave little room.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(
              Icons.search_off,
              size: 48,
              color: FlowColors.of(context).muted,
            ),
            const SizedBox(height: 16),
            Text(
              AppLocalizations.of(context)!.nothingFoundFor(query),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}
