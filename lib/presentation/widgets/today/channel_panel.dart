import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/sport_event.dart';
import '../../../domain/services/event_schedule.dart' show channelLabel;
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_panel_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import '../video_player_controls.dart' show PlayerButtonTheme;
import 'event_tile.dart';
import 'feed_bar.dart';
import 'league_filter.dart' show FilterButton;
import 'player_title.dart' show channelDetail;
import 'your_channels.dart' show ChannelLogo;

/// A [player] that fills the screen and makes room for the [list] while that is
/// open: at the side or, on an upright screen, at the bottom.
class PlayerWithChannelList extends ConsumerWidget {
  const PlayerWithChannelList({
    super.key,
    required this.player,
    required this.list,
  });

  final Widget player;
  final Widget list;

  static const _listWidth = 360.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOpen = ref.watch(channelPanelOpenProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final Size(:width, :height) = constraints.biggest;
        final isUpright = height >= width;
        final sideWidth = isOpen && !isUpright
            ? min(
                _listWidth + MediaQuery.paddingOf(context).right,
                width * 0.55,
              )
            : 0.0;
        final sheetHeight = isOpen && isUpright ? height * 0.55 : 0.0;

        return Stack(
          fit: StackFit.expand,
          children: [
            // The video ends where the list starts, in one jump: resizing it
            // step by step would stutter.
            Positioned(
              left: 0,
              top: 0,
              right: sideWidth,
              bottom: sheetHeight,
              child: MediaQuery.removePadding(
                context: context,
                removeRight: isOpen && !isUpright,
                removeBottom: isOpen && isUpright,
                child: FocusTraversalGroup(child: player),
              ),
            ),
            if (isOpen)
              Positioned(
                left: isUpright ? 0 : null,
                top: isUpright ? null : 0,
                right: 0,
                bottom: 0,
                width: isUpright ? null : sideWidth,
                height: isUpright ? sheetHeight : null,
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: !isUpright,
                  removeTop: isUpright,
                  child: ClipRRect(
                    borderRadius: isUpright
                        ? const BorderRadius.vertical(top: Radius.circular(16))
                        : BorderRadius.zero,
                    child: list,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

enum _Tab { onNow, favorites, recent }

/// A row of the list: an event, or a channel.
typedef _Entry = ({SportEvent? event, Channel channel});

/// The list to change channels with while the video fills the rest of the
/// screen. Stays open, so that one can look around.
class ChannelPanel extends ConsumerStatefulWidget {
  const ChannelPanel({super.key});

  @override
  ConsumerState<ChannelPanel> createState() => _ChannelPanelState();
}

class _ChannelPanelState extends ConsumerState<ChannelPanel> {
  /// What the user has picked. Until then the first one that is not empty.
  _Tab? _picked;

  final _clicks = DoubleClickFilter();

  // Kept here because ref cannot be used in dispose.
  late final ChannelPanelNotifier _isOpen;

  @override
  void initState() {
    super.initState();
    _isOpen = ref.read(channelPanelOpenProvider.notifier);
  }

  @override
  void dispose() {
    // The player may be gone, and the next one must not start with the list
    // open. Not right now: the widgets that listen are being taken down.
    scheduleMicrotask(_isOpen.close);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final onNow = [
      for (final event in ref.watch(todayScheduleProvider).value?.onNow ??
          const <SportEvent>[])
        (event: event, channel: event.feeds.first.channel),
    ];
    final favorites = _entriesOf(ref.watch(favoriteChannelsProvider));
    final tab = _picked ??
        (onNow.isNotEmpty
            ? _Tab.onNow
            : favorites.isNotEmpty
                ? _Tab.favorites
                : _Tab.recent);
    final (entries, nothing) = switch (tab) {
      _Tab.onNow => (onNow, l10n.noGamesOnNow),
      _Tab.favorites => (favorites, l10n.noFavorites),
      _Tab.recent => (
          _entriesOf(ref.watch(recentlyWatchedChannelsProvider)),
          l10n.noRecent,
        ),
    };

    Widget button(_Tab value, String label, [int? count]) => FilterButton(
          label: label,
          count: count,
          isSelected: value == tab,
          onPressed: () => setState(() => _picked = value),
        );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.channelList,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _isOpen.close,
        },
        child: FocusTraversalGroup(
          child: Focus(
            focusNode: ref.watch(channelPanelFocusProvider),
            includeSemantics: false,
            child: Material(
              color: FlowColors.of(context).bar,
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 4, 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              children: [
                                button(_Tab.onNow, l10n.onNow, onNow.length),
                                button(
                                  _Tab.favorites,
                                  l10n.favorites,
                                  favorites.length,
                                ),
                                button(_Tab.recent, l10n.recent),
                              ],
                            ),
                          ),
                          PlayerButtonTheme(
                            child: IconButton(
                              icon: const Icon(Icons.close),
                              tooltip: l10n.closeChannelList,
                              onPressed: _isOpen.close,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: entries.isEmpty
                          ? _Nothing(nothing)
                          : _list(tab, entries),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [channels] as rows. One that is only used for events goes by its event, and
  /// several feeds of the same event are one row.
  List<_Entry> _entriesOf(List<Channel> channels) {
    final eventsByChannel = ref.watch(eventsByChannelProvider);
    final now = ref.watch(nowProvider);
    final seen = <String>{};
    final entries = <_Entry>[];
    for (final channel in channels) {
      final event = eventWatchedOn(channel, eventsByChannel, now);
      if (event == null ||
          event.feeds[event.feedIndexOf(channel.id)].isNetwork) {
        entries.add((event: null, channel: channel));
      } else if (seen.add(event.id)) {
        entries.add((event: event, channel: channel));
      }
    }
    return entries;
  }

  Widget _list(_Tab tab, List<_Entry> entries) => ListView.builder(
        key: PageStorageKey('channel-panel-${tab.name}'),
        // The page behind the panel may have a list of its own.
        primary: false,
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: entries.length,
        // A channel moves to the top of the recent ones when it is played. The
        // keyboard focus goes with it.
        findChildIndexCallback: (key) {
          final index = entries.indexWhere((entry) => _keyOf(entry) == key);
          return index == -1 ? null : index;
        },
        itemBuilder: (context, index) => _EntryRow(
          key: _keyOf(entries[index]),
          entry: entries[index],
          onTap: () {
            if (!_clicks.accepts()) return;
            final event = entries[index].event;
            if (event != null && tab == _Tab.onNow) {
              openEvent(ref, event);
            } else {
              _watch(entries[index]);
            }
          },
        ),
      );

  Key _keyOf(_Entry entry) => ValueKey(entry.event?.id ?? entry.channel.id);

  /// Play the channel of [entry], or stay on the feed of its event that is on.
  void _watch(_Entry entry) {
    final (:event, :channel) = entry;
    final isOn =
        event != null && event.id == ref.read(currentEventProvider)?.id;
    openChannel(ref, isOn ? ref.read(currentChannelProvider)! : channel);
  }
}

class _EntryRow extends ConsumerWidget {
  const _EntryRow({super.key, required this.entry, required this.onTap});

  final _Entry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:event, :channel) = entry;
    if (event == null) return _ChannelRow(channel: channel, onTap: onTap);
    return EventTile(
      event: event,
      now: ref.watch(nowProvider),
      isPlaying: ref.watch(
        currentEventProvider.select((current) => current?.id == event.id),
      ),
      onTap: onTap,
    );
  }
}

/// A regular channel: logo, name, what is on.
class _ChannelRow extends ConsumerWidget {
  const _ChannelRow({required this.channel, required this.onTap});

  final Channel channel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final isPlaying = ref.watch(
      currentChannelProvider.select((current) => current?.id == channel.id),
    );
    final event = eventOn(
      channel,
      ref.watch(eventsByChannelProvider),
      ref.watch(nowProvider),
    );
    final program = ref.watch(
      programsOnNowProvider.select((programs) => programs[channel.epgId]),
    );
    final detail = event?.title ?? channelDetail(context, channel, program);
    final small = TextStyle(
      color: isPlaying ? colors.onSelected : colors.muted,
      fontSize: 12,
      height: 1.35,
    );

    return Pressable(
      onTap: onTap,
      isSelected: isPlaying ? true : null,
      color: isPlaying ? colors.selected : Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.cardBorder)),
        ),
        child: Row(
          spacing: 12,
          children: [
            ChannelLogo(channel: channel),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    channelLabel(channel.name),
                    maxLines: detail == null ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                ],
              ),
            ),
            if (isPlaying)
              Text(
                AppLocalizations.of(context)!.eventPlaying,
                style: small.copyWith(fontWeight: FontWeight.w600),
              ),
          ],
        ),
      ),
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(24),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: FlowColors.of(context).muted, fontSize: 14),
      ),
    );
  }
}
