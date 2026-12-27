import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../l10n/app_localizations.dart';
import '../../providers/channel_provider.dart';

/// The search of a home screen: in the header on PCs and tablets, in the app bar
/// on phones.
mixin HomeSearch<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  late final TextEditingController searchController;
  final searchFocus = FocusNode(debugLabel: 'Search');

  @override
  void initState() {
    super.initState();
    // A foldable phone may have been opened or closed during a search.
    searchController =
        TextEditingController(text: ref.read(channelSearchQueryProvider));
    ref.listenManual(channelSearchQueryProvider, (_, query) {
      if (query.isEmpty) searchController.clear();
    });
  }

  @override
  void dispose() {
    searchController.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  void clearSearch() {
    // The query may still wait for the user to finish typing.
    searchController.clear();
    ref.read(channelSearchQueryProvider.notifier).clear();
  }

  /// For the back button. Returns whether there was a search to close.
  bool closeSearch();

  /// For the back button. Returns whether another page was open.
  bool goToToday();
}

/// The search field gets a thick outline while it has the keyboard. The theme
/// gives fields none at all.
InputBorder focusedSearchBorder(BuildContext context) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(
        color: Theme.of(context).colorScheme.onSurface,
        width: 2,
      ),
    );

/// "Sat, Dec 26" next to "Today". The night until 4 AM belongs to the day before,
/// as it does in the list of games.
String todayLabel(BuildContext context, DateTime now) =>
    DateFormat.MMMEd(AppLocalizations.of(context)!.localeName)
        .format(DateTime(now.year, now.month, now.day, now.hour - 4));
