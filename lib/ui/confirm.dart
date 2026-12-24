import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Asks before something that is quick to do and costly to have done by mistake.
///
/// The confirming button carries the error colour, so it never looks like the safe
/// choice: every one of these replaces, removes or weakens something.
Future<bool> confirmRisk(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
}) async {
  final l10n = AppLocalizations.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: body == null ? null : Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
