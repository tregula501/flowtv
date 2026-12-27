import 'package:flutter/material.dart';

import '../../../domain/entities/sport_event.dart';
import '../../../l10n/app_localizations.dart';

/// "4:05 PM", or "16:05" if the device is set to 24 hours.
String timeLabel(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

/// "NFL", "Soccer"
String leagueLabel(AppLocalizations l10n, League league) => switch (league) {
      League.nfl => 'NFL',
      League.ncaaf => 'NCAAF',
      League.nba => 'NBA',
      League.ncaab => 'NCAAB',
      League.wnba => 'WNBA',
      League.nhl => 'NHL',
      League.mlb => 'MLB',
      League.soccer => l10n.leagueSoccer,
      League.fights => l10n.leagueFights,
      League.other => l10n.leagueOther,
    };

IconData leagueIcon(League league) => switch (league) {
      League.nfl || League.ncaaf => Icons.sports_football,
      League.nba || League.ncaab || League.wnba => Icons.sports_basketball,
      League.nhl => Icons.sports_hockey,
      League.mlb => Icons.sports_baseball,
      League.soccer => Icons.sports_soccer,
      League.fights => Icons.sports_mma,
      League.other => Icons.event,
    };

/// "NFL, started 4:05 PM" or "NFL, starts 8:20 PM". Never "live": the names of
/// the channels do not say whether a game is over.
String eventDetail(BuildContext context, SportEvent event, DateTime now) {
  final l10n = AppLocalizations.of(context)!;
  final league = leagueLabel(l10n, event.league);
  final time = timeLabel(context, event.start);
  return event.start.isAfter(now)
      ? l10n.leagueStartsAt(league, time)
      : l10n.leagueStartedAt(league, time);
}
