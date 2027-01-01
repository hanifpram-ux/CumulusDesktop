import 'package:flutter/material.dart';

import '../storage/trusted_hosts.dart';
import '../theme/app_theme.dart';

/// Shows a server's fingerprint and asks whether to trust it. Returns true
/// only if the user explicitly accepts.
Future<bool> showHostTrustDialog(BuildContext context, HostTrustException identity) async {
  final address = '${identity.host}:${identity.port}';
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppColors.popover,
      title: Text(identity.changed ? 'The identity of this server has changed' : 'Trust this server?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              identity.changed
                  ? 'The ${identity.kind.label} of $address is not the one you trusted before. The server may have been '
                      'reinstalled, or someone may be intercepting the connection. Continue only if you know why it changed.'
                  : 'Cumulus cannot confirm the identity of $address on its own. If possible, compare this '
                      '${identity.kind.label} fingerprint with the one from your hosting provider.',
              style: TextStyle(
                fontSize: 13,
                color: identity.changed ? AppColors.destructive : AppColors.mutedForeground,
              ),
            ),
            const SizedBox(height: 14),
            SelectableText(
              identity.fingerprint,
              style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'monospace'], fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            const Text(
              'Your password has not been sent.',
              style: TextStyle(fontSize: 12.5, color: AppColors.mutedForeground),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            identity.changed ? 'Trust new identity' : 'Trust and connect',
            style: TextStyle(color: identity.changed ? AppColors.destructive : AppColors.foreground),
          ),
        ),
      ],
    ),
  );
  return accepted ?? false;
}
