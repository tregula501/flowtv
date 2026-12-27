import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/cast_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/today_provider.dart';
import '../channel_grid.dart' show iconButtonStyle;
import '../common/press_shield.dart';
import '../today/event_card.dart' show cardLineHeight, pageClicksProvider;
import '../today/event_labels.dart';
import '../today/event_tile.dart' show spacePresses;
import '../today/feed_bar.dart' show openChannel;
import '../today/your_channels.dart' show ChannelLogo;
import 'guide_actions.dart';
import 'guide_toolbar.dart' show guideButtonStyle;

/// Tell more about [entry]: when it is on, what it is about, and which channels
/// have it.
Future<void> showGuideDetails(
  BuildContext context,
  GuideStation station,
  GuideEntry entry,
) async {
  // The second click of a double click may land here: the player that opens
  // next to the guide moves everything.
  final clicks = ProviderScope.containerOf(context, listen: false)
      .read(pageClicksProvider);
  if (!clicks.accepts()) return;

  final details = _Details(station: station, entry: entry);
  final overlay = Overlay.of(context, rootOverlay: true);
  final isPhone = MediaQuery.sizeOf(context).shortestSide < 600;
  final closed = isPhone
      ? showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => SafeArea(top: false, child: details),
        )
      : showDialog<void>(
          context: context,
          builder: (_) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: details,
            ),
          ),
        );
  // The second click of a double click would close them again.
  final shield = OverlayEntry(builder: (_) => const PressShield());
  overlay.insert(shield);
  await closed;
  shield
    ..remove()
    ..dispose();
}

class _Details extends ConsumerWidget {
  const _Details({required this.station, required this.entry});

  final GuideStation station;
  final GuideEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSurface;
    final muted = TextStyle(
      color: FlowColors.of(context).muted,
      fontSize: 13,
      height: cardLineHeight,
    );
    final hasChoice = station.channels.length > 1;
    final isSelected = ref.watch(currentChannelProvider.select((current) =>
        station.channels.any((channel) => channel.id == current?.id)));
    final isWorking =
        ref.watch(castControllerProvider.select((s) => s.isCasting))
            ? ref.watch(castControllerProvider.select((s) => s.failure == null))
            : ref.watch(playerControllerProvider
                .select((s) => s.isActive && s.error == null));
    final isPlaying = isSelected && isWorking;

    // Close first: on a phone the player takes the place of the page.
    void watch(VoidCallback start) {
      Navigator.pop(context);
      start();
    }

    return Shortcuts(
      shortcuts: spacePresses,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                namesRoute: true,
                                child: Text(
                                  entry.title,
                                  style: TextStyle(
                                    color: foreground,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                              if (entry.programTitle case final name?)
                                Text(name, style: muted),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: l10n.close,
                        style: iconButtonStyle(context, size: 48),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            ChannelLogo(channel: station.channel),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    station.name,
                                    style: TextStyle(
                                      color: foreground,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      height: cardLineHeight,
                                    ),
                                  ),
                                  Text(
                                    _time(context, ref.watch(nowProvider)),
                                    style: muted,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (entry.description case final description?) ...[
                          const SizedBox(height: 16),
                          Text(
                            description,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 14,
                              height: 1.45,
                            ),
                          ),
                        ],
                        if (hasChoice) ...[
                          const SizedBox(height: 16),
                          Semantics(
                            header: true,
                            child: Text(
                              l10n.stationChannels,
                              style: TextStyle(
                                color: foreground,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final channel in station.channels)
                                _ChannelButton(
                                  channel: channel,
                                  onPressed: () =>
                                      watch(() => openChannel(ref, channel)),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: Text(
                isPlaying
                    ? l10n.eventPlaying
                    : l10n.watchChannelNow(station.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                visualDensity: VisualDensity.standard,
              ).copyWith(
                side: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? BorderSide(color: foreground, width: 2)
                      : null,
                ),
              ),
              onPressed: isPlaying
                  ? null
                  : () => watch(() => openStation(ref, station)),
            ),
          ),
        ],
      ),
    );
  }

  /// "Today, 8:00 PM to 11:00 PM", or "Mon, Dec 28, 8:00 PM to 11:00 PM".
  String _time(BuildContext context, DateTime now) {
    final l10n = AppLocalizations.of(context)!;
    return [
      if (DateUtils.isSameDay(entry.start, now))
        l10n.today
      else
        DateFormat.MMMEd(l10n.localeName).format(entry.start),
      l10n.timeRange(
        timeLabel(context, entry.start),
        timeLabel(context, entry.end),
      ),
    ].join(', ');
  }
}

/// One of several channels that have the program. Its name can take several
/// lines: often only the end tells it from the others.
class _ChannelButton extends ConsumerWidget {
  const _ChannelButton({required this.channel, required this.onPressed});

  final Channel channel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(
      currentChannelProvider.select((current) => current?.id == channel.id),
    );
    final colors = FlowColors.of(context);
    return MergeSemantics(
      child: Semantics(
        selected: isPlaying,
        child: OutlinedButton(
          onPressed: onPressed,
          style: guideButtonStyle(
            context,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            foreground: isPlaying
                ? colors.onSelected
                : Theme.of(context).colorScheme.onSurface,
            background: isPlaying ? colors.selected : null,
            border: isPlaying ? colors.selected : colors.controlBorder,
          ),
          child: Text(channel.name),
        ),
      ),
    );
  }
}
