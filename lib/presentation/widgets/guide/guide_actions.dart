import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/entities/guide.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';
import '../../providers/epg_provider.dart';
import '../../providers/playlist_provider.dart';
import '../../providers/today_provider.dart';
import '../today/event_card.dart' show pageClicksProvider;
import '../today/feed_bar.dart' show openChannel;
import 'guide_details.dart';

/// Watch [station], or stay on the one of its channels that is on.
void openStation(WidgetRef ref, GuideStation station) {
  if (!ref.read(pageClicksProvider).accepts()) return;
  final currentId = ref.read(currentChannelProvider)?.id;
  openChannel(
    ref,
    station.channels.firstWhere(
      (channel) => channel.id == currentId,
      orElse: () => station.channel,
    ),
  );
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

/// Read the channels and the guide from the database again, after that has
/// failed.
void readGuideAgain(WidgetRef ref) {
  ref.invalidate(channelsProvider);
  ref.read(guideChangesProvider.notifier).reload();
}

/// Download the guide again, and say so if that is not possible.
Future<void> refreshGuide(BuildContext context, WidgetRef ref) async {
  // The user may be somewhere else by the time it fails.
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context)!;
  // An answer does not wait until an older message is gone.
  void say(String text) => messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  if ((ref.read(activePlaylistProvider)?.epgUrl ?? '').isEmpty) {
    say(l10n.noGuideAddress);
    return;
  }
  try {
    await ref.read(epgManagerProvider).fetchEpg();
  } catch (_) {
    // It is in the log already.
    say(l10n.refreshGuideFailed);
  }
}
