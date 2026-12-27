import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../domain/services/cast_types.dart' show CastDeviceInfo;
import '../../l10n/app_localizations.dart';
import '../providers/cast_provider.dart';
import '../providers/watch_controller.dart';

/// Shared Chromecast device selection bottom-sheet.
///
/// Used by both the mobile player and the desktop player so that casting
/// works regardless of which layout is active (phone vs tablet/foldable).
class CastDeviceSheet extends ConsumerStatefulWidget {
  final Channel channel;
  final VoidCallback onClose;

  const CastDeviceSheet({
    super.key,
    required this.channel,
    required this.onClose,
  });

  @override
  ConsumerState<CastDeviceSheet> createState() => _CastDeviceSheetState();
}

class _CastDeviceSheetState extends ConsumerState<CastDeviceSheet> {
  /// The TV that is being connected, which can take half a minute.
  String? _connectingId;

  /// The TV that could not be reached.
  String? _failedId;

  Future<void> _connect(CastDeviceInfo device) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context)!.failedToConnect(device.name);
    setState(() {
      _connectingId = device.id;
      _failedId = null;
    });

    final connected = await ref.read(watchControllerProvider).connect(
      device,
      // From here the player shows how it is doing.
      onConnected: () {
        if (mounted) widget.onClose();
      },
    );
    if (connected) return;
    if (mounted) {
      setState(() {
        _connectingId = null;
        _failedId = device.id;
      });
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(failed), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final onClose = widget.onClose;
    final l10n = AppLocalizations.of(context)!;
    final castState = ref.watch(castControllerProvider);
    final watchController = ref.read(watchControllerProvider);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              const Icon(Icons.cast, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.castTo,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (castState.isDiscovering && castState.devices.isEmpty)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: onClose,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Connected device info
          if (castState.isConnected && castState.connectedDevice != null)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue),
              ),
              child: Row(
                children: [
                  const Icon(Icons.cast_connected, color: Colors.blue),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.castConnectedTo(castState.connectedDevice!.name),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          l10n.tapToCast(channel.name),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Cast current channel button
                  ElevatedButton(
                    onPressed: () {
                      onClose();
                      watchController.moveToTv(channel);
                    },
                    child: Text(l10n.cast),
                  ),
                  const SizedBox(width: 8),
                  // Disconnect button
                  TextButton(
                    onPressed: () {
                      onClose();
                      watchController.bringBack();
                    },
                    child: Text(l10n.disconnect),
                  ),
                ],
              ),
            ),

          // Device list
          if (castState.devices.isEmpty && !castState.isDiscovering)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  l10n.noCastDevices,
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: castState.devices.length,
                itemBuilder: (context, index) {
                  final device = castState.devices[index];
                  // It is the device of the session already while connecting.
                  final isConnected = castState.isConnected &&
                      castState.connectedDevice?.id == device.id;
                  final isConnecting = device.id == _connectingId;
                  final hasFailed = device.id == _failedId;
                  final canPress = _connectingId == null && !isConnected;
                  final detail = isConnecting
                      ? l10n.castConnecting
                      : hasFailed
                          ? l10n.castConnectFailed
                          : device.modelName;
                  final color = canPress || isConnecting || isConnected
                      ? Colors.white
                      : Colors.white38;

                  return ListTile(
                    leading: isConnecting
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            isConnected ? Icons.cast_connected : Icons.cast,
                            color: isConnected ? Colors.blue : color,
                          ),
                    title: Text(
                      device.name,
                      style: TextStyle(
                        color: color,
                        fontWeight:
                            isConnected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    subtitle: detail != null
                        ? Text(
                            detail,
                            style: TextStyle(
                              color: hasFailed
                                  ? Colors.orange
                                  : color.withValues(alpha: color.a * 0.6),
                              fontSize: 12,
                            ),
                          )
                        : null,
                    trailing: isConnected
                        ? const Icon(Icons.check, color: Colors.blue)
                        : null,
                    onTap: canPress ? () => _connect(device) : null,
                  );
                },
              ),
            ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// Helper to show the cast device sheet from anywhere.
void showCastSheet(BuildContext context, WidgetRef ref, Channel channel) {
  // Read now: whatever opened the sheet may be gone when it closes.
  final cast = ref.read(castControllerProvider.notifier);
  cast.startDiscovery();
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.grey.shade900,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => CastDeviceSheet(
      channel: channel,
      onClose: () => Navigator.pop(context),
    ),
  ).whenComplete(cast.stopDiscovery);
}
