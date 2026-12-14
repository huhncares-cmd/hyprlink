import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import '../widgets/about_sheet.dart';
import '../widgets/ui.dart';

/// Cryptographic QR-first pairing screen (Protocol v2 — zero Linux passwords, zero blind TOFU).
///
/// The desktop's TLS certificate fingerprint and single-use pairing token are scanned out-of-band
/// via QR code, then this phone generates two independent Android Keystore keys (Device Key +
/// biometric Vault Key) and displays a matching 6-digit verification code for desktop approval.
class LoginScreen extends StatefulWidget {
  final HyprApiClient api;
  final VoidCallback onAuthenticated;
  final bool autoScan;

  const LoginScreen({
    super.key,
    required this.api,
    required this.onAuthenticated,
    this.autoScan = true,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _manualInput = TextEditingController();
  bool _showManual = false;
  bool _busy = false;
  String? _error;

  String _pairRequestId = '';
  String _pairPollSecret = '';
  String _pairCode = '';
  String _pairHost = '';
  Timer? _pollTimer;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _manualInput.dispose();
    super.dispose();
  }

  Future<void> _scanQr() async {
    setState(() => _error = null);
    try {
      final raw = await Native.scanQrCode();
      if (!mounted || raw == null || raw.isEmpty) return;
      await _startQrPairing(raw);
    } on PlatformException catch (e) {
      if (mounted) setState(() => _error = e.message ?? 'Camera permission required to scan QR code.');
    } catch (e) {
      if (mounted) setState(() => _error = 'QR scan failed: $e');
    }
  }

  Future<void> _startQrPairing(String rawUri) async {
    final parsed = QrPairingPayload.tryParse(rawUri);
    if (parsed == null) {
      setState(() => _error = 'Invalid HyprLink pairing QR code. Open HyprLink on your PC and click Pair Phone.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final keys = await DeviceKey.createKeyPairSet();
      final phone = await Native.phoneStatus();
      final model = (phone['model'] ?? 'Android').toString().trim();
      final res = await widget.api.submitQrPairing(
        qr: parsed,
        deviceName: model.isEmpty ? 'Smartphone' : model,
        devicePublicKey: keys.devicePublicKey,
        vaultPublicKey: keys.vaultPublicKey,
        deviceKeyHw: keys.deviceKeyHw,
        vaultKeyHw: keys.vaultKeyHw,
      );
      if (!mounted) return;
      if (res['ok'] != true) {
        await DeviceKey.clear();
        setState(() => _error = (res['error'] ?? 'Pairing failed').toString());
        return;
      }
      setState(() {
        _pairRequestId = (res['request_id'] ?? '').toString();
        _pairPollSecret = (res['poll_secret'] ?? '').toString();
        _pairCode = (res['code'] ?? '').toString();
        _pairHost = parsed.hostname.isNotEmpty ? parsed.hostname : 'Desktop';
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) => _pollApproval());
    } on DeviceKeyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Pairing failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pollApproval() async {
    if (_pairRequestId.isEmpty || _pairPollSecret.isEmpty) return;
    try {
      final res = await widget.api.pollQrPairing(_pairRequestId, _pairPollSecret);
      if (!mounted) return;
      final status = (res['status'] ?? '').toString();
      if (status == 'pending') return;
      _pollTimer?.cancel();
      if (status == 'approved' && res['device_id'] != null && widget.api.token.isNotEmpty) {
        await DeviceKey.setDeviceId(res['device_id'].toString());
        if (!mounted) return;
        widget.onAuthenticated();
        return;
      }
      await DeviceKey.clear();
      setState(() {
        _pairRequestId = '';
        _pairPollSecret = '';
        _pairCode = '';
        _error = status == 'denied'
            ? 'Pairing request was denied on PC.'
            : 'Pairing request expired — generate a fresh QR code on PC.';
      });
    } catch (_) {
      // transient network hiccup — next poll retries
    }
  }

  void _cancelWaiting() {
    _pollTimer?.cancel();
    DeviceKey.clear();
    setState(() {
      _pairRequestId = '';
      _pairPollSecret = '';
      _pairCode = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: HyprTheme.textMuted);
    final waiting = _pairRequestId.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [HyprTheme.accent, HyprTheme.accentCyan],
                      ),
                    ),
                    child: Icon(Icons.link_rounded, size: 38, color: HyprTheme.bgBase),
                  ),
                ),
                const SizedBox(height: 16),
                Text('HyprLink', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: HyprTheme.textPrimary)),
                const SizedBox(height: 4),
                Text('Pair cryptographically with your Linux desktop', textAlign: TextAlign.center, style: muted),
                const SizedBox(height: 24),

                if (waiting)
                  _waitingCard()
                else
                  Section(
                    icon: Icons.qr_code_scanner_rounded,
                    tint: HyprTheme.accent,
                    title: 'Pair with PC',
                    subtitle: 'No Linux password required · pinned TLS + hardware keys',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _step('1', 'Open HyprLink on your desktop and click "Pair Phone".'),
                      _step('2', 'Scan the single-use QR code to pin TLS and generate device keys.'),
                      _step('3', 'Verify the matching 6-digit code and approve on desktop.'),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: _busy ? null : _scanQr,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        icon: _busy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.qr_code_scanner_rounded),
                        label: Text(_busy ? 'Generating keys…' : 'Scan QR Code on PC'),
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _busy ? null : () => setState(() => _showManual = !_showManual),
                        icon: Icon(_showManual ? Icons.expand_less_rounded : Icons.keyboard_rounded, size: 18),
                        label: const Text('Enter pairing code manually'),
                      ),
                      if (_showManual) ...[
                        const SizedBox(height: 6),
                        TextField(
                          controller: _manualInput,
                          decoration: InputDecoration(
                            hintText: 'hyprlink://pair?v=2&...',
                            prefixIcon: Icon(Icons.vpn_key_outlined, size: 20, color: HyprTheme.textMuted),
                            suffixIcon: SmallIconButton(
                              Icons.arrow_forward_rounded,
                              tooltip: 'Pair',
                              color: HyprTheme.accent,
                              onPressed: _busy ? null : () => _startQrPairing(_manualInput.text),
                            ),
                          ),
                          onSubmitted: (_) => _startQrPairing(_manualInput.text),
                        ),
                      ],
                    ]),
                  ),

                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: HyprTheme.danger.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: HyprTheme.danger.withValues(alpha: 0.4)),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.error_outline_rounded, size: 18, color: HyprTheme.danger),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_error!, style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.textPrimary))),
                    ]),
                  ),
                ],

                const SizedBox(height: 16),
                Center(
                  child: TextButton(
                    onPressed: () => AboutSheet.show(context, api: widget.api),
                    style: TextButton.styleFrom(
                      foregroundColor: HyprTheme.textMuted,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('About HyprLink', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _waitingCard() {
    return Section(
      icon: Icons.verified_user_rounded,
      tint: HyprTheme.warning,
      title: 'Confirm on $_pairHost',
      subtitle: 'Approve only if this exact 6-digit code appears on your PC',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 22),
          decoration: BoxDecoration(
            color: HyprTheme.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HyprTheme.accent.withValues(alpha: 0.45)),
          ),
          child: Column(children: [
            Text(
              _pairCode,
              style: TextStyle(
                fontSize: 36,
                height: 1.0,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
                color: HyprTheme.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: HyprTheme.accent)),
              const SizedBox(width: 10),
              Text('Waiting for approval on desktop…', style: TextStyle(fontSize: 13, color: HyprTheme.textSecondary)),
            ]),
          ]),
        ),
        const SizedBox(height: 10),
        TextButton.icon(
          onPressed: _cancelWaiting,
          icon: const Icon(Icons.close_rounded, size: 18),
          label: const Text('Cancel'),
        ),
      ]),
    );
  }

  Widget _step(String n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: HyprTheme.accent.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: Text(n, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: HyprTheme.accent)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, height: 1.35, color: HyprTheme.textSecondary))),
        ]),
      );
}
