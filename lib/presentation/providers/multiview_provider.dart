import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../core/utils/logger.dart';
import '../../core/utils/mpv_buffer_config.dart';
import '../../core/models/buffer_size.dart';
import '../../domain/services/connection_gate.dart';
import 'cast_provider.dart';
import 'channel_provider.dart';
import 'player_provider.dart'
    show
        isFatalPlayerError,
        playerControllerProvider,
        playerFactoryProvider;

/// Maximum number of views in multi-view mode
const int maxMultiViewChannels = 4;

/// Multi-view slot state
class MultiViewSlot {
  final int index;
  final Channel? channel;
  final Player? player;
  final VideoController? videoController;
  final bool isPlaying;
  final bool isBuffering;
  final bool isAudioActive;
  final String? error;

  MultiViewSlot({
    required this.index,
    this.channel,
    this.player,
    this.videoController,
    this.isPlaying = false,
    this.isBuffering = false,
    this.isAudioActive = false,
    this.error,
  });

  MultiViewSlot copyWith({
    Channel? channel,
    Player? player,
    VideoController? videoController,
    bool? isPlaying,
    bool? isBuffering,
    bool? isAudioActive,
    String? error,
    bool clearChannel = false,
    bool clearError = false,
    bool clearPlayer = false,
  }) {
    return MultiViewSlot(
      index: index,
      channel: clearChannel ? null : (channel ?? this.channel),
      player: clearPlayer ? null : (player ?? this.player),
      videoController: clearPlayer ? null : (videoController ?? this.videoController),
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      isAudioActive: isAudioActive ?? this.isAudioActive,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Multi-view state
class MultiViewState {
  final List<MultiViewSlot> slots;
  final bool isEnabled;
  final int activeAudioSlot;

  const MultiViewState({
    required this.slots,
    this.isEnabled = false,
    this.activeAudioSlot = 0,
  });

  MultiViewState copyWith({
    List<MultiViewSlot>? slots,
    bool? isEnabled,
    int? activeAudioSlot,
  }) {
    return MultiViewState(
      slots: slots ?? this.slots,
      isEnabled: isEnabled ?? this.isEnabled,
      activeAudioSlot: activeAudioSlot ?? this.activeAudioSlot,
    );
  }
}

/// Multi-view controller notifier - migrated to Riverpod 3.x Notifier
class MultiViewControllerNotifier extends Notifier<MultiViewState> {
  // Use medium buffer for multi-view (balance between stability and resources)
  static const BufferSize _bufferSize = BufferSize.medium;

  /// Per-slot stream subscriptions so we can cancel them individually
  final Map<int, List<StreamSubscription>> _slotSubscriptions = {};

  /// The live player of each slot. Kept outside [state] because riverpod does
  /// not allow reading state while the provider is being disposed.
  final Map<int, Player> _players = {};

  @override
  MultiViewState build() {
    // Clean up from any prior build() call (Notifier.build() re-runs on invalidation)
    disposeAllPlayers();

    // Initialize slots with null players (lazy initialization)
    final slots = <MultiViewSlot>[];
    for (int i = 0; i < maxMultiViewChannels; i++) {
      slots.add(MultiViewSlot(
        index: i,
        isAudioActive: i == 0, // First slot has audio by default
      ));
    }

    // Register disposal callback
    ref.onDispose(() {
      disposeAllPlayers();
    });

    return MultiViewState(slots: slots, activeAudioSlot: 0);
  }

  /// Create a Player and VideoController for a given slot index.
  /// Returns the (player, videoController) pair.
  (Player, VideoController?) _createPlayerForSlot(int slotIndex) {
    // Calculate buffer size: 4MB per second for high-bitrate streams
    final bufferBytes = _bufferSize.durationSeconds * 4 * 1024 * 1024;

    final (player, videoController) = ref.read(playerFactoryProvider)(
      PlayerConfiguration(bufferSize: bufferBytes),
    );
    _players[slotIndex] = player;

    // Set up listeners for the player
    _setupPlayerListeners(slotIndex, player);

    // Apply MPV-specific buffer settings
    _applyBufferSettings(player, slotIndex);

    AppLogger.info('MultiView slot $slotIndex: Player created (lazy init)');

    return (player, videoController);
  }

  /// Dispose a single slot's player and cancel its subscriptions
  Future<void> _disposeSlotPlayer(int slotIndex) async {
    for (final sub in _slotSubscriptions.remove(slotIndex) ?? const []) {
      sub.cancel();
    }
    final player = _players.remove(slotIndex);
    if (player == null) return;
    _releasedAt = clock.now();
    try {
      await player.dispose();
    } catch (e) {
      AppLogger.warning('MultiView slot $slotIndex: Dispose failed: $e');
    }
  }

  /// When a tile last gave up its connection to the provider.
  DateTime? get releasedAt => _releasedAt;
  DateTime? _releasedAt;

  /// Players that are still being torn down.
  Future<void> _disposing = Future.value();

  /// Dispose all active players and cancel all subscriptions. Also waits for
  /// those that were on their way out already.
  Future<void> disposeAllPlayers() {
    // Detach everything first: a slot may get a new player while the old ones
    // are still being torn down.
    final players = _players.values.toList();
    if (players.isNotEmpty) _releasedAt = clock.now();
    _players.clear();
    for (final sub in _slotSubscriptions.values.expand((subs) => subs)) {
      sub.cancel();
    }
    _slotSubscriptions.clear();

    return _disposing = _disposeOneByOne(players, after: _disposing);
  }

  /// Tearing down several players at once can crash media_kit on Windows.
  static Future<void> _disposeOneByOne(
    List<Player> players, {
    required Future<void> after,
  }) async {
    await after;
    for (final player in players) {
      try {
        await player.dispose();
      } catch (e) {
        AppLogger.warning('MultiView: Dispose failed: $e');
      }
    }
  }

  /// Apply MPV-specific buffer settings for stable streaming
  Future<void> _applyBufferSettings(Player player, int slotIndex) async {
    await applyMpvBufferSettings(
      player,
      _bufferSize,
      logPrefix: 'MultiView slot $slotIndex',
    );
  }

  void _setupPlayerListeners(int index, Player player) {
    final subs = <StreamSubscription>[];

    subs.add(
      player.stream.playing.listen((playing) {
        // When playback starts successfully, clear any previous error
        if (playing) {
          _updateSlot(index, (slot) => slot.copyWith(isPlaying: true, clearError: true));
        } else {
          _updateSlot(index, (slot) => slot.copyWith(isPlaying: false));
        }
      }),
    );

    subs.add(
      player.stream.buffering.listen((buffering) {
        _updateSlot(index, (slot) => slot.copyWith(isBuffering: buffering));
      }),
    );

    subs.add(
      player.stream.error.listen((error) {
        if (error.isEmpty) return;
        AppLogger.error('MultiView slot $index error: $error');
        // A tile that shows a picture gets over it. If not, the stream ends.
        final isShowing = player.state.position > Duration.zero;
        if (isShowing && !isFatalPlayerError(error)) return;
        _updateSlot(index, (slot) => slot.copyWith(error: error));
      }),
    );

    subs.add(
      player.stream.completed.listen((completed) {
        if (!completed) return;
        AppLogger.warning('MultiView slot $index: Stream ended');
        _updateSlot(index, (slot) => slot.copyWith(error: 'Stream ended'));
      }),
    );

    subs.add(
      player.stream.position.listen((position) {
        if (position > Duration.zero && state.slots[index].error != null) {
          _updateSlot(index, (slot) => slot.copyWith(clearError: true));
        }
      }),
    );

    _slotSubscriptions[index] = subs;
  }

  void _updateSlot(int index, MultiViewSlot Function(MultiViewSlot) updater) {
    if (index < 0 || index >= state.slots.length) return;
    final oldSlot = state.slots[index];
    final newSlot = updater(oldSlot);
    // Skip state update if nothing actually changed
    if (identical(oldSlot, newSlot)) return;
    if (newSlot.isPlaying == oldSlot.isPlaying &&
        newSlot.isBuffering == oldSlot.isBuffering &&
        newSlot.isAudioActive == oldSlot.isAudioActive &&
        newSlot.error == oldSlot.error &&
        newSlot.channel == oldSlot.channel &&
        newSlot.player == oldSlot.player &&
        newSlot.videoController == oldSlot.videoController) {
      return;
    }
    final newSlots = List<MultiViewSlot>.from(state.slots);
    newSlots[index] = newSlot;
    state = state.copyWith(slots: newSlots);
  }

  /// What was playing on the home screen when multi-view was opened. Kept here
  /// and not in the screen, so that it survives leaving and coming straight
  /// back.
  ({Channel channel, bool wasPlaying, Duration filmPosition})? _interrupted;

  /// How often multi-view was opened.
  int _visit = 0;

  /// Open multi-view.
  ///
  /// The main player has to go: it would keep sounding underneath, with no
  /// control to silence it, and hold one of the provider's connections.
  void enter() {
    state = state.copyWith(isEnabled: true);
    AppLogger.info('Multi-view enabled');

    final closing = [
      // A TV that has gone away may still be served.
      ref.read(castControllerProvider.notifier).releaseStream(),
    ];

    final mainPlayer = ref.read(playerControllerProvider.notifier);
    final channel = mainPlayer.currentChannel;
    if (channel != null) {
      resumeOnLeave(
        channel,
        wasPlaying: mainPlayer.isPlaybackWanted,
        filmPosition: mainPlayer.filmPosition,
      );
      closing.add(mainPlayer.stop());
    }
    unawaited(_goOnInFirstSlot(Future.wait(closing)));
  }

  /// Show what was interrupted in the first slot, once nothing holds a
  /// connection any more. Leaving gives it back to the main player.
  Future<void> _goOnInFirstSlot(Future<void> closing) async {
    final visit = ++_visit;
    await closing;
    // Coming straight back, the tiles of the last visit may still be there.
    await _disposing;

    final interrupted = _interrupted;
    if (visit != _visit ||
        !state.isEnabled ||
        state.slots[0].channel != null ||
        interrupted == null ||
        !interrupted.wasPlaying ||
        interrupted.channel.isVod) {
      return;
    }
    // As in [leave]: it may be on the TV, or have been closed.
    if (ref.read(castControllerProvider).isConnected ||
        ref.read(currentChannelProvider)?.id != interrupted.channel.id) {
      return;
    }
    // No louder than it was: nobody has asked for the sound.
    final mainPlayer = ref.read(playerControllerProvider);
    await setChannelInSlot(
      0,
      interrupted.channel,
      volume: mainPlayer.isMuted ? 0 : mainPlayer.volume * 100,
    );
  }

  /// Close the tiles that show [channel], because it goes to the TV.
  Future<void> giveUp(Channel channel) async {
    for (var i = 0; i < state.slots.length; i++) {
      if (state.slots[i].channel?.id == channel.id) await clearSlot(i);
    }
    // Leaving multi-view may be closing them already.
    await _disposing;
  }

  /// Have [channel] take over the main player again once multi-view is closed.
  void resumeOnLeave(
    Channel channel, {
    bool wasPlaying = true,
    Duration filmPosition = Duration.zero,
  }) =>
      _interrupted = (
        channel: channel,
        wasPlaying: wasPlaying,
        filmPosition: filmPosition,
      );

  /// Close multi-view and give the main player back what it was playing.
  Future<void> leave() async {
    // Wait for the connections to close before opening another one.
    await disableMultiView();
    if (state.isEnabled) return; // opened again in the meantime

    final interrupted = _interrupted;
    _interrupted = null;
    if (interrupted == null) return;
    // It has moved to the TV meanwhile.
    if (ref.read(castControllerProvider).isConnected) return;

    // The player may have been closed, or used for something else, by now.
    final mainPlayer = ref.read(playerControllerProvider.notifier);
    final selected = ref.read(currentChannelProvider);
    if (selected?.id != interrupted.channel.id ||
        mainPlayer.currentChannel != null) {
      return;
    }
    if (interrupted.wasPlaying) {
      await mainPlayer.playChannel(interrupted.channel,
          startAt: interrupted.filmPosition);
    } else {
      mainPlayer.holdChannel(interrupted.channel,
          startAt: interrupted.filmPosition);
    }
  }

  /// Disable multi-view mode and dispose all active players
  Future<void> disableMultiView() async {
    // Clear the slots first so no video widget is left on a disposed player.
    final newSlots = state.slots
        .map((slot) => slot.copyWith(
              clearChannel: true,
              clearError: true,
              clearPlayer: true,
              isPlaying: false,
              isBuffering: false,
              isAudioActive: slot.index == 0,
            ))
        .toList();

    state = state.copyWith(
      isEnabled: false,
      slots: newSlots,
      activeAudioSlot: 0,
    );
    await disposeAllPlayers();
    AppLogger.info('Multi-view disabled, all players disposed');
  }

  static bool get _isInBackground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused;

  static Future<void> _untilShown() async {
    final shown = Completer<void>();
    final listener = AppLifecycleListener(onStateChange: (_) {
      if (!_isInBackground && !shown.isCompleted) shown.complete();
    });
    await shown.future;
    listener.dispose();
  }

  /// Add a channel to a specific slot (lazy-initializes the player if needed).
  /// [volume] is for the slot that may be heard.
  Future<void> setChannelInSlot(
    int slotIndex,
    Channel channel, {
    double volume = 100,
  }) async {
    if (slotIndex < 0 || slotIndex >= state.slots.length) return;

    final slot = state.slots[slotIndex];
    Player? player;

    try {
      // Lazy-initialize player if this slot doesn't have one yet
      if (slot.player == null) {
        final (newPlayer, newController) = _createPlayerForSlot(slotIndex);
        player = newPlayer;
        _updateSlot(
          slotIndex,
          (s) => s.copyWith(
            player: newPlayer,
            videoController: newController,
            channel: channel,
            clearError: true,
            isBuffering: true,
          ),
        );
      } else {
        player = slot.player!;
        // The provider would count both streams.
        await player.stop();
        _updateSlot(
          slotIndex,
          (s) => s.copyWith(
            channel: channel,
            clearError: true,
            isBuffering: true,
          ),
        );
      }

      // Players start at full volume. Only the active slot may be heard.
      await player.setVolume(slotIndex == state.activeAudioSlot ? volume : 0);

      final opened = player;
      bool isGone() =>
          _players[slotIndex] != opened ||
          state.slots[slotIndex].channel?.id != channel.id;
      final gate = ref.read(connectionGateProvider);
      await gate.wait(channel.streamUrl, isCancelled: isGone);
      // In the background a video stops by itself, but only one that plays.
      while (_isInBackground && !isGone()) {
        await _untilShown();
        await gate.wait(channel.streamUrl, isCancelled: isGone);
      }
      if (isGone()) return;

      await player.open(Media(channel.streamUrl));
      AppLogger.info('MultiView slot $slotIndex: Playing ${channel.name}');
    } catch (e) {
      // The slot was cleared or multi-view was closed while opening.
      if (player != null && _players[slotIndex] != player) return;
      AppLogger.error('MultiView slot $slotIndex: Failed to play', e);
      _updateSlot(slotIndex, (s) => s.copyWith(error: e.toString()));
    }
  }

  /// Clear a slot (stop playback, dispose player, free resources)
  Future<void> clearSlot(int slotIndex) async {
    if (slotIndex < 0 || slotIndex >= state.slots.length) return;

    _updateSlot(
      slotIndex,
      (s) => s.copyWith(
        clearChannel: true,
        clearError: true,
        clearPlayer: true,
        isPlaying: false,
        isBuffering: false,
      ),
    );
    await _disposeSlotPlayer(slotIndex);

    AppLogger.info('MultiView slot $slotIndex: Cleared and player disposed');
  }

  /// Set which slot has active audio
  void setActiveAudioSlot(int slotIndex) {
    if (slotIndex < 0 || slotIndex >= state.slots.length) return;

    state = state.copyWith(activeAudioSlot: slotIndex);
    _updateAudioState();
    AppLogger.info('MultiView audio active on slot $slotIndex');
  }

  /// Update audio state (mute/unmute based on active slot)
  void _updateAudioState() {
    final newSlots = <MultiViewSlot>[];

    for (int i = 0; i < state.slots.length; i++) {
      final slot = state.slots[i];
      final isActive = i == state.activeAudioSlot;

      // Mute all except active audio slot (only if player exists)
      slot.player?.setVolume(isActive ? 100 : 0);

      newSlots.add(slot.copyWith(isAudioActive: isActive));
    }

    state = state.copyWith(slots: newSlots);
  }

  /// Swap channels between two slots
  Future<void> swapSlots(int slot1, int slot2) async {
    if (slot1 < 0 ||
        slot1 >= state.slots.length ||
        slot2 < 0 ||
        slot2 >= state.slots.length) {
      return;
    }

    final channel1 = state.slots[slot1].channel;
    final channel2 = state.slots[slot2].channel;

    // Stop both (only if players exist)
    await state.slots[slot1].player?.stop();
    await state.slots[slot2].player?.stop();

    // Swap channels
    if (channel2 != null) {
      await setChannelInSlot(slot1, channel2);
    } else {
      await clearSlot(slot1);
    }

    if (channel1 != null) {
      await setChannelInSlot(slot2, channel1);
    } else {
      await clearSlot(slot2);
    }

    AppLogger.info('MultiView: Swapped slots $slot1 and $slot2');
  }

  /// Get count of active slots
  int get activeSlotCount =>
      state.slots.where((s) => s.channel != null).length;
}

/// Multi-view controller provider
final multiViewControllerProvider =
    NotifierProvider<MultiViewControllerNotifier, MultiViewState>(
  MultiViewControllerNotifier.new,
);
