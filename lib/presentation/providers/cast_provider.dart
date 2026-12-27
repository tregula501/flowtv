import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';
import '../../domain/services/cast_service.dart';

/// Cast state for the provider
class CastState {
  final bool isSupported;
  final bool isDiscovering;

  /// Whether a channel is on its way to the TV but not there yet.
  final bool isPreparing;
  final List<CastDeviceInfo> devices;
  final CastSessionState sessionState;

  const CastState({
    this.isSupported = false,
    this.isDiscovering = false,
    this.isPreparing = false,
    this.devices = const [],
    this.sessionState = const CastSessionState(),
  });

  bool get isConnected => sessionState.isConnected;
  CastDeviceInfo? get connectedDevice => sessionState.connectedDevice;
  CastPlaybackState get playbackState =>
      isPreparing ? CastPlaybackState.loading : sessionState.playbackState;
  CastFailure? get failure => isPreparing ? null : sessionState.failure;

  /// Whether the TV is, or should be, playing. The player then shows the state
  /// of the cast in place of the video.
  bool get isCasting =>
      isConnected && (playbackState != CastPlaybackState.idle || failure != null);

  CastState copyWith({
    bool? isSupported,
    bool? isDiscovering,
    bool? isPreparing,
    List<CastDeviceInfo>? devices,
    CastSessionState? sessionState,
  }) {
    return CastState(
      isSupported: isSupported ?? this.isSupported,
      isDiscovering: isDiscovering ?? this.isDiscovering,
      isPreparing: isPreparing ?? this.isPreparing,
      devices: devices ?? this.devices,
      sessionState: sessionState ?? this.sessionState,
    );
  }
}

/// Cast controller notifier - Riverpod 3.x Notifier
class CastControllerNotifier extends Notifier<CastState> {
  StreamSubscription<List<CastDeviceInfo>>? _devicesSubscription;
  StreamSubscription<CastSessionState>? _sessionSubscription;

  /// How long to search before saying that there is no TV.
  static const _searchTime = Duration(seconds: 5);
  Timer? _searchTimer;

  @override
  CastState build() {
    // Clean up from any prior build() call (Notifier.build() re-runs on invalidation)
    _devicesSubscription?.cancel();
    _sessionSubscription?.cancel();
    _searchTimer?.cancel();

    // Check platform support
    final isSupported = CastService.isSupported;

    if (isSupported) {
      // Subscribe to device updates
      _devicesSubscription = CastService.instance.devicesStream.listen((devices) {
        state = state.copyWith(devices: devices);
      });

      // Subscribe to session updates
      _sessionSubscription = CastService.instance.sessionStream.listen((session) {
        state = state.copyWith(sessionState: session);
      });
    }

    // Register disposal callback
    ref.onDispose(() {
      _devicesSubscription?.cancel();
      _sessionSubscription?.cancel();
      _searchTimer?.cancel();
    });

    return CastState(isSupported: isSupported);
  }

  /// Start discovering Cast devices
  Future<void> startDiscovery() async {
    if (!state.isSupported || state.isDiscovering) return;

    state = state.copyWith(isDiscovering: true);
    await CastService.instance.startDiscovery();
    if (!state.isDiscovering) return; // stopped in the meantime

    // The plugin returns at once and goes on searching.
    _searchTimer?.cancel();
    _searchTimer = Timer(
        _searchTime, () => state = state.copyWith(isDiscovering: false));
  }

  /// Stop device discovery
  void stopDiscovery() {
    if (!state.isSupported) return;
    _searchTimer?.cancel();
    CastService.instance.stopDiscovery();
    state = state.copyWith(isDiscovering: false);
  }

  /// Connect to a Cast device
  Future<bool> connect(CastDeviceInfo device) async {
    if (!state.isSupported) return false;
    return CastService.instance.connect(device);
  }

  /// Disconnect from current device
  Future<void> disconnect() async {
    if (!state.isSupported) return;
    await CastService.instance.disconnect();
  }

  /// Announce that a channel is about to be cast.
  void setPreparing(bool preparing) {
    if (state.isPreparing != preparing) {
      state = state.copyWith(isPreparing: preparing);
    }
  }

  /// Stop serving a TV that has gone away. Does nothing while connected.
  Future<void> releaseStream() async {
    if (!state.isSupported) return;
    await CastService.instance.releaseStream();
  }

  /// Cast media to connected device
  Future<bool> castMedia({
    required String url,
    required String title,
    String? subtitle,
    String? imageUrl,
    String contentType = 'application/x-mpegurl',
  }) async {
    if (!state.isSupported || !state.isConnected) {
      AppLogger.error(
        'Cast: castMedia precondition failed — '
        'supported=${state.isSupported}, connected=${state.isConnected}',
      );
      return false;
    }

    return CastService.instance.castMedia(CastMediaInfo(
      url: url,
      title: title,
      subtitle: subtitle,
      imageUrl: imageUrl,
      contentType: contentType,
    ),);
  }

  /// Play/resume playback
  Future<void> play() async {
    if (!state.isSupported) return;
    await CastService.instance.play();
  }

  /// Pause playback
  Future<void> pause() async {
    if (!state.isSupported) return;
    await CastService.instance.pause();
  }

  /// Stop playback
  Future<void> stop() async {
    if (!state.isSupported) return;
    await CastService.instance.stop();
  }

  /// Seek to position
  Future<void> seek(Duration position) async {
    if (!state.isSupported) return;
    await CastService.instance.seek(position);
  }

  /// Set volume (0.0 to 1.0)
  Future<void> setVolume(double volume) async {
    if (!state.isSupported) return;
    await CastService.instance.setVolume(volume);
  }

  /// Toggle mute
  Future<void> toggleMute() async {
    if (!state.isSupported) return;
    await CastService.instance.toggleMute();
  }
}

/// Cast controller provider
final castControllerProvider =
    NotifierProvider<CastControllerNotifier, CastState>(
  CastControllerNotifier.new,
);

/// Convenience provider for checking if casting is supported
final castSupportedProvider = Provider<bool>((ref) {
  return ref.watch(castControllerProvider.select((s) => s.isSupported));
});

/// Convenience provider for checking if connected to a Cast device
final castConnectedProvider = Provider<bool>((ref) {
  return ref.watch(castControllerProvider.select((s) => s.isConnected));
});

/// Convenience provider for available Cast devices
final castDevicesProvider = Provider<List<CastDeviceInfo>>((ref) {
  return ref.watch(castControllerProvider.select((s) => s.devices));
});
