import 'package:flutter/material.dart';

import '../../domain/services/cast_types.dart';
import '../../l10n/app_localizations.dart';

/// Overlay shown in place of the video while casting to a Chromecast device.
///
/// Shared by the desktop player panel and the mobile fullscreen player so
/// both layouts present the same "Casting to X" state with a stop button.
///
/// No higher than it has to be: as its texts and buttons, or the least height it
/// is given. If there is too little for them, they scroll.
class CastOverlay extends StatelessWidget {
  final String deviceName;
  final CastPlaybackState playbackState;

  /// Set when the cast failed. The overlay then offers to try again.
  final CastFailure? failure;
  final VoidCallback onRetry;
  final VoidCallback onStop;

  /// Kept free for whatever lies over the overlay.
  final EdgeInsets padding;

  const CastOverlay({
    super.key,
    required this.deviceName,
    required this.playbackState,
    this.failure,
    required this.onRetry,
    required this.onStop,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final failure = this.failure;
    final isWaiting = failure == null &&
        (playbackState == CastPlaybackState.loading ||
            playbackState == CastPlaybackState.buffering);

    return Container(
      color: Colors.black,
      padding: padding,
      child: Center(
        heightFactor: 1,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cast_connected,
                color: Colors.blue,
                size: 48,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.castingToDevice(deviceName),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                failure != null
                    ? _failureLabel(l10n, failure)
                    : _playbackLabel(l10n, playbackState),
                style: TextStyle(
                  color: failure != null ? Colors.orange : Colors.white70,
                  fontSize: 14,
                ),
                textAlign: TextAlign.center,
              ),
              // As high without the line, or the buttons would move.
              SizedBox(
                width: 160,
                height: 16,
                child: isWaiting
                    ? const Center(
                        child: LinearProgressIndicator(
                          minHeight: 2,
                          color: Colors.blue,
                          backgroundColor: Colors.white24,
                        ),
                      )
                    : null,
              ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (failure != null)
                    ElevatedButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: Text(l10n.retry),
                      style: _buttonStyle,
                    ),
                  ElevatedButton.icon(
                    onPressed: onStop,
                    icon: const Icon(Icons.stop),
                    label: Text(l10n.stopCasting),
                    style: _buttonStyle.copyWith(
                      backgroundColor:
                          WidgetStatePropertyAll(Colors.red.shade700),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static final _buttonStyle = ElevatedButton.styleFrom(
    foregroundColor: Colors.white,
    minimumSize: const Size(0, 48),
    visualDensity: VisualDensity.standard,
  ).copyWith(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Colors.white, width: 2)
          : null,
    ),
  );

  String _failureLabel(AppLocalizations l10n, CastFailure failure) {
    switch (failure) {
      case CastFailure.channelUnavailable:
        return l10n.channelUnavailable;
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
