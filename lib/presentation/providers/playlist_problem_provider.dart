import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/playlist_problem.dart';

/// What went wrong when the playlists were loaded the last time, by playlist.
/// Those that were loaded are not in here.
class PlaylistProblemsNotifier extends Notifier<Map<int, PlaylistProblem>> {
  @override
  Map<int, PlaylistProblem> build() => const {};

  void set(int playlistId, PlaylistProblem problem) {
    if (state[playlistId] != problem) {
      state = {...state, playlistId: problem};
    }
  }

  void clear(int playlistId) {
    if (state.containsKey(playlistId)) {
      state = {...state}..remove(playlistId);
    }
  }
}

final playlistProblemsProvider =
    NotifierProvider<PlaylistProblemsNotifier, Map<int, PlaylistProblem>>(
  PlaylistProblemsNotifier.new,
);

/// Tells the user that a playlist could not be loaded. Every notice is a new
/// one, even if it says the same as the last.
class PlaylistNotice {
  // Not const: that would make two of them the same.
  PlaylistNotice(this.playlistId, this.problem, {required this.isAsked});

  final int playlistId;
  final PlaylistProblem problem;

  /// Whether the user has just asked for the playlist, and waits for it.
  final bool isAsked;
}

class PlaylistNoticeNotifier extends Notifier<PlaylistNotice?> {
  @override
  PlaylistNotice? build() => null;

  void show(PlaylistNotice notice) => state = notice;
}

final playlistNoticeProvider =
    NotifierProvider<PlaylistNoticeNotifier, PlaylistNotice?>(
  PlaylistNoticeNotifier.new,
);
