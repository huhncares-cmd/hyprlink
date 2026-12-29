import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/device_key.dart';
import '../theme/hypr_theme.dart';
import 'code_card.dart';
import 'ui.dart';

/// Shows [child] while the Vault on the PC is unlocked, otherwise a card that unlocks it.
///
/// Uses the dedicated biometric-bound Android Keystore Vault Key (`hyprlink_vault_key_v2`),
/// completely separate from the regular Device Key.
class VaultGate extends StatefulWidget {
  final AppState state;
  final String purpose;
  final Widget child;

  const VaultGate({super.key, required this.state, required this.purpose, required this.child});

  @override
  State<VaultGate> createState() => _VaultGateState();
}

class _VaultGateState extends State<VaultGate> {
  DeviceKeyStatus _status = const DeviceKeyStatus();
  bool _loaded = false;
  bool _busy = false;
  String _error = '';

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    DeviceKey.changes.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    DeviceKey.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final st = await DeviceKey.status(s.api.session.slot);
    if (mounted) {
      setState(() {
        _status = st;
        _loaded = true;
      });
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      if (_status.needsVaultKey && !await VaultKeySheet.show(context, s.api)) return;
      final error = await s.unlockVaultWithBiometrics();
      if (error != null && error.isNotEmpty) _fail(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _repairViaQr() async {
    await DeviceKey.clear(s.api.session.slot);
    await s.api.logout();
    s.onSessionLost();
  }

  @override
  Widget build(BuildContext context) {
    if (s.vaultOpen) return widget.child;
    if (!_loaded) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));

    final badge = _status.securityBadge;
    return BigCard(title: tr('Locked'), text: widget.purpose, children: [
      if (!_status.available)
        Notice(tr('Set up a screen lock or fingerprint on this phone first.'))
      else if (_status.paired || _status.needsVaultKey)
        Pill.main(tr('Unlock'), icon: Icons.fingerprint_rounded, height: 56, size: 16, busy: _busy, onTap: _busy ? null : _unlock)
      else
        Pill.main(tr('Pair this phone again'), icon: Icons.qr_code_scanner_rounded, height: 56, size: 16, onTap: _busy ? null : _repairViaQr),
      if (_status.needsVaultKey && _error.isEmpty) ...[
        const Gap(10),
        Notice(tr('The screen lock of this phone was changed. Allow it on the PC to unlock again.')),
      ],
      if (_error.isNotEmpty) ...[const Gap(10), Notice(_error)],
      if (badge.isNotEmpty) ...[
        const Gap(14),
        Text(tr('Key storage: {where}', {'where': badge}), textAlign: TextAlign.center, style: flex(13, color: context.c.onSurfaceVariant)),
      ],
    ]);
  }
}
