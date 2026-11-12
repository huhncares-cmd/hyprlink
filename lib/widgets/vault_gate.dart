import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/biometric_vault.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Shows [child] while the desktop vault (file manager, shell, processes) is unlocked,
/// otherwise the unlock form: fingerprint, or Linux password + SSH private key.
class VaultGate extends StatefulWidget {
  final AppState state;
  final String purpose;
  final Widget child;

  const VaultGate({super.key, required this.state, required this.purpose, required this.child});

  @override
  State<VaultGate> createState() => _VaultGateState();
}

class _VaultGateState extends State<VaultGate> {
  final _password = TextEditingController();
  late final _sshKey = TextEditingController(text: widget.state.api.session.sshKey);
  bool _busy = false;
  String _error = '';
  BiometricVaultStatus _bio = const BiometricVaultStatus();

  @override
  void initState() {
    super.initState();
    BiometricVault.status().then((s) {
      if (mounted) setState(() => _bio = s);
    });
  }

  @override
  void dispose() {
    _password.dispose();
    _sshKey.dispose();
    super.dispose();
  }

  Future<void> _unlockWithPassword() async {
    final key = _sshKey.text.trim();
    if (_password.text.isEmpty || key.isEmpty) {
      setState(() => _error = 'Passwort und privaten SSH-Schlüssel eingeben.');
      return;
    }
    if (RegExp(r'^(ssh-|ecdsa-sha2-|sk-)').hasMatch(key)) {
      setState(() => _error = 'Das ist der öffentliche Schlüssel (.pub). Gebraucht wird der private Teil – '
          'die Datei ohne .pub, beginnt mit „-----BEGIN OPENSSH PRIVATE KEY-----“.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    final api = widget.state.api;
    final res = await api.unlockVault(_password.text, _sshKey.text.trim());
    await api.rememberSshKey(_sshKey.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res['ok'] != true) {
      setState(() => _error = (res['error'] ?? 'Entsperren fehlgeschlagen').toString());
      return;
    }
    _password.clear();
    widget.state.setVault(true);
    if (_bio.available && !_bio.enrolled) _offerBiometrics();
  }

  Future<void> _unlockWithBiometrics() async {
    setState(() => _busy = true);
    try {
      final cred = await BiometricVault.unlock();
      if (cred == null) return;
      final res = await widget.state.api.unlockVaultWithDevice(cred.deviceId, cred.secret);
      if (res['ok'] == true) {
        widget.state.setVault(true);
      } else {
        if (res['device_unknown'] == true) await BiometricVault.clear();
        if (mounted) toast(context, (res['error'] ?? 'Entsperren fehlgeschlagen').toString());
      }
    } on BiometricVaultException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      final s = await BiometricVault.status();
      if (mounted) {
        setState(() {
          _busy = false;
          _bio = s;
        });
      }
    }
  }

  Future<void> _offerBiometrics() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mit Fingerabdruck entsperren?'),
        content: const Text('Das Handy bekommt einen eigenen Schlüssel im Android-Keystore. '
            'Passwort und SSH-Schlüssel werden dafür nicht gespeichert.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Nicht jetzt')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Einrichten')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await widget.state.api.enrollVaultDevice();
      if (res['ok'] != true) throw BiometricVaultException((res['error'] ?? 'Fehlgeschlagen').toString());
      await BiometricVault.store(deviceId: res['device_id'].toString(), secret: res['device_secret'].toString());
      final s = await BiometricVault.status();
      if (mounted) setState(() => _bio = s);
    } on BiometricVaultException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _removeBiometrics() async {
    final id = await BiometricVault.storedDeviceId();
    if (id.isNotEmpty) await widget.state.api.revokeVaultDevice(id);
    await BiometricVault.clear();
    final s = await BiometricVault.status();
    if (mounted) setState(() => _bio = s);
  }

  Future<void> _pickKeyFile() async {
    final file = await Native.pickFile();
    if (file != null) _sshKey.text = String.fromCharCodes(file.bytes).trim();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.state.vaultOpen) return widget.child;
    final quick = _bio.available && _bio.enrolled;
    return Section(
      icon: Icons.lock_rounded,
      tint: HyprTheme.warning,
      title: 'Gesperrt',
      subtitle: 'Zweite Freigabe nötig',
      actions: [if (quick) SmallIconButton(Icons.link_off_rounded, tooltip: 'Fingerabdruck entfernen', onPressed: _removeBiometrics)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.purpose, style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
          const SizedBox(height: 14),
          if (quick) ...[
            FilledButton.icon(
              onPressed: _busy ? null : _unlockWithBiometrics,
              icon: const Icon(Icons.fingerprint_rounded),
              label: const Text('Entsperren'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
            const SizedBox(height: 10),
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('Mit Passwort und SSH-Schlüssel', style: TextStyle(fontSize: 13, color: HyprTheme.textSecondary)),
                children: [_passwordForm()],
              ),
            ),
          ] else
            _passwordForm(),
        ],
      ),
    );
  }

  Widget _passwordForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _password,
          obscureText: true,
          decoration: InputDecoration(hintText: 'Linux-Passwort', prefixIcon: Icon(Icons.password_rounded, size: 20, color: HyprTheme.textMuted)),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _sshKey,
          maxLines: 3,
          minLines: 1,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            hintText: 'Privater SSH-Schlüssel',
            prefixIcon: Icon(Icons.key_rounded, size: 20, color: HyprTheme.textMuted),
            suffixIcon: SmallIconButton(Icons.folder_open_rounded, tooltip: 'Aus Datei', onPressed: _pickKeyFile),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text('Privater Schlüssel, z. B. Inhalt von ~/.ssh/hyprlink_ed25519 (nicht die .pub-Datei).',
              style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted)),
        ),
        if (_error.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: HyprTheme.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline_rounded, size: 18, color: HyprTheme.danger),
              const SizedBox(width: 8),
              Expanded(child: Text(_error, style: TextStyle(fontSize: 12.5, height: 1.35, color: HyprTheme.textPrimary))),
            ]),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _unlockWithPassword,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          icon: const Icon(Icons.lock_open_rounded, size: 18),
          label: Text(_busy ? 'Prüfe…' : 'Entsperren'),
        ),
      ],
    );
  }
}
