import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/entities/guide.dart';
import '../../providers/channel_provider.dart';
import '../../providers/today_provider.dart';
import '../../providers/watch_controller.dart';
import '../today/event_card.dart' show pageClicksProvider;
import 'guide_details.dart';

/// Watch [station], unless it is on already.
void openStation(WidgetRef ref, GuideStation station) {
  if (!ref.read(pageClicksProvider).accepts()) return;
  final currentId = ref.read(currentChannelProvider)?.id;
  if (station.channels.any((channel) => channel.id == currentId)) return;
  ref.read(watchControllerProvider).watch(station.channel);
}

/// Watch what is on, or tell more about what comes later.
void openEntry(
  BuildContext context,
  WidgetRef ref,
  GuideStation station,
  GuideEntry entry,
) {
  if (entry.isOnAt(ref.read(nowProvider))) {
    openStation(ref, station);
  } else {
    showGuideDetails(context, station, entry);
  }
}
