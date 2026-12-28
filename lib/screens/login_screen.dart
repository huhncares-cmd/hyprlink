import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../services/compat.dart';
import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/ui.dart';

/// Pairing with a QR code: no Linux password, and no certificate is trusted blindly.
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
      if (mounted) setState(() => _error = e.message ?? tr('Camera access is needed to scan the code.'));
    } catch (e) {
      if (mounted) setState(() => _error = tr("Couldn't scan the code."));
    }
  }

  Future<void> _startQrPairing(String rawUri) async {
    final parsed = QrPairingPayload.tryParse(rawUri);
    if (parsed == null) {
      final problem = CompatProblem.ofQrCode(rawUri);
      setState(() => _error = problem.exists ? problem.text : tr('This is not a HyprLink code. On your PC, open HyprLink and select “Show QR code”.'));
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
        final problem = await widget.api.compatProblem();
        await DeviceKey.clear();
        if (!mounted) return;
        setState(() => _error = problem != null && problem.exists ? problem.text : (res['error'] ?? tr('Pairing failed')).toString());
        return;
      }
      setState(() {
        _pairRequestId = (res['request_id'] ?? '').toString();
        _pairPollSecret = (res['poll_secret'] ?? '').toString();
        _pairCode = (res['code'] ?? '').toString();
        _pairHost = parsed.hostname;
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) => _pollApproval());
    } on DeviceKeyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = tr("Can't reach the PC. Make sure both devices are on the same network."));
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
            ? tr('Pairing was declined on the PC.')
            : tr('The request timed out. Create a new QR code on the PC.');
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
    final c = context.c;
    final waiting = _pairRequestId.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 460, minHeight: box.maxHeight - 44),
                child: IntrinsicHeight(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Txt('HyprLink', 44, w: 650, round: 100, color: c.onSurface),
                        const Gap(6),
                        Text(waiting ? tr('Compare the codes') : tr('Connect your phone to your PC'), style: flex(18, h: 1.35, color: c.onSurfaceVariant)),
                      ]),
                    ),
                    const Gap(28),
                    if (waiting) ..._waiting() else ..._start(),
                    if (_error != null) ...[const Gap(12), Notice(_error!)],
                    const Spacer(),
                    const Gap(24),
                    Center(child: TextButton(onPressed: () => SettingsSheet.show(context, api: widget.api), child: Text(tr('Settings')))),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _start() => [
        Group([
          _step(1, tr('On your PC, open HyprLink and select “Show QR code”.')),
          _step(2, tr('Scan the QR code. It confirms the identity of your PC.')),
          _step(3, tr('Check that both screens show the same code, then allow the phone on your PC.')),
        ]),
        const Gap(16),
        Pill.main(_busy ? tr('Creating keys…') : tr('Scan QR code'), icon: Icons.qr_code_scanner_rounded, height: 60, size: 17, busy: _busy, onTap: _busy ? null : _scanQr),
        const Gap(8),
        Pill(tr('Enter code manually'), icon: Icons.keyboard_rounded, height: 54, size: 16, onTap: _busy ? null : () => setState(() => _showManual = !_showManual)),
        if (_showManual) ...[
          const Gap(12),
          Field(
            controller: _manualInput,
            hint: 'hyprlink://pair?v=2&...',
            autofocus: true,
            keyboardType: TextInputType.url,
            onSubmitted: _startQrPairing,
            trailing: [
              RoundButton(Icons.arrow_forward_rounded, tip: tr('Pair'), size: 42, iconSize: 20, bg: context.c.primary, fg: context.c.onPrimary, onTap: _busy ? null : () => _startQrPairing(_manualInput.text)),
            ],
          ),
        ],
      ];

  Widget _step(int n, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 18, 14),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: context.c.secondaryContainer, shape: BoxShape.circle),
            child: Txt('$n', 17, w: 600, color: context.c.onSecondaryContainer),
          ),
          const Gap(14),
          Expanded(child: Text(text, style: flex(16, h: 1.35, color: context.c.onSurface))),
        ]),
      );

  List<Widget> _waiting() {
    final ink = context.c.onPrimaryContainer;
    return [
      Container(
        padding: const EdgeInsets.fromLTRB(20, 34, 20, 26),
        decoration: BoxDecoration(color: context.c.primaryContainer, borderRadius: BorderRadius.circular(32)),
        child: Column(children: [
          FittedBox(
            child: Text(_pairCode, style: flex(58, w: 600, h: 1, color: ink).copyWith(letterSpacing: 5, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          const Gap(24),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink)),
            const Gap(12),
            Flexible(child: Txt(_pairHost.isEmpty ? tr('Waiting for your PC') : tr('Waiting for {host}', {'host': _pairHost}), 16, w: 500, color: ink)),
          ]),
        ]),
      ),
      const Gap(10),
      Group([GroupRow(tr('Confirm on your PC'), sub: tr('Only allow it if your PC shows this code'), subLines: 2, icon: Icons.verified_user_rounded)]),
      const Gap(16),
      Pill(tr('Cancel'), height: 54, size: 16, onTap: _cancelWaiting),
    ];
  }
}
