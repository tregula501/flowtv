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
    // The first one of the playlist. [channel] changes with every visit, and
    // the station must not be called something else each time.
    final first = channels.reduce((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return (order != 0 ? order : a.id.compareTo(b.id)) <= 0 ? a : b;
    });
    final label = channelLabel(first.name);
    final short = label.replaceFirst(_variant, '').trim();
    return short.isEmpty ? label : short;
  }

  static const _quality =
      r'(?:SD|F?HD|UHD|[48]K|HEVC|H\.?26[45]|\d{3,4}p|\d\d ?FPS)';

  /// One letter in brackets is the source of a channel. But "HBO (E)" and
  /// "HBO (W)", for the East and the West, are two stations.
  static final _variant = RegExp(
    '(?:\\s+(?:\\((?:[A-DF-VX-Z]|$_quality(?:/$_quality)*)\\)|$_quality|\\*))+\$'
    r'|\*$',
    caseSensitive: false,
  );

  bool get isFavorite => channels.any((channel) => channel.isFavorite);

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

  String get title => event?.title ?? _plainTitle;

  /// What the guide calls it, if [title] is something else.
  String? get programTitle {
    final plain = _plainTitle;
    return event == null || plain.toLowerCase() == title.toLowerCase()
        ? null
        : plain;
  }

  /// What it is about, or null if the guide does not say.
  String? get description {
    final plain = program.description
        ?.replaceAll(_topic, '')
        .replaceAll(_tagInText, '')
        .trim();
    return plain == null || plain.isEmpty ? null : plain;
  }

  String get _plainTitle {
    final written = program.title.replaceAll(_spaces, ' ').trim();
    final plain = written
        .replaceAll(_topic, '')
        .replaceFirst(_tagInFront, '')
        .replaceFirst(_tagBehind, '')
        .trim();
    return plain.isEmpty ? written : plain;
  }

  static final _spaces = RegExp(r'\s+');

  /// Some guides mark what is live or new: "[LIVE]: NBA Basketball [NEW]". That
  /// is not a part of the title, and says nothing about right now.
  static final _tagInFront =
      RegExp(r'^(?:(?:\[(?:LIVE|NEW)\]:?|(?:LIVE|NEW):)\s*)+', caseSensitive: false);
  static final _tagBehind = RegExp(
      r'(?:\s*(?:\[(?:LIVE|NEW)\]|\((?:LIVE|NEW)\)|ᴸᶦᵛᵉ|ᴺᵉʷ))+$',
      caseSensitive: false);

  // Less than in a title: a sentence can begin with "Live:", or have a "[new]"
  // in it.
  static final _tagInText = RegExp(r'\[(?:LIVE|NEW)\]:? *');

  /// "⚽ [EPL] Premier League", but not "★★★ [2019]" or "20° [68°F]".
  static final _topic = RegExp(
      r'(?<!\S)[\p{Emoji_Presentation}\u{1F300}-\u{1FAFF}]\uFE0F?\s*\[[^\]]*\]\s*',
      unicode: true);

  bool isOnAt(DateTime time) => !time.isBefore(start) && time.isBefore(end);

  @override
  bool operator ==(Object other) =>
      other is GuideEntry && other.program == program && other.event == event;

  @override
  int get hashCode => Object.hash(program, event);
}
