import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/playlist_problem.dart';
import '../../data/datasources/local/drift/app_database.dart' show PlaylistType;
import '../../l10n/app_localizations.dart';
import '../providers/channel_provider.dart';
import '../providers/multiview_provider.dart';
import '../providers/player_provider.dart';
import '../providers/playlist_problem_provider.dart';
import '../providers/playlist_provider.dart';
import 'category_sidebar.dart' show CategorySidebar;
import 'edit_playlist_dialog.dart';

/// What went wrong, in a sentence. Null if nothing is known about it.
String? playlistProblemText(AppLocalizations l10n, PlaylistProblem problem) =>
    switch (problem) {
      PlaylistProblem.noAnswer => l10n.playlistProblemNoAnswer,
      PlaylistProblem.server => l10n.playlistProblemServer,
      PlaylistProblem.noList => l10n.playlistProblemNoList,
      PlaylistProblem.login => l10n.playlistProblemLogin,
      PlaylistProblem.noLogin => l10n.playlistProblemNoLogin,
      PlaylistProblem.empty => l10n.playlistProblemEmpty,
      PlaylistProblem.tooLarge => l10n.playlistProblemTooLarge,
      PlaylistProblem.other => null,
    };

typedef _Bar = ScaffoldFeatureController<SnackBar, SnackBarClosedReason>;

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

  /// Where there is room for it between the sidebar, which has the settings at
  /// the bottom, and as much on the other side.
  static const _width = 640.0;
  static const _minScreenWidth = _width + 2 * CategorySidebar.width;

  /// The notice on the screen.
  ({PlaylistNotice notice, _Bar bar})? _shown;

  /// Whether there is nothing but video on the screen.
  bool get _isWatching {
    final player = ref.read(playerControllerProvider);
    if (player.isFullscreen || player.isPiPMode) return true;
    if (ref.read(multiViewControllerProvider).isEnabled) return true;
    // On a phone, as TouchHome sees it, the player has no other form.
    final isPhone = switch (Theme.of(context).platform) {
      TargetPlatform.android ||
      TargetPlatform.iOS =>
        MediaQuery.sizeOf(context).shortestSide < 600,
      _ => false,
    };
    return isPhone && ref.read(currentChannelProvider) != null;
  }

  void _close() {
    final bar = _shown?.bar;
    _shown = null;
    bar?.close();
  }

  /// A video does not have to share the screen with something that nobody has
  /// asked for. The title of Today and the settings tell it afterwards.
  void _makeWay() {
    if (_shown?.notice.isAsked == false && _isWatching) _close();
  }

  void _show(PlaylistNotice notice) {
    if (!notice.isAsked && _isWatching) return;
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

    final isWide = MediaQuery.sizeOf(context).width >= _minScreenWidth;
    // Nothing may wait in front of it: only the first one can be closed.
    final messenger = ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar();
    final bar = messenger.showSnackBar(SnackBar(
      content: Text([
        l10n.playlistNotLoaded(playlist.name),
        ?reason,
      ].join(' ')),
      duration: _duration,
      behavior: isWide ? SnackBarBehavior.floating : null,
      width: isWide ? _width : null,
      persist: false,
      showCloseIcon: true,
      // Below the text, the button would leave it only half of the width.
      actionOverflowThreshold: 0.5,
      action: notice.problem == PlaylistProblem.noLogin
          ? null
          : SnackBarAction(
              label: canEdit ? l10n.edit : l10n.retry,
              onPressed: () => canEdit
                  ? _edit(playlist.id)
                  : ref
                      .read(playlistManagerProvider)
                      .refreshPlaylistNow(playlist.id),
            ),
    ));
    _shown = (notice: notice, bar: bar);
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
      final playlistId = _shown?.notice.playlistId;
      if (playlistId != null && !problems.containsKey(playlistId)) _close();
    });
    ref.listen(
      playerControllerProvider
          .select((player) => player.isFullscreen || player.isPiPMode),
      (_, _) => _makeWay(),
    );
    ref.listen(
      multiViewControllerProvider.select((multiView) => multiView.isEnabled),
      (_, _) => _makeWay(),
    );
    ref.listen(
      currentChannelProvider.select((channel) => channel != null),
      (_, _) => _makeWay(),
    );
    return widget.child;
  }
}
