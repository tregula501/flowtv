import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/local/drift/app_database.dart' show Channel;
import '../../l10n/app_localizations.dart';
import '../providers/cast_provider.dart';
import '../providers/watch_controller.dart';

/// Shared Chromecast device selection bottom-sheet.
///
/// Used by both the mobile player and the desktop player so that casting
/// works regardless of which layout is active (phone vs tablet/foldable).
class CastDeviceSheet extends ConsumerWidget {
  final Channel channel;
  final VoidCallback onClose;

  const CastDeviceSheet({
    super.key,
    required this.channel,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final castState = ref.watch(castControllerProvider);
    final castNotifier = ref.read(castControllerProvider.notifier);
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
              if (castState.isDiscovering)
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
                    onPressed: () async {
                      await castNotifier.disconnect();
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
                  final isConnected =
                      castState.connectedDevice?.id == device.id;

                  return ListTile(
                    leading: Icon(
                      isConnected ? Icons.cast_connected : Icons.cast,
                      color: isConnected ? Colors.blue : Colors.white,
                    ),
                    title: Text(
                      device.name,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight:
                            isConnected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    subtitle: device.modelName != null
                        ? Text(
                            device.modelName!,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          )
                        : null,
                    trailing: isConnected
                        ? const Icon(Icons.check, color: Colors.blue)
                        : null,
                    onTap: isConnected
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(l10n.connectingTo(device.name)),
                                duration: const Duration(seconds: 2),
                              ),
                            );

                            final connected =
                                await castNotifier.connect(device);
                            messenger.hideCurrentSnackBar();
                            if (!connected) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content:
                                      Text(l10n.failedToConnect(device.name)),
                                  backgroundColor: Colors.red,
                                ),
                              );
                              return;
                            }
                            // From here the player shows how the cast is doing.
                            if (context.mounted) onClose();
                            await watchController.moveToTv(channel);
                          },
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
