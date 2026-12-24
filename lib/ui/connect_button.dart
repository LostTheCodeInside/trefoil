import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/tunnel_status.dart';
import '../l10n/app_localizations.dart';
import '../main.dart';

/// A second tap while the connection is being prepared cancels the attempt.
class ConnectButton extends StatelessWidget {
  const ConnectButton({
    super.key,
    required this.status,
    required this.enabled,
    this.stalled = false,
    this.onEmpty,
  });

  final TunnelStatus status;
  final bool enabled;
  final bool stalled;
  final VoidCallback? onEmpty;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final active = status.stage.isActive;
    final warning = active && stalled;
    final busy = status.stage.isBusy;
    // Only an attempt still being prepared can be called off; once the core is
    // starting or stopping, the button waits and says nothing it cannot do.
    final cancellable = busy && enabled;
    final label = cancellable
        ? l10n.actionCancel
        : active || status.stage == TunnelStage.stopping
        ? l10n.actionDisconnect
        : l10n.actionConnect;
    return SizedBox.square(
      dimension: 68,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (busy)
            Positioned.fill(
              child: CircularProgressIndicator(
                strokeWidth: 3,
                value: MediaQuery.disableAnimationsOf(context) ? .75 : null,
              ),
            ),
          IconButton.filled(
            tooltip: label,
            iconSize: 34,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(60),
              backgroundColor: warning ? scheme.error : scheme.primary,
              foregroundColor: warning ? scheme.onError : scheme.onPrimary,
            ),
            onPressed: enabled
                ? () {
                    final controller = TunnelScope.read(context);
                    if (controller.hapticFeedback) HapticFeedback.mediumImpact();
                    controller.toggle();
                  }
                : onEmpty,
            // Stalled keeps the power symbol: a tap still disconnects, and the card
            // below the status offers the ways out.
            icon: Icon(cancellable ? Icons.close_rounded : Icons.power_settings_new_rounded),
          ),
        ],
      ),
    );
  }
}
