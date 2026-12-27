import 'package:flutter/material.dart';

import '../../../domain/entities/sport_event.dart';

/// One event as a row: time, teams, league. Used in lists on every device.
class EventTile extends StatelessWidget {
  const EventTile({
    super.key,
    required this.event,
    required this.now,
    required this.onTap,
    this.isPlaying = false,
    this.showFeedCount = false,
  });

  final SportEvent event;
  final DateTime now;
  final VoidCallback onTap;
  final bool isPlaying;
  final bool showFeedCount;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
