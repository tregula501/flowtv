import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/themes/motion.dart';
import '../../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../../l10n/app_localizations.dart';
import '../../providers/multiview_provider.dart';
import '../../providers/channel_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common/entrance.dart';
import '../../widgets/common/skeleton.dart';

class MultiViewScreen extends ConsumerStatefulWidget {
  const MultiViewScreen({super.key});

  @override
  ConsumerState<MultiViewScreen> createState() => _MultiViewScreenState();
}

class _MultiViewScreenState extends ConsumerState<MultiViewScreen> {
  final _focusNode = FocusNode();

  /// The channel that was playing on the home screen, resumed on the way out.
  Channel? _interruptedChannel;

  @override
  void initState() {
    super.initState();
    // Enable multi-view when screen opens
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(multiViewControllerProvider.notifier).enableMultiView();

      // The main player would keep sounding underneath, with no control here
      // to silence it, and hold one of the provider's connections.
      final mainPlayer = ref.read(playerControllerProvider.notifier);
      _interruptedChannel = mainPlayer.currentChannel;
      if (_interruptedChannel != null) mainPlayer.stop();
    });
  }

  /// Runs for every way out: the arrow, ESC and system back.
  Future<void> _onLeave() async {
    final multiView = ref.read(multiViewControllerProvider.notifier);
    final mainPlayer = ref.read(playerControllerProvider.notifier);
    final interrupted = _interruptedChannel;

    // Wait for the connections to close before opening another one.
    await multiView.disableMultiView();
    if (interrupted != null && mainPlayer.currentChannel == null) {
      await mainPlayer.playChannel(interrupted);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      // ESC to exit
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        Navigator.pop(context);
      }
      // Number keys 1-4 to switch audio
      if (event.logicalKey == LogicalKeyboardKey.digit1) {
        ref.read(multiViewControllerProvider.notifier).setActiveAudioSlot(0);
      }
      if (event.logicalKey == LogicalKeyboardKey.digit2) {
        ref.read(multiViewControllerProvider.notifier).setActiveAudioSlot(1);
      }
      if (event.logicalKey == LogicalKeyboardKey.digit3) {
        ref.read(multiViewControllerProvider.notifier).setActiveAudioSlot(2);
      }
      if (event.logicalKey == LogicalKeyboardKey.digit4) {
        ref.read(multiViewControllerProvider.notifier).setActiveAudioSlot(3);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final multiViewState = ref.watch(multiViewControllerProvider);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _onLeave();
      },
      child: KeyboardListener(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black87,
          title: Text(l10n.multiView),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            // Audio source indicator
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  const Icon(Icons.volume_up, size: 18),
                  const SizedBox(width: 4),
                  Text(
                    '${l10n.audio}${multiViewState.activeAudioSlot + 1}',
                    style: const TextStyle(fontSize: 14),
                  ),
                ],
              ),
            ),
            // Help button
            IconButton(
              icon: const Icon(Icons.help_outline),
              tooltip: l10n.keyboardShortcuts,
              onPressed: () => _showHelpDialog(),
            ),
          ],
        ),
        // Use Column/Row with Expanded to fill available space evenly
        body: Column(
          children: [
            // Top row
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _MultiViewTile(
                      slot: multiViewState.slots[0],
                      onAddChannel: () => _showChannelPicker(0),
                      onRemoveChannel: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .clearSlot(0),
                      onSetAudioActive: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .setActiveAudioSlot(0),
                    ),
                  ),
                  Expanded(
                    child: _MultiViewTile(
                      slot: multiViewState.slots[1],
                      onAddChannel: () => _showChannelPicker(1),
                      onRemoveChannel: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .clearSlot(1),
                      onSetAudioActive: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .setActiveAudioSlot(1),
                    ),
                  ),
                ],
              ),
            ),
            // Bottom row
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _MultiViewTile(
                      slot: multiViewState.slots[2],
                      onAddChannel: () => _showChannelPicker(2),
                      onRemoveChannel: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .clearSlot(2),
                      onSetAudioActive: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .setActiveAudioSlot(2),
                    ),
                  ),
                  Expanded(
                    child: _MultiViewTile(
                      slot: multiViewState.slots[3],
                      onAddChannel: () => _showChannelPicker(3),
                      onRemoveChannel: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .clearSlot(3),
                      onSetAudioActive: () => ref
                          .read(multiViewControllerProvider.notifier)
                          .setActiveAudioSlot(3),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  void _showChannelPicker(int slotIndex) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => _ChannelPickerSheet(
          scrollController: scrollController,
          onChannelSelected: (channel) {
            ref
                .read(multiViewControllerProvider.notifier)
                .setChannelInSlot(slotIndex, channel);
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  void _showHelpDialog() {
    final l10n = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.multiViewControls),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Keyboard Shortcuts:'),
            SizedBox(height: 8),
            Text('• 1-4: Switch audio to slot 1-4'),
            Text('• ESC: Exit multi-view'),
            SizedBox(height: 16),
            Text('Mouse Controls:'),
            SizedBox(height: 8),
            Text('• Click + to add a channel'),
            Text('• Click speaker icon to set audio'),
            Text('• Click X to remove a channel'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.ok),
          ),
        ],
      ),
    );
  }
}

class _MultiViewTile extends StatefulWidget {
  final MultiViewSlot slot;
  final VoidCallback onAddChannel;
  final VoidCallback onRemoveChannel;
  final VoidCallback onSetAudioActive;

  const _MultiViewTile({
    required this.slot,
    required this.onAddChannel,
    required this.onRemoveChannel,
    required this.onSetAudioActive,
  });

  @override
  State<_MultiViewTile> createState() => _MultiViewTileState();
}

class _MultiViewTileState extends State<_MultiViewTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        if (widget.slot.channel != null) {
          setState(() => _isHovered = !_isHovered);
        }
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedContainer(
        duration: MotionTokens.fast,
        curve: MotionTokens.toggle,
        decoration: BoxDecoration(
          border: Border.all(
            color: widget.slot.isAudioActive
                ? Theme.of(context).colorScheme.primary
                : Colors.grey.shade800,
            width: widget.slot.isAudioActive ? 3 : 1,
          ),
        ),
        child: Stack(
          children: [
            // Video or empty state
            if (widget.slot.channel != null && widget.slot.videoController != null)
              Video(
                controller: widget.slot.videoController!,
                controls: NoVideoControls,
              )
            else
              _buildEmptySlot(),

            // Buffering indicator
            if (widget.slot.isBuffering)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),

            // Error overlay
            if (widget.slot.error != null) _buildErrorOverlay(),

            // Controls overlay (on hover) — cross-fades in/out without ever
            // touching the Video sibling above.
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: MotionTokens.fast,
                switchInCurve: MotionTokens.toggle,
                switchOutCurve: MotionTokens.toggle,
                child: (_isHovered || widget.slot.channel == null)
                    ? _buildControlsOverlay()
                    : const SizedBox.shrink(),
              ),
            ),

            // Slot number badge
            Positioned(
              top: 8,
              left: 8,
              child: AnimatedSwitcher(
                duration: MotionTokens.fast,
                switchInCurve: MotionTokens.toggle,
                switchOutCurve: MotionTokens.toggle,
                child: Container(
                  // Key on audio-active so the badge cross-fades when audio
                  // routing changes for this slot.
                  key: ValueKey(widget.slot.isAudioActive),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: widget.slot.isAudioActive
                        ? Theme.of(context).colorScheme.primary
                        : Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${widget.slot.index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (widget.slot.isAudioActive) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.volume_up, color: Colors.white, size: 16),
                      ],
                    ],
                  ),
                ),
              ),
            ),

            // Channel name
            Positioned(
              bottom: 8,
              left: 8,
              right: 8,
              child: AnimatedSwitcher(
                duration: MotionTokens.fast,
                switchInCurve: MotionTokens.toggle,
                switchOutCurve: MotionTokens.toggle,
                child: widget.slot.channel != null
                    ? Container(
                        key: ValueKey(widget.slot.channel!.name),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          widget.slot.channel!.name,
                          style:
                              const TextStyle(color: Colors.white, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildEmptySlot() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      // Keyed so this placeholder keeps a stable identity and cross-fades under
      // the Video sibling without ever rebuilding it.
      key: const ValueKey('multiview-empty-slot'),
      color: Colors.grey.shade900,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.tv_off,
              size: 48,
              color: Colors.grey.shade600,
            ).animatedReveal(context),
            const SizedBox(height: 8),
            Text(
              l10n.slot(widget.slot.index + 1),
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.addChannel,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorOverlay() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      color: Colors.black54,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 32),
            const SizedBox(height: 8),
            Text(
              l10n.playbackError,
              style: TextStyle(color: Colors.red.shade300),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlsOverlay() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      color: Colors.black38,
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.slot.channel == null)
              // Add channel button
              IconButton(
                icon: const Icon(Icons.add_circle_outline, size: 48),
                color: Colors.white,
                onPressed: widget.onAddChannel,
                tooltip: l10n.addChannel,
              )
            else ...[
              // Set audio active button
              IconButton(
                icon: Icon(
                  widget.slot.isAudioActive ? Icons.volume_up : Icons.volume_off,
                  size: 32,
                ),
                color: widget.slot.isAudioActive ? Colors.amber : Colors.white,
                onPressed: widget.onSetAudioActive,
                tooltip: l10n.setAudioActive,
              ),
              const SizedBox(width: 16),
              // Change channel button
              IconButton(
                icon: const Icon(Icons.swap_horiz, size: 32),
                color: Colors.white,
                onPressed: widget.onAddChannel,
                tooltip: l10n.changeChannel,
              ),
              const SizedBox(width: 16),
              // Remove channel button
              IconButton(
                icon: const Icon(Icons.close, size: 32),
                color: Colors.red.shade300,
                onPressed: widget.onRemoveChannel,
                tooltip: l10n.removeChannel,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChannelPickerSheet extends ConsumerStatefulWidget {
  final ScrollController scrollController;
  final Function(Channel) onChannelSelected;

  const _ChannelPickerSheet({
    required this.scrollController,
    required this.onChannelSelected,
  });

  @override
  ConsumerState<_ChannelPickerSheet> createState() => _ChannelPickerSheetState();
}

class _ChannelPickerSheetState extends ConsumerState<_ChannelPickerSheet> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Channel> _filterChannels(List<Channel> channels) {
    if (_searchQuery.isEmpty) return channels;
    final query = _searchQuery.toLowerCase();
    return channels.where((channel) {
      return channel.name.toLowerCase().contains(query) ||
          (channel.group?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final channelsAsync = ref.watch(channelsProvider);

    return Column(
      children: [
        // Handle bar
        Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.grey.shade400,
            borderRadius: BorderRadius.circular(2),
          ),
        ),

        // Title
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            l10n.selectChannelTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),

        // Search bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: l10n.searchChannels,
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onChanged: (value) => setState(() => _searchQuery = value),
            autofocus: true,
          ),
        ),

        const SizedBox(height: 8),

        // Channel list
        Expanded(
          child: channelsAsync.when(
            loading: () => const SkeletonList(itemCount: 8, leadingSize: 40),
            error: (_, _) => Center(child: Text(l10n.failedToLoadChannels)),
            data: (channels) {
              final filteredChannels = _filterChannels(channels);
              if (filteredChannels.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.search_off, size: 48, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      Text(
                        l10n.noChannels,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                );
              }
              return ListView.builder(
                controller: widget.scrollController,
                itemCount: filteredChannels.length,
                itemBuilder: (context, index) {
                  final channel = filteredChannels[index];
                  return ListTile(
                    leading: channel.logoUrl != null
                        ? CachedNetworkImage(
                            imageUrl: channel.logoUrl!,
                            width: 40,
                            height: 40,
                            fit: BoxFit.contain,
                            errorWidget: (_, _, _) =>
                                const Icon(Icons.tv, size: 40),
                          )
                        : const Icon(Icons.tv, size: 40),
                    title: Text(channel.name),
                    subtitle: channel.group != null ? Text(channel.group!) : null,
                    trailing: channel.isFavorite
                        ? const Icon(Icons.star, color: Colors.amber, size: 20)
                        : null,
                    onTap: () => widget.onChannelSelected(channel),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
