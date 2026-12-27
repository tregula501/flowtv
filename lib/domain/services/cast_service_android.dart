// Android/iOS implementation using flutter_chrome_cast
import 'dart:async';
import 'dart:io';

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';

import '../../core/utils/logger.dart';
import 'cast_foreground_service.dart';
import 'cast_types.dart';
import 'hls_proxy_service.dart';

// Re-export shared types so consumers can import from this file
export 'cast_types.dart';

/// Result of probing a stream URL to determine its type.
class _StreamProbe {
  final String url;
  final String contentType;
  const _StreamProbe(this.url, this.contentType);
}

/// Android/iOS Chromecast service using flutter_chrome_cast
class CastService implements ICastService {
  static CastService? _syncInstance;
  static CastService get instance => _syncInstance ??= CastService._();

  CastService._() {
    HlsProxyService.instance.onFailed = () => _fail(_proxyFailure);
    _init();
  }

  final Completer<void> _initCompleter = Completer<void>();

  /// Casting is supported on Android and iOS
  static bool get isSupported => Platform.isAndroid || Platform.isIOS;

  // URL pattern constants — compiled once, reused
  static final _xtreamPattern = RegExp(r'/[^/]+/[^/]+/\d+$');
  static final _streamIdPattern = RegExp(r'/\d+$');

  // Discovery state
  final _devicesController = StreamController<List<CastDeviceInfo>>.broadcast();
  @override
  Stream<List<CastDeviceInfo>> get devicesStream => _devicesController.stream;
  List<CastDeviceInfo> _devices = [];
  @override
  List<CastDeviceInfo> get devices => _devices;
  Timer? _discoveryDebounce;
  Set<String> _lastDeviceKeys = {};

  /// The cast that was asked for last, if it has not failed or ended.
  CastMediaInfo? _media;

  /// Where the TV was told to find it, once it was.
  String? _loadedUrl;

  /// What it was playing before that. It still reports on it for a while.
  String? _previousUrl;

  /// Whether a cast was cut off because the TV was gone for too long.
  bool _wasInterrupted = false;

  /// Bumped by everything that starts or ends a cast. A cast takes many
  /// seconds to start and gives up if it is no longer wanted by then.
  int _castId = 0;

  bool _hasPlayed = false;
  DateTime? _lastErrorAt;

  /// How often the TV was told again to play the same stream. Forgotten once it
  /// has played for a while.
  int _reloads = 0;
  static const _maxReloads = 2;
  Timer? _stableTimer;
  static const _stableAfter = Duration(minutes: 1);

  // Runs while the TV sits idle although it was told to play something.
  Timer? _idleTimer;
  static const _idleTimeout = Duration(seconds: 40);

  /// How long a TV that has reported an error gets to recover by itself.
  static const _recoverTimeout = Duration(seconds: 4);

  // Runs while the TV is waiting for data. It can stay like that for good
  // without ever reporting an error.
  Timer? _bufferingTimer;
  static const _bufferingTimeout = Duration(seconds: 25);

  // Runs while the session is gone. The plugin reports a short network dropout
  // the same way as a session that has ended for good.
  Timer? _lostSessionTimer;
  static const _lostSessionTimeout = Duration(seconds: 30);

  static const _endSessionTimeout = Duration(seconds: 3);

  // Session state
  final _sessionController = StreamController<CastSessionState>.broadcast();
  @override
  Stream<CastSessionState> get sessionStream => _sessionController.stream;
  CastSessionState _sessionState = const CastSessionState();
  @override
  CastSessionState get sessionState => _sessionState;

  StreamSubscription? _deviceSubscription;
  StreamSubscription? _sessionSubscription;
  StreamSubscription? _mediaStatusSubscription;
  StreamSubscription? _positionSubscription;

  Future<void> _init() async {
    try {
      // Initialize with the Default Media Receiver app ID
      // The base GoogleCastOptions class does NOT include appId in toMap(),
      // which causes a TypeCastException in the native Kotlin code.
      // GoogleCastOptionsAndroid includes appId and is required for sessions to work.
      final initResult =
          await GoogleCastContext.instance.setSharedInstanceWithOptions(
        GoogleCastOptionsAndroid(
          appId: GoogleCastDiscoveryCriteria.kDefaultApplicationId,
          // The stream is served from this app. Without it the TV would be left
          // connected to nothing.
          stopCastingOnAppTerminated: true,
        ),
      );
      AppLogger.info('Cast: Context initialized, result=$initResult');

      // Listen to device discovery (debounced to avoid noisy repeated callbacks)
      _deviceSubscription =
          GoogleCastDiscoveryManager.instance.devicesStream.listen(
        (devices) {
          _discoveryDebounce?.cancel();
          _discoveryDebounce = Timer(const Duration(milliseconds: 300), () {
            final allDevices = devices
                .map((d) => CastDeviceInfo(
                      id: d.deviceID,
                      name: d.friendlyName,
                      modelName: d.modelName,
                      nativeDevice: d,
                    ),)
                .toList();

            _devices = allDevices.where((d) => d.isVideoCapable).toList();
            _devicesController.add(_devices);

            // Only log when device list actually changes
            final currentKeys = allDevices.map((d) => '${d.name}_${d.modelName}').toSet();
            if (currentKeys.length != _lastDeviceKeys.length ||
                !currentKeys.containsAll(_lastDeviceKeys)) {
              _lastDeviceKeys = currentKeys;
              AppLogger.info(
                  'Cast: Found ${allDevices.length} devices, ${_devices.length} video-capable',);
              for (final d in allDevices) {
                AppLogger.info(
                    'Cast device: ${d.name} (${d.modelName}) - video=${d.isVideoCapable}',);
              }
            }
          });
        },
        onError: (e) {
          AppLogger.error('Cast discovery error: $e');
        },
      );

      // Listen to session state changes
      _sessionSubscription =
          GoogleCastSessionManager.instance.currentSessionStream.listen(
        (session) {
          final connectionState =
              GoogleCastSessionManager.instance.connectionState;
          final isConnected = session != null &&
              connectionState == GoogleCastConnectState.connected;
          final device = session?.device;

          AppLogger.info(
            'Cast session event: session=${session != null}, '
            'connectionState=$connectionState, '
            'isConnected=$isConnected, '
            'device=${device?.friendlyName}, '
            'sessionId=${session?.sessionID}',
          );

          final wasConnected = _sessionState.isConnected;
          if (!isConnected) {
            // The TV cannot be told anything now.
            _idleTimer?.cancel();
            _bufferingTimer?.cancel();
            _stableTimer?.cancel();
          }

          _sessionState = _sessionState.copyWith(
            isConnected: isConnected,
            connectedDevice: device != null
                ? CastDeviceInfo(
                    id: device.deviceID,
                    name: device.friendlyName,
                    modelName: device.modelName,
                    nativeDevice: device,
                  )
                : null,
            clearDevice: device == null,
            // Whatever was playing is not known to play any more. Keeping it
            // would show a cast in progress on the next connection. After a
            // short dropout there is one: the TV says how it is in a moment.
            playbackState: !isConnected
                ? CastPlaybackState.idle
                : wasConnected || _loadedUrl == null
                    ? null
                    : CastPlaybackState.buffering,
          );
          _sessionController.add(_sessionState);

          if (isConnected) {
            _lostSessionTimer?.cancel();
            if (!wasConnected && _loadedUrl != null) _watchIdle();
            if (!wasConnected && _wasInterrupted) {
              // The TV is back, but its stream is gone. Say so and offer to
              // start it again.
              _wasInterrupted = false;
              _sessionState =
                  _sessionState.copyWith(failure: CastFailure.notPlaying);
              _sessionController.add(_sessionState);
            }
          } else if (wasConnected && _media != null) {
            _lostSessionTimer?.cancel();
            _lostSessionTimer = Timer(_lostSessionTimeout, () {
              _wasInterrupted = true;
              _stopServing();
            });
          }
        },
        onError: (e) {
          AppLogger.error('Cast session error: $e');
        },
      );

      // Listen to media status changes
      _mediaStatusSubscription =
          GoogleCastRemoteMediaClient.instance.mediaStatusStream.listen(
        (status) {
          if (status == null) return;

          // The TV also reports on what it played before, possibly in an earlier
          // run of the app. That says nothing about this cast.
          final address = status.mediaInformation?.contentId;
          if (_media == null || _loadedUrl == null) {
            _previousUrl = address ?? _previousUrl;
            return;
          }
          // The same channel cast again can have the same address.
          if (address != null &&
              address == _previousUrl &&
              address != _loadedUrl) {
            return;
          }

          CastPlaybackState playbackState;
          switch (status.playerState) {
            case CastMediaPlayerState.playing:
              playbackState = CastPlaybackState.playing;
              _hasPlayed = true;
            case CastMediaPlayerState.paused:
              playbackState = CastPlaybackState.paused;
            case CastMediaPlayerState.buffering:
              playbackState = CastPlaybackState.buffering;
            case CastMediaPlayerState.loading:
              playbackState = CastPlaybackState.loading;
            case CastMediaPlayerState.idle:
            case CastMediaPlayerState.unknown:
              playbackState = CastPlaybackState.idle;
              AppLogger.info(
                'Cast: Idle state — idleReason=${status.idleReason}, '
                'hasPlayed=$_hasPlayed, media=${_media?.title}',
              );
              if (status.idleReason == GoogleCastMediaIdleReason.error) {
                _onPlaybackError();
              } else if (status.idleReason ==
                  GoogleCastMediaIdleReason.cancelled) {
                _fail(CastFailure.stoppedOnTv);
                return;
              }
          }

          if (playbackState == CastPlaybackState.playing) {
            if (!(_stableTimer?.isActive ?? false)) {
              _stableTimer = Timer(_stableAfter, () => _reloads = 0);
            }
          } else {
            _stableTimer?.cancel();
          }
          if (playbackState == CastPlaybackState.buffering ||
              playbackState == CastPlaybackState.loading) {
            if (!(_bufferingTimer?.isActive ?? false)) {
              _bufferingTimer = Timer(_bufferingTimeout, _reloadOrFail);
            }
          } else {
            _bufferingTimer?.cancel();
          }

          if (playbackState != CastPlaybackState.idle) {
            _idleTimer?.cancel();
          } else if (_media != null) {
            // Idle between being told to play and playing, or between two
            // attempts. That is part of a cast in progress until it fails.
            _watchIdle();
            playbackState = _hasPlayed
                ? CastPlaybackState.buffering
                : CastPlaybackState.loading;
          }

          _sessionState = _sessionState.copyWith(
            playbackState: playbackState,
            duration: status.mediaInformation?.duration,
            volume: status.volume.toDouble(),
            isMuted: status.isMuted,
          );
          _sessionController.add(_sessionState);
        },
        onError: (e) {
          AppLogger.error('Cast media status error: $e');
        },
      );

      // Listen to player position changes
      _positionSubscription =
          GoogleCastRemoteMediaClient.instance.playerPositionStream.listen(
        (position) {
          _sessionState = _sessionState.copyWith(currentPosition: position);
          _sessionController.add(_sessionState);
        },
        onError: (e) {
          AppLogger.error('Cast position error: $e');
        },
      );

      AppLogger.info('Cast: Service initialized');
    } catch (e) {
      AppLogger.error('Cast: Failed to initialize - $e');
      // Clean up any subscriptions created before the error
      _deviceSubscription?.cancel();
      _sessionSubscription?.cancel();
      _mediaStatusSubscription?.cancel();
      _positionSubscription?.cancel();
    } finally {
      _initCompleter.complete();
    }
  }

  @override
  Future<void> startDiscovery() async {
    await _initCompleter.future;
    try {
      AppLogger.info('Cast: Starting discovery');
      await GoogleCastDiscoveryManager.instance.startDiscovery();
    } catch (e) {
      AppLogger.error('Cast: Discovery start failed - $e');
    }
  }

  @override
  void stopDiscovery() {
    try {
      GoogleCastDiscoveryManager.instance.stopDiscovery();
      AppLogger.info('Cast: Discovery stopped');
    } catch (e) {
      AppLogger.error('Cast: Discovery stop failed - $e');
    }
  }

  /// Connect to a Cast device with automatic retry
  @override
  Future<bool> connect(CastDeviceInfo deviceInfo) async {
    await _initCompleter.future;
    for (int attempt = 1; attempt <= 2; attempt++) {
      final result = await _tryConnect(deviceInfo, attempt);
      if (result) return true;
      if (attempt < 2) {
        AppLogger.info('Cast: Retrying connection (attempt ${attempt + 1})...');
        await Future.delayed(const Duration(seconds: 1));
      }
    }
    return false;
  }

  Future<bool> _tryConnect(CastDeviceInfo deviceInfo, int attempt) async {
    // Not just any TV: the previous one reports until it is gone.
    bool isConnected(CastSessionState state) =>
        state.isConnected && state.connectedDevice?.id == deviceInfo.id;
    if (isConnected(sessionState)) return true;

    try {
      final device = deviceInfo.nativeDevice as GoogleCastDevice?;
      if (device == null) {
        AppLogger.error('Cast: No device reference for ${deviceInfo.name}');
        return false;
      }

      AppLogger.info(
          'Cast: Connecting to ${device.friendlyName} (attempt $attempt)',);
      AppLogger.info(
          'Cast: connectionState before start: '
          '${GoogleCastSessionManager.instance.connectionState}');

      final started = await GoogleCastSessionManager.instance
          .startSessionWithDevice(device);

      AppLogger.info('Cast: startSessionWithDevice returned: $started');
      AppLogger.info(
          'Cast: connectionState after start: '
          '${GoogleCastSessionManager.instance.connectionState}');

      if (!started) {
        AppLogger.error('Cast: Failed to start session (attempt $attempt)');
        return false;
      }

      AppLogger.info('Cast: Session started, waiting for connection...');

      try {
        // It may have connected by now, or late after the first attempt.
        if (!isConnected(sessionState)) {
          await sessionStream
              .firstWhere(isConnected)
              .timeout(const Duration(seconds: 15));
        }
        AppLogger.info('Cast: Connected successfully');
        return true;
      } on TimeoutException {
        AppLogger.error('Cast: Connection timeout (attempt $attempt)');
        return false;
      }
    } catch (e) {
      AppLogger.error('Cast: Connection failed (attempt $attempt) - $e');
      return false;
    }
  }

  @override
  Future<void> disconnect() async {
    _endCast();
    _lostSessionTimer?.cancel();
    _wasInterrupted = false;
    try {
      await CastForegroundService.stop();
      await HlsProxyService.instance.stop();
      await GoogleCastSessionManager.instance
          .endSessionAndStopCasting()
          .timeout(_endSessionTimeout);
      AppLogger.info('Cast: Disconnected');
    } catch (e) {
      AppLogger.error('Cast: Disconnect failed - $e');
    } finally {
      _sessionState = const CastSessionState();
      _sessionController.add(_sessionState);
    }
  }

  @override
  Future<void> releaseStream() async {
    if (_sessionState.isConnected) return;
    final hadSession = _wasInterrupted || _media != null;
    _wasInterrupted = false;
    if (!hadSession) return;

    await _stopServing();
    // Or the TV comes back later and takes over the player.
    try {
      await GoogleCastSessionManager.instance
          .endSessionAndStopCasting()
          .timeout(_endSessionTimeout);
    } catch (e) {
      AppLogger.warning('Cast: Could not end the lost session - $e');
    }
  }

  Future<void> _stopServing() async {
    AppLogger.info('Cast: The TV is gone — no longer serving it');
    _lostSessionTimer?.cancel();
    _endCast();
    await CastForegroundService.stop();
    await HlsProxyService.instance.stop();
  }

  /// Forget the current cast. Whatever is still starting it gives up.
  void _endCast() {
    _castId++;
    _media = null;
    _previousUrl = _loadedUrl ?? _previousUrl;
    _loadedUrl = null;
    _idleTimer?.cancel();
    _bufferingTimer?.cancel();
    _stableTimer?.cancel();
  }

  /// The current cast cannot go on. Free the provider's connection and say so.
  Future<void> _fail(CastFailure failure) async {
    if (_media == null) return;
    AppLogger.error('Cast: Failed - ${failure.name}');
    _endCast();
    _sessionState = _sessionState.copyWith(
      playbackState: CastPlaybackState.idle,
      failure: failure,
    );
    _sessionController.add(_sessionState);
    await CastForegroundService.stop();
    await HlsProxyService.instance.stop();
  }

  CastFailure get _proxyFailure => HlsProxyService.instance.wasRefused
      ? CastFailure.noConnection
      : CastFailure.channelUnavailable;

  /// Detect content type from a URL's extension (no network).
  String? _contentTypeFromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8')) return 'application/x-mpegurl';
    if (lower.contains('.mpd')) return 'application/dash+xml';
    if (lower.endsWith('.mp4') || lower.endsWith('.mov')) return 'video/mp4';
    if (lower.endsWith('.ts')) return 'video/mp2t';
    return null;
  }

  /// Determine stream URL and content type using heuristic detection only.
  /// No HEAD probes — they waste the IPTV server's single connection slot.
  _StreamProbe _detectStreamType(String url, String fallbackType) {
    // If the URL already has a known media extension, use it as-is.
    final knownType = _contentTypeFromUrl(url);
    if (knownType != null) {
      AppLogger.info('Cast: URL has known extension, type=$knownType');
      return _StreamProbe(url, knownType);
    }

    // Bare Xtream/stream-ID URLs are almost always MPEG-TS.
    // The HLS proxy will handle repackaging for Chromecast.
    if (_xtreamPattern.hasMatch(url) || _streamIdPattern.hasMatch(url)) {
      AppLogger.info('Cast: Detected stream ID URL, assuming video/mp2t');
      return _StreamProbe(url, 'video/mp2t');
    }

    AppLogger.info('Cast: Using fallback type=$fallbackType');
    return _StreamProbe(url, fallbackType);
  }

  /// The TV reported a playback error.
  void _onPlaybackError() {
    if (_media == null || !_sessionState.isConnected) return;

    // The Cast SDK reports every error twice in rapid succession.
    final now = DateTime.now();
    final last = _lastErrorAt;
    _lastErrorAt = now;
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }

    if (!_hasPlayed) {
      _reloadOrFail();
      return;
    }
    // A stream that has played may only have a gap and get over it by itself.
    // Loading it again would interrupt the picture.
    _idleTimer?.cancel();
    _idleTimer = Timer(_recoverTimeout, _reloadOrFail);
  }

  /// Tell the TV once more to play the stream, unless that did not help before.
  void _reloadOrFail() {
    final media = _media;
    if (media == null) return;
    _idleTimer?.cancel();
    _bufferingTimer?.cancel();
    if (_reloads >= _maxReloads) {
      _fail(CastFailure.notPlaying);
      return;
    }
    _reloads++;
    AppLogger.info('Cast: The TV has stopped - loading "${media.title}" again');
    _load(media, _castId);
  }

  /// Give up on a TV that stays idle although it was told to play.
  void _watchIdle() {
    if (_media == null || (_idleTimer?.isActive ?? false)) return;
    _idleTimer = Timer(_idleTimeout, () => _fail(CastFailure.notPlaying));
  }

  @override
  Future<bool> castMedia(CastMediaInfo media) async {
    await _initCompleter.future;
    if (!_sessionState.isConnected) {
      AppLogger.error('Cast: Not connected to any device');
      return false;
    }

    _endCast();
    _media = media;
    _hasPlayed = false;
    _reloads = 0;
    _lastErrorAt = null;
    _sessionState = _sessionState.copyWith(
      playbackState: CastPlaybackState.loading,
      clearFailure: true,
    );
    _sessionController.add(_sessionState);

    // Keeps the CPU, the Wi-Fi and with them the HLS proxy running when the
    // screen turns off. Started right away: Android does not allow it any more
    // once the screen is off.
    unawaited(CastForegroundService.start(
      deviceName: _sessionState.connectedDevice?.name ?? 'Chromecast',
      title: media.title,
    ),);
    return _load(media, _castId);
  }

  /// Make [media] playable for the TV and tell it to play. Does nothing more
  /// once [castId] is no longer the current cast.
  Future<bool> _load(CastMediaInfo media, int castId) async {
    try {
      final probe = _detectStreamType(media.url, media.contentType);
      var castUrl = probe.url;
      var contentType = probe.contentType;

      // If the stream is MPEG-TS, Chromecast can't play it directly.
      // Start a local HLS proxy that repackages the TS into HLS segments.
      if (contentType == 'video/mp2t') {
        AppLogger.info('Cast: TS stream detected — starting HLS proxy');
        final hlsUrl = await HlsProxyService.instance.start(castUrl);
        if (castId != _castId) return false;
        if (hlsUrl == null) {
          await _fail(_proxyFailure);
          return false;
        }
        castUrl = hlsUrl;
        contentType = 'application/x-mpegurl';
      } else {
        await HlsProxyService.instance.stop();
        if (castId != _castId) return false;
      }

      AppLogger.info('Cast: Loading media:');
      AppLogger.info('  Title: ${media.title}');
      AppLogger.info('  Original URL: ${AppLogger.redactUrl(media.url)}');
      AppLogger.info('  Cast URL: ${AppLogger.redactUrl(castUrl)}');
      AppLogger.info('  ContentType: $contentType');
      AppLogger.info('  Connected device: ${_sessionState.connectedDevice?.name}');

      final mediaInfo = GoogleCastMediaInformation(
        contentId: castUrl,
        contentUrl: Uri.parse(castUrl),
        contentType: contentType,
        streamType: CastMediaStreamType.live,
        metadata: GoogleCastGenericMediaMetadata(
          title: media.title,
          subtitle: media.subtitle,
          images: media.imageUrl != null
              ? [GoogleCastImage(url: Uri.parse(media.imageUrl!))]
              : null,
        ),
      );

      AppLogger.info('Cast: Calling loadMedia...');
      _loadedUrl = castUrl;
      await GoogleCastRemoteMediaClient.instance.loadMedia(
        mediaInfo,
        autoPlay: true,
      );
      if (castId != _castId) return false;
      _watchIdle();
      AppLogger.info('Cast: Media load request sent successfully');
      return true;
    } catch (e, stackTrace) {
      if (castId != _castId) return false;
      AppLogger.error('Cast: Load media failed - $e');
      AppLogger.error('Cast: Stack trace - $stackTrace');
      await _fail(CastFailure.notPlaying);
      return false;
    }
  }

  @override
  Future<void> play() async {
    try {
      await GoogleCastRemoteMediaClient.instance.play();
    } catch (e) {
      AppLogger.error('Cast: Play failed - $e');
    }
  }

  @override
  Future<void> pause() async {
    try {
      await GoogleCastRemoteMediaClient.instance.pause();
    } catch (e) {
      AppLogger.error('Cast: Pause failed - $e');
    }
  }

  @override
  Future<void> stop() async {
    try {
      await GoogleCastRemoteMediaClient.instance.stop();
    } catch (e) {
      AppLogger.error('Cast: Stop failed - $e');
    }
  }

  @override
  Future<void> seek(Duration position) async {
    try {
      await GoogleCastRemoteMediaClient.instance.seek(
        GoogleCastMediaSeekOption(position: position),
      );
    } catch (e) {
      AppLogger.error('Cast: Seek failed - $e');
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    try {
      GoogleCastSessionManager.instance.setDeviceVolume(volume);
    } catch (e) {
      AppLogger.error('Cast: Set volume failed - $e');
    }
  }

  @override
  Future<void> toggleMute() async {
    try {
      if (_sessionState.isMuted) {
        await setVolume(_sessionState.volume > 0 ? _sessionState.volume : 1.0);
      } else {
        await setVolume(0.0);
      }
    } catch (e) {
      AppLogger.error('Cast: Toggle mute failed - $e');
    }
  }

  @override
  void dispose() {
    _endCast();
    _lostSessionTimer?.cancel();
    CastForegroundService.stop();
    HlsProxyService.instance.stop();
    _discoveryDebounce?.cancel();
    _deviceSubscription?.cancel();
    _sessionSubscription?.cancel();
    _mediaStatusSubscription?.cancel();
    _positionSubscription?.cancel();
    _devicesController.close();
    _sessionController.close();
    _syncInstance = null;
  }
}
