import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';
import '../../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../../../domain/services/event_schedule.dart' show channelLabel;
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../channel_letter_avatar.dart';
import '../common/list_place.dart';
import 'event_card.dart';
import 'event_labels.dart';
import 'event_tile.dart';

/// The user's channels under their heading, with what is on. Nothing at all if
/// there are none.
class SliverYourChannels extends ConsumerWidget {
  const SliverYourChannels({super.key, this.compact = false});

  /// One row that scrolls sideways instead of a grid.
  final bool compact;

  /// 196 by 72, or more if the user has made texts larger: a line for the name
  /// and two for the program.
  static Size _cardIn(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return Size(
      82 + scaler.scale(114),
      72 +
          (scaler.scale(14) + 2 * scaler.scale(12) - 38).clamp(0, 100) *
              cardLineHeight,
    );
  }

  /// How the cards of [count] channels are laid out. A few get wider ones, for the
  /// name of the program.
  static SliverGridDelegate gridIn(BuildContext context, int count) {
    final card = _cardIn(context);
    return MinWidthGridDelegate(
      minWidth: card.width,
      maxWidth: 1.5 * card.width,
      maxColumns: count,
      height: card.height,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channels = ref.watch(yourChannelsProvider);
    if (channels.isEmpty) return const SliverToBoxAdapter();
    final size = _cardIn(context);

    Widget card(int index) => _ChannelCard(
          key: ValueKey(channels[index].id),
          channel: channels[index],
        );

    return SliverMainAxisGroup(
      slivers: [
        SliverHeading(
          AppLocalizations.of(context)!.yourChannels,
          compact: compact,
        ),
        if (compact)
          SliverToBoxAdapter(
            child: SizedBox(
              height: size.height,
              child: ListView.separated(
                key: const PageStorageKey('today-channels'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: channels.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, index) =>
                    SizedBox(width: size.width, child: card(index)),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: ListSection.margin),
            sliver: SliverGrid.builder(
              gridDelegate: gridIn(context, channels.length),
              itemCount: channels.length,
              itemBuilder: (_, index) => card(index),
            ),
          ),
      ],
    );
  }
}

class _ChannelCard extends ConsumerWidget {
  const _ChannelCard({super.key, required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = FlowColors.of(context);
    final program = ref.watch(
      programsOnNowProvider.select((programs) => programs[channel.epgId]),
    );
    final isPlaying = ref.watch(
      currentChannelProvider.select((current) => current?.id == channel.id),
    );

    return Pressable(
      onTap: () {
        if (!ref.read(pageClicksProvider).accepts()) return;
        ref.read(watchControllerProvider).watch(channel);
      },
      isSelected: isPlaying ? true : null,
      color: isPlaying ? colors.selected : colors.card,
      border: BorderSide(color: isPlaying ? colors.accent : colors.cardBorder),
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                ChannelLogo(channel: channel),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        channelLabel(channel.name),
                        maxLines: program == null ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: cardLineHeight,
                        ),
                      ),
                      if (program != null)
                        Text(
                          programDetail(context, channel, program),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color:
                                isPlaying ? colors.onSelected : colors.muted,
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
          if (program != null)
            PositionedDirectional(
              start: 1,
              end: 1,
              bottom: 1,
              height: 3,
              child: _Progress(program: program),
            ),
        ],
      ),
    );
  }
}

/// How much of [program] is over. Apart from the card, which does not change
/// with the clock.
class _Progress extends ConsumerWidget {
  const _Progress({required this.program});

  final EpgProgram program;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elapsed = ref.watch(nowProvider).difference(program.startTime);
    final length = program.endTime.difference(program.startTime);
    return FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: (elapsed.inMicroseconds / length.inMicroseconds).clamp(0, 1),
      child: ColoredBox(color: FlowColors.of(context).accent),
    );
  }
}

/// "Bowl game, until 9:00 PM", or "Until 9:00 PM" if the program is called like
/// the channel.
String programDetail(
  BuildContext context,
  Channel channel,
  EpgProgram program,
) {
  final l10n = AppLocalizations.of(context)!;
  final title = program.title.trim();
  final time = timeLabel(context, program.endTime);
  final saysNothing = title.isEmpty ||
      title.toLowerCase() == channelLabel(channel.name).toLowerCase();
  return saysNothing ? l10n.untilTime(time) : l10n.programUntil(title, time);
}

/// The logo of a channel on a plate, or a placeholder.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final url = channel.logoUrl ?? '';
    return ExcludeSemantics(
      child: SizedBox(
        width: 52,
        height: 38,
        child: url.isEmpty
            ? _placeholder()
            : CachedNetworkImage(
                imageUrl: url,
                fadeInDuration: context.reduceMotion
                    ? Duration.zero
                    : MotionTokens.emphasized,
                imageBuilder: (context, image) =>
                    _plate(context, Image(image: image, fit: BoxFit.contain)),
                placeholder: (context, _) => _plate(context, null),
                errorWidget: (_, _, _) => _placeholder(),
              ),
      ),
    );
  }

  Widget _plate(BuildContext context, Widget? logo) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: FlowColors.of(context).logoPlate,
          borderRadius: BorderRadius.circular(8),
        ),
        child: logo,
      );

  Widget _placeholder() => ChannelPlaceholder(channel: channel, fontSize: 13);
}
