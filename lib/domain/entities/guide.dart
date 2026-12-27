import 'package:flutter/foundation.dart';

import '../../data/datasources/local/drift/app_database.dart'
    show Channel, EpgProgram;
import '../services/event_schedule.dart' show channelLabel;
import 'sport_event.dart';

/// A station of the TV guide with every channel that shows its program. Lists
/// often have the same station several times, in different quality.
@immutable
class GuideStation {
  const GuideStation({required this.guideId, required this.channels});

  final String guideId;

  /// Never empty. The first one is the one to open.
  final List<Channel> channels;

  Channel get channel => channels.first;

  /// Without what tells its channels apart: "Tennis Channel (A)" and "Tennis
  /// Channel (S)" are the same station.
  String get name {
    final label = channelLabel(channel.name);
    final short = label.replaceFirst(_variant, '');
    return short.isEmpty ? label : short;
  }

  static final _variant = RegExp(
    r'(?:\s+(?:\((?:[A-Z]|SD|F?HD|UHD|4K)\)|SD|F?HD|UHD|4K|\d\d ?FPS|\*))+$|\*$',
    caseSensitive: false,
  );

  bool get isFavorite => channel.isFavorite;

  @override
  bool operator ==(Object other) =>
      other is GuideStation &&
      other.guideId == guideId &&
      listEquals(other.channels, channels);

  @override
  int get hashCode => Object.hash(guideId, Object.hashAll(channels));
}

/// A program of a station.
@immutable
class GuideEntry {
  const GuideEntry({required this.program, this.event});

  final EpgProgram program;

  /// The game it shows, if it is one that is known from elsewhere. Guides often
  /// only say "NFL Football".
  final SportEvent? event;

  DateTime get start => program.startTime;
  DateTime get end => program.endTime;

  String get title => event?.title ?? program.title.trim();

  /// What the guide calls it, if [title] is something else.
  String? get programTitle => event == null ? null : program.title.trim();

  bool isOnAt(DateTime time) => !time.isBefore(start) && time.isBefore(end);

  @override
  bool operator ==(Object other) =>
      other is GuideEntry && other.program == program && other.event == event;

  @override
  int get hashCode => Object.hash(program, event);
}
