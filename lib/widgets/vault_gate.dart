import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/device_key.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Shows [child] while the desktop vault is unlocked. Otherwise:
/// * not paired → pair this phone (code confirmed in the desktop's power menu),
/// * waiting → shows the code until the desktop approves or denies,
/// * paired → unlock with fingerprint / screen lock (signed challenge).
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
  String _pairCode = '';
  String _pairRequest = '';
  Timer? _pairPoll;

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
    _pairPoll?.cancel();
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

  // ---------------------------------------------------------------- pairing
  Future<void> _startPairing() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final publicKey = await DeviceKey.createKey();
      final phone = await Native.phoneStatus();
      final name = (phone['model'] ?? 'Smartphone').toString();
      final res = await s.api.requestPairing(name, publicKey);
      if (res['ok'] != true) return _fail((res['error'] ?? 'Kopplung fehlgeschlagen').toString());
      setState(() {
        _pairRequest = res['request_id'].toString();
        _pairCode = res['code'].toString();
      });
      _pairPoll?.cancel();
      _pairPoll = Timer.periodic(const Duration(milliseconds: 1500), (_) => _checkPairing());
    } on DeviceKeyException catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail('Kopplung fehlgeschlagen: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkPairing() async {
    if (_pairRequest.isEmpty) return;
    final res = await s.api.pairStatus(_pairRequest);
    final status = (res['status'] ?? '').toString();
    if (status == 'pending' || !mounted) return;
    _pairPoll?.cancel();
    setState(() {
      _pairRequest = '';
      _pairCode = '';
    });
    if (status == 'approved' && res['device_id'] != null) {
      await DeviceKey.setDeviceId(res['device_id'].toString());
      await _unlock(); // first unlock right away
    } else {
      await DeviceKey.clear();
      _fail(status == 'denied' ? 'Am PC abgelehnt.' : 'Anfrage abgelaufen – bitte erneut koppeln.');
    }
  }

  void _cancelPairing() {
    _pairPoll?.cancel();
    DeviceKey.clear();
    setState(() {
      _pairRequest = '';
      _pairCode = '';
    });
  }

  // ----------------------------------------------------------------- unlock
  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final deviceId = await DeviceKey.deviceId();
      final challenge = await s.api.vaultChallenge(deviceId);
      if (challenge['device_unknown'] == true) {
        await DeviceKey.clear();
        return _fail('Dieses Handy ist am PC nicht mehr gekoppelt – bitte neu koppeln.');
      }
      if (challenge['ok'] != true) return _fail((challenge['error'] ?? 'Desktop nicht erreichbar').toString());
      final signature = await DeviceKey.sign(challenge['nonce'].toString());
      if (signature == null) return; // cancelled
      final res = await s.api.unlockVault(deviceId, challenge['challenge_id'].toString(), signature);
      if (res['ok'] == true) {
        s.setVault(true);
      } else {
        if (res['device_unknown'] == true) await DeviceKey.clear();
        _fail((res['error'] ?? 'Entsperren fehlgeschlagen').toString());
      }
    } on DeviceKeyException catch (e) {
      if (e.invalidated) await DeviceKey.clear();
      _fail(e.message);
    } catch (e) {
      _fail('Entsperren fehlgeschlagen: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpair() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kopplung aufheben?'),
        content: const Text('Der Geräteschlüssel wird gelöscht und am PC entfernt. Danach musst du das Handy neu koppeln.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: HyprTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Aufheben'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final id = await DeviceKey.deviceId();
    if (id.isNotEmpty) await s.api.revokeVaultDevice(id);
    await DeviceKey.clear();
  }

  // -------------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    if (s.vaultOpen) return widget.child;
    if (!_loaded) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));

    final waiting = _pairRequest.isNotEmpty;
    return Section(
      icon: waiting ? Icons.phonelink_lock_rounded : (_status.paired ? Icons.lock_rounded : Icons.phonelink_setup_rounded),
      tint: HyprTheme.warning,
      title: waiting ? 'Am PC bestätigen' : (_status.paired ? 'Gesperrt' : 'Handy koppeln'),
      subtitle: waiting ? 'Code im Power-Menü vergleichen' : (_status.paired ? 'Mit Fingerabdruck entsperren' : 'Einmalig, danach per Fingerabdruck'),
      actions: [
        if (_status.paired && !waiting) SmallIconButton(Icons.link_off_rounded, tooltip: 'Kopplung aufheben', onPressed: _busy ? null : _unpair),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.purpose, style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.textMuted)),
        const SizedBox(height: 14),
        if (!_status.available)
          _note(Icons.fingerprint_rounded, 'Richte am Handy eine Displaysperre oder einen Fingerabdruck ein – '
              'der Geräteschlüssel lässt sich nur damit benutzen.')
        else if (waiting)
          _waiting()
        else if (_status.paired)
          FilledButton.icon(
            onPressed: _busy ? null : _unlock,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.fingerprint_rounded),
            label: const Text('Entsperren'),
          )
        else ...[
          _step('1', 'Handy erzeugt einen eigenen Schlüssel im Sicherheitschip.'),
          _step('2', 'Am PC öffnet sich das Power-Menü mit einem Code.'),
          _step('3', 'Stimmt der Code überein, dort auf „Erlauben“ klicken.'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _startPairing,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link_rounded),
            label: const Text('Mit diesem PC koppeln'),
          ),
        ],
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

  Widget _waiting() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: HyprTheme.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: HyprTheme.accent.withValues(alpha: 0.45)),
        ),
        child: Column(children: [
          Text(_pairCode,
              style: TextStyle(fontSize: 34, height: 1.0, fontWeight: FontWeight.w800, letterSpacing: 4, color: HyprTheme.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: HyprTheme.accent)),
            const SizedBox(width: 10),
            Text('Warte auf Bestätigung am PC…', style: TextStyle(fontSize: 13, height: 1.0, color: HyprTheme.textSecondary)),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      TextButton.icon(onPressed: _cancelPairing, icon: const Icon(Icons.close_rounded, size: 18), label: const Text('Abbrechen')),
    ]);
  }

  Widget _step(String n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: HyprTheme.accent.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: Text(n, style: TextStyle(fontSize: 12, height: 1.0, fontWeight: FontWeight.w700, color: HyprTheme.accent)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, height: 1.3, color: HyprTheme.textSecondary))),
        ]),
      );

  Widget _note(IconData icon, String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: HyprTheme.bgElevated, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icon, color: HyprTheme.warning),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.textSecondary))),
        ]),
      );
}
