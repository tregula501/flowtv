import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/guide_provider.dart';
import '../../providers/today_provider.dart';
import '../channel_grid.dart' show iconButtonStyle;
import '../common/anchored_list.dart';
import '../common/app_error_view.dart';
import '../common/list_place.dart';
import '../common/skeleton.dart';
import '../today/event_card.dart' show cardLineHeight;
import '../today/event_labels.dart';
import '../today/event_tile.dart' show Pressable;
import '../today/your_channels.dart' show ChannelLogo;
import 'grid_mover.dart';
import 'guide_actions.dart';
import 'guide_details.dart';

/// The guide where there is no room for a table: what each station shows at the
/// chosen time, and what comes next.
class GuideList extends ConsumerStatefulWidget {
  const GuideList({super.key});

  @override
  ConsumerState<GuideList> createState() => _GuideListState();
}

class _GuideListState extends ConsumerState<GuideList> {
  /// How far to look ahead for the next program.
  static const _ahead = Duration(hours: 12);

  /// How long the order is kept while the list follows the clock.
  static const _orderLasts = Duration(hours: 2);

  /// The time whose programs decide which stations come last. It does not move
  /// with the clock, or a station would leave its place under the finger of the
  /// user when its last program ends.
  late DateTime _orderedAt;

  /// As of the last build.
  ListPlace? _place;

  @override
  void initState() {
    super.initState();
    _orderedAt = ref.read(nowProvider);
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(guideFilterProvider);
    final time = ref.watch(guideTimeProvider);
    ref.listen(guideFilterProvider, (_, _) => _orderNow());
    ref.listen(guideTimeProvider, (_, _) => _orderNow());
    ref.listen(nowProvider, (_, now) {
      if (now.difference(_orderedAt) >= _orderLasts) setState(_orderNow);
    });

    // Apart from the programs that come next: which part of the guide has been
    // read first is anybody's guess.
    final orderedAt = time ?? _orderedAt;
    final then =
        ref.watch(guideProgramsProvider(guideWindow(orderedAt, orderedAt)));
    if (then.hasError && !then.hasValue) {
      return AppErrorView(
        message: AppLocalizations.of(context)!.failedToLoadGuide,
        onRetry: () => readGuideAgain(ref),
      );
    }
    final window = time == null
        ? ref.watch(nowProvider
            .select((now) => guideWindow(_orderedAt, now.add(_ahead))))
        : guideWindow(time, time.add(_ahead));
    final programs = ref.watch(guideProgramsProvider(window)).value;

    // Null while they are being read.
    final entries = then.hasValue ? programs : null;
    final byProgram = ref.watch(visibleStationsProvider).groupListsBy(
        (station) =>
            !then.hasValue ||
            (then.value![station.guideId] ?? const [])
                .any((entry) => entry.isOnAt(orderedAt)));
    final stations = [...?byProgram[true], ...?byProgram[false]];

    final playlistId = stations.firstOrNull?.channel.playlistId;
    final rowHeight = _rowHeight(context);
    return AnchoredList(
      id: 'guide list $playlistId $filter',
      place: _place = ref.read(gridPlaceProvider).rowsOf(playlistId, filter),
      layout: (_) => guideRows(stations, rowHeight: rowHeight),
      playing: () => rowsWith(ref.read(currentChannelProvider), stations),
      child: ListView.builder(
        primary: true,
        itemExtent: rowHeight,
        itemCount: stations.length,
        itemBuilder: (context, index) {
          final station = stations[index];
          return _StationRow(
            key: ValueKey(station.guideId),
            station: station,
            entries: entries == null
                ? null
                : entries[station.guideId] ?? const <GuideEntry>[],
            time: time,
          );
        },
      ),
    );
  }

  void _orderNow() {
    _orderedAt = ref.read(nowProvider);
    _place?.forget();
  }

  /// The same for all rows, whatever they show: three small lines and a title.
  double _rowHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return max(
      72,
      20 + (3 * scaler.scale(12) + scaler.scale(15)) * cardLineHeight,
    );
  }
}

/// What a station shows. Pressing it opens the program, a long press or a right
/// click tells more about it.
class _StationRow extends ConsumerWidget {
  const _StationRow({
    super.key,
    required this.station,
    required this.entries,
    required this.time,
  });

  final GuideStation station;

  /// Its programs around [time], or null while they are being read.
  final List<GuideEntry>? entries;

  /// Null to follow the clock.
  final DateTime? time;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final now = ref.watch(nowProvider);
    final at = time ?? now;
    final entry = entries?.firstWhereOrNull((entry) => entry.isOnAt(at));
    final next = entries?.firstWhereOrNull((entry) => entry.start.isAfter(at));
    final isOnNow = entry != null && entry.isOnAt(now);
    final isPlaying = ref.watch(currentChannelProvider.select((current) =>
        station.channels.any((channel) => channel.id == current?.id)));

    final small = TextStyle(
      color: isPlaying ? colors.onSelected : colors.muted,
      fontSize: 12,
      height: cardLineHeight,
    );
    final showDetails = entry == null
        ? null
        : () => showGuideDetails(context, station, entry);

    return Material(
      color: isPlaying ? colors.selected : Colors.transparent,
      shape: Border(bottom: BorderSide(color: colors.cardBorder)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: GestureDetector(
              onLongPress: showDetails == null
                  ? null
                  : Feedback.wrapForLongPress(showDetails, context),
              onSecondaryTap: showDetails,
              // It would be a second button around the first one.
              excludeFromSemantics: true,
              child: Pressable(
                onTap: () => entry == null
                    ? openStation(ref, station)
                    : openEntry(context, ref, station, entry),
                isSelected: isPlaying ? true : null,
                child: Semantics(
                  onLongPress: showDetails,
                  child: _content(context, entry, next, now, small),
                ),
              ),
            ),
          ),
          Center(child: _button(context, ref, entry, isOnNow, isPlaying)),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  /// Logo and texts, with a line at the bottom for how much of [entry] is over.
  Widget _content(
    BuildContext context,
    GuideEntry? entry,
    GuideEntry? next,
    DateTime now,
    TextStyle small,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 12,
            children: [
              Opacity(
                opacity: entry == null && entries != null ? 0.6 : 1,
                child: ChannelLogo(channel: station.channel),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _line(station.name, small),
                    if (entries == null)
                      const ShimmerBox(
                        width: 140,
                        height: 12,
                        margin: EdgeInsets.only(top: 6),
                      )
                    else if (entry == null)
                      _line(l10n.nothingListed, small)
                    else ...[
                      _line(
                        entry.title,
                        TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: cardLineHeight,
                        ),
                      ),
                      _line(
                        l10n.timeRange(
                          timeLabel(context, entry.start),
                          timeLabel(context, entry.end),
                        ),
                        small,
                      ),
                    ],
                    if (next != null)
                      Row(
                        children: [
                          Flexible(
                            child: _line(l10n.nextProgram(next.title), small),
                          ),
                          // Never cut off by a long title.
                          Text(
                            ' ${startLabel(context, next.start, time ?? now)}',
                            style: small,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (entry != null && entry.isOnAt(now))
          PositionedDirectional(
            start: 80,
            end: 16,
            bottom: 1,
            height: 3,
            child: _Progress(entry: entry, now: now),
          ),
      ],
    );
  }

  Widget _line(String text, TextStyle style) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);

  /// Says what pressing the row does: watch it now, or read about it.
  Widget _button(
    BuildContext context,
    WidgetRef ref,
    GuideEntry? entry,
    bool isOnNow,
    bool isPlaying,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final colors = FlowColors.of(context);
    Widget button(IconData icon, String tooltip, VoidCallback onPressed) =>
        IconButton(
          icon: Icon(icon),
          color: isPlaying ? colors.onSelected : colors.muted,
          tooltip: tooltip,
          style: iconButtonStyle(context, size: 48),
          onPressed: onPressed,
        );

    if (entry != null && (!isOnNow || isPlaying)) {
      return button(Icons.info_outline, l10n.aboutProgram,
          () => showGuideDetails(context, station, entry));
    }
    if (isPlaying) return const SizedBox(width: 48);
    return button(Icons.play_arrow, l10n.watchChannel(station.name),
        () => openStation(ref, station));
  }
}

/// How much of a program is over.
class _Progress extends StatelessWidget {
  const _Progress({required this.entry, required this.now});

  final GuideEntry entry;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final elapsed = now.difference(entry.start).inSeconds;
    final length = entry.end.difference(entry.start).inSeconds;
    return FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: (elapsed / length).clamp(0, 1),
      child: ColoredBox(color: FlowColors.of(context).accent),
    );
  }
}
