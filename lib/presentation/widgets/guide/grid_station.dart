import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../today/event_card.dart' show cardLineHeight;
import '../today/your_channels.dart' show ChannelLogo;
import 'guide_actions.dart';

/// The station at the left of its programs. Pressing it plays it.
class GridStation extends ConsumerWidget {
  const GridStation({
    super.key,
    required this.station,
    required this.isNarrow,
    required this.isFocused,
  });

  final GuideStation station;

  /// With a small name below the logo instead of next to it.
  final bool isNarrow;

  /// Whether the keyboard is here.
  final bool isFocused;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final foreground = Theme.of(context).colorScheme.onSurface;
    final isPlaying = ref.watch(currentChannelProvider.select((current) =>
        station.channels.any((channel) => channel.id == current?.id)));
    void open() => openStation(ref, station);

    // Lower where the name needs the room below it.
    final logo = SizedBox(
      width: 52,
      height: isNarrow ? 28 : 38,
      child: ChannelLogo(channel: station.channel),
    );
    final name = Text(
      station.name,
      // Stations of one family only differ at the end of their names.
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: isNarrow ? TextAlign.center : null,
      style: TextStyle(
        color: isPlaying ? colors.onSelected : foreground,
        fontSize: isNarrow ? 12 : 13,
        fontWeight: FontWeight.w600,
        height: isNarrow ? 1.2 : cardLineHeight,
      ),
    );
    final label = AppLocalizations.of(context)!.watchChannel(station.name);
    return Semantics(
      container: true,
      button: true,
      focused: isFocused,
      selected: isPlaying ? true : null,
      label: label,
      onTap: open,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: isPlaying ? colors.selected : Colors.transparent,
          child: InkWell(
            onTap: open,
            canRequestFocus: false,
            child: Container(
              padding: isNarrow
                  ? const EdgeInsets.fromLTRB(4, 2, 7, 2)
                  : const EdgeInsets.fromLTRB(13, 3, 10, 3),
              foregroundDecoration: BoxDecoration(
                border: isFocused
                    ? Border.all(color: foreground, width: 2)
                    : Border(
                        left: BorderSide(
                          color: isPlaying ? colors.accent : Colors.transparent,
                          width: 3,
                        ),
                      ),
              ),
              child: isNarrow
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [logo, const SizedBox(height: 2), name],
                    )
                  : Row(
                      children: [
                        logo,
                        const SizedBox(width: 10),
                        Expanded(child: name),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
