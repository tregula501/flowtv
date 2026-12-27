import 'package:flutter/material.dart';

import '../../domain/services/cast_types.dart';
import '../../l10n/app_localizations.dart';

/// Overlay shown in place of the video while casting to a Chromecast device.
///
/// Shared by the desktop player panel and the mobile fullscreen player so
/// both layouts present the same "Casting to X" state with a stop button.
class CastOverlay extends StatelessWidget {
  final String deviceName;
  final CastPlaybackState playbackState;

  /// Set when the cast failed. The overlay then offers to try again.
  final CastFailure? failure;
  final VoidCallback onRetry;
  final VoidCallback onStop;

  const CastOverlay({
    super.key,
    required this.deviceName,
    required this.playbackState,
    this.failure,
    required this.onRetry,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final failure = this.failure;

    return Container(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cast_connected,
              color: Colors.blue,
              size: 64,
            ),
            const SizedBox(height: 16),
            Text(
              l10n.castingToDevice(deviceName),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                failure != null
                    ? _failureLabel(l10n, failure)
                    : _playbackLabel(l10n, playbackState),
                style: TextStyle(
                  color: failure != null ? Colors.orange : Colors.white70,
                  fontSize: 14,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 24),
            if (failure != null) ...[
              ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.retry),
              ),
              const SizedBox(height: 12),
            ],
            ElevatedButton.icon(
              onPressed: onStop,
              icon: const Icon(Icons.stop),
              label: Text(l10n.stopCasting),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _failureLabel(AppLocalizations l10n, CastFailure failure) {
    switch (failure) {
      case CastFailure.channelUnavailable:
        return l10n.castChannelUnavailable;
      case CastFailure.notPlaying:
        return l10n.castNotPlaying;
      case CastFailure.noConnection:
        return l10n.castNoConnection;
      case CastFailure.stoppedOnTv:
        return l10n.castStoppedOnTv;
    }
  }

  String _playbackLabel(AppLocalizations l10n, CastPlaybackState state) {
    switch (state) {
      case CastPlaybackState.playing:
        return l10n.castPlaying;
      case CastPlaybackState.buffering:
        return l10n.castBuffering;
      case CastPlaybackState.loading:
        return l10n.castLoading;
      case CastPlaybackState.paused:
        return l10n.castPaused;
      case CastPlaybackState.stopped:
        return l10n.castStopped;
      case CastPlaybackState.idle:
        return '';
    }
  }
}
