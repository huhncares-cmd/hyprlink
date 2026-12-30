import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/transfers.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Files on their way, above the tabs on every page. A failed one stays until it is repeated or dismissed.
class TransferBar extends StatelessWidget {
  final AppState state;
  const TransferBar({super.key, required this.state});

  Future<void> _retry(BuildContext context, Transfer t) async {
    if (t.needsVault && !state.vaultOpen) {
      final error = await state.unlockVaultWithBiometrics();
      if (error != null) {
        if (context.mounted) toast(context, error);
        return;
      }
    }
    state.transfers.retry(t);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state.transfers,
        builder: (context, _) {
          final all = state.transfers.items;
          if (all.isEmpty) return const SizedBox.shrink();
          final failed = all.where((t) => t.state == TransferState.failed).firstOrNull;
          final t = failed ?? all.firstWhere((t) => t.state == TransferState.running, orElse: () => all.first);
          final c = context.c;
          final ink = failed != null ? c.onErrorContainer : c.onSurface;
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Semantics(
              container: true,
              liveRegion: failed != null,
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 8, 6, 8),
                decoration: BoxDecoration(color: failed != null ? c.errorContainer : Raised.control(context), borderRadius: BorderRadius.circular(22)),
                child: Row(children: [
                  Icon(failed != null ? Icons.error_outline_rounded : t.toPc ? Icons.upload_rounded : Icons.download_rounded, size: 22, color: ink),
                  const Gap(12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Txt(t.name, 14.5, w: 550, color: ink),
                      const Gap(3),
                      if (failed != null)
                        Text(t.error, style: flex(13, h: 1.3, color: ink))
                      else ...[
                        Txt(_detail(t, all.length - 1), 13, color: c.onSurfaceVariant),
                        const Gap(6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(value: t.progress ?? (t.state == TransferState.waiting ? 0 : null), minHeight: 4, color: c.primary, backgroundColor: c.surfaceContainerHighest),
                        ),
                      ],
                    ]),
                  ),
                  if (failed != null)
                    IconAction(t.needsVault ? Icons.fingerprint_rounded : Icons.refresh_rounded, tip: t.needsVault ? tr('Unlock and send') : tr('Try again'), color: ink, onTap: () => _retry(context, t)),
                  IconAction(Icons.close_rounded, tip: failed != null ? tr('Dismiss') : tr('Cancel'), color: failed != null ? ink : null, onTap: () => state.transfers.cancel(t)),
                ]),
              ),
            ),
          );
        },
      );

  static String _detail(Transfer t, int others) => [
        if (t.total > 0) tr('{done} of {total}', {'done': formatBytes(t.done), 'total': formatBytes(t.total)}) else if (t.done > 0) formatBytes(t.done),
        if (others > 0) tr('{n} more', {'n': others}),
      ].join(' · ');
}
