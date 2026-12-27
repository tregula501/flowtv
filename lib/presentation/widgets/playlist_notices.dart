import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/playlist_problem.dart';
import '../../data/datasources/local/drift/app_database.dart' show PlaylistType;
import '../../l10n/app_localizations.dart';
import '../providers/player_provider.dart';
import '../providers/playlist_problem_provider.dart';
import '../providers/playlist_provider.dart';
import 'edit_playlist_dialog.dart';

/// What went wrong, in a sentence. Null if nothing is known about it.
String? playlistProblemText(AppLocalizations l10n, PlaylistProblem problem) =>
    switch (problem) {
      PlaylistProblem.noAnswer => l10n.playlistProblemNoAnswer,
      PlaylistProblem.server => l10n.playlistProblemServer,
      PlaylistProblem.noList => l10n.playlistProblemNoList,
      PlaylistProblem.login => l10n.playlistProblemLogin,
      PlaylistProblem.empty => l10n.playlistProblemEmpty,
      PlaylistProblem.other => null,
    };

/// Says on whatever page is open that a playlist could not be loaded. Has to be
/// below a [ScaffoldMessenger] and above the navigator.
class PlaylistNotices extends ConsumerStatefulWidget {
  const PlaylistNotices({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<PlaylistNotices> createState() => _PlaylistNoticesState();
}

class _PlaylistNoticesState extends ConsumerState<PlaylistNotices> {
  /// Long enough to read it and to reach the button.
  static const _duration = Duration(seconds: 12);

  /// The notice on the screen, and the playlist it is about.
  ({int playlistId, ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar})?
      _shown;

  void _show(PlaylistNotice notice) {
    // Not over a video that fills the screen, unless the user waits for it.
    // The title of Today and the settings still tell it afterwards.
    if (!notice.isAsked && ref.read(playerControllerProvider).isFullscreen) {
      return;
    }
    final playlist = ref
        .read(playlistsProvider)
        .value
        ?.where((playlist) => playlist.id == notice.playlistId)
        .firstOrNull;
    if (playlist == null) return;

    final l10n = AppLocalizations.of(context)!;
    final reason = playlistProblemText(l10n, notice.problem);
    // The login of an Xtream account cannot be changed there.
    final canEdit = playlist.type == PlaylistType.m3u &&
        (notice.problem == PlaylistProblem.noList ||
            notice.problem == PlaylistProblem.empty);

    final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
    final bar = messenger.showSnackBar(SnackBar(
      content: Text([
        l10n.playlistNotLoaded(playlist.name),
        ?reason,
      ].join(' ')),
      duration: _duration,
      persist: false,
      showCloseIcon: true,
      // Below the text, the button would leave it only half of the width.
      actionOverflowThreshold: 0.5,
      action: SnackBarAction(
        label: canEdit ? l10n.edit : l10n.retry,
        onPressed: () => canEdit
            ? _edit(playlist.id)
            : ref.read(playlistManagerProvider).refreshPlaylistNow(playlist.id),
      ),
    ));
    _shown = (playlistId: playlist.id, bar: bar);
    bar.closed.then((_) {
      if (_shown?.bar == bar) _shown = null;
    });
  }

  void _edit(int playlistId) {
    final navigator = widget.navigatorKey.currentContext;
    // It may have been changed since.
    final playlist = ref
        .read(playlistsProvider)
        .value
        ?.where((playlist) => playlist.id == playlistId)
        .firstOrNull;
    if (navigator == null || playlist == null) return;
    showDialog<void>(
      context: navigator,
      builder: (_) => EditPlaylistDialog(playlist: playlist),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playlistNoticeProvider, (_, notice) {
      if (notice != null) _show(notice);
    });
    // It worked after all.
    ref.listen(playlistProblemsProvider, (_, problems) {
      final shown = _shown;
      if (shown == null || problems.containsKey(shown.playlistId)) return;
      _shown = null;
      shown.bar.close();
    });
    return widget.child;
  }
}
