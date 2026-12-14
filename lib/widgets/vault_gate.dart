import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/device_key.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Shows [child] while the desktop Vault is unlocked.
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
    final st = await DeviceKey.status();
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
      final deviceId = await DeviceKey.deviceId();
      if (deviceId.isEmpty) {
        return _fail('This phone needs to be paired via QR code first.');
      }
      final challenge = await s.api.vaultChallenge(deviceId);
      if (challenge['device_unknown'] == true) {
        await DeviceKey.clear();
        s.onSessionLost();
        return;
      }
      if (challenge['ok'] != true) return _fail((challenge['error'] ?? 'Desktop unreachable').toString());
      final signature = await DeviceKey.signVault(challenge['nonce'].toString());
      if (signature == null) return; // user cancelled prompt
      final res = await s.api.unlockVault(deviceId, challenge['challenge_id'].toString(), signature);
      if (res['ok'] == true) {
        s.setVault(true);
      } else {
        if (res['device_unknown'] == true) {
          await DeviceKey.clear();
          s.onSessionLost();
          return;
        }
        _fail((res['error'] ?? 'Unlock failed').toString());
      }
    } on DeviceKeyException catch (e) {
      if (e.invalidated) await DeviceKey.clear();
      _fail(e.message);
    } catch (e) {
      _fail('Unlock failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _repairViaQr() async {
    await DeviceKey.clear();
    await s.api.logout();
    s.onSessionLost();
  }

  @override
  Widget build(BuildContext context) {
    if (s.vaultOpen) return widget.child;
    if (!_loaded) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));

    final badge = _status.securityBadge;
    return Section(
      icon: Icons.lock_rounded,
      tint: HyprTheme.warning,
      title: s.strictVault ? 'Strict Vault Locked' : 'Vault Locked',
      subtitle: badge.isNotEmpty ? 'Biometric unlock · $badge' : 'Unlock with fingerprint or screen lock',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.purpose, style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.textMuted)),
        const SizedBox(height: 14),
        if (!_status.available)
          Text(
            'Set up a screen lock or fingerprint on your phone to use the biometric Vault Key.',
            style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.warning),
          )
        else if (_status.paired)
          FilledButton.icon(
            onPressed: _busy ? null : _unlock,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.fingerprint_rounded),
            label: const Text('Unlock Vault'),
          )
        else
          FilledButton.icon(
            onPressed: _busy ? null : _repairViaQr,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: const Text('Re-pair Phone via QR'),
          ),
        if (_error.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: HyprTheme.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline_rounded, size: 18, color: HyprTheme.danger),
              const SizedBox(width: 8),
              Expanded(child: Text(_error, style: TextStyle(fontSize: 12.5, height: 1.35, color: HyprTheme.textPrimary))),
            ]),
          ),
      ]),
    );
  }
}
