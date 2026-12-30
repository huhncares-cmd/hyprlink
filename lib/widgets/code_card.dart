import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// The code that the PC shows as well, while it waits for somebody to allow this phone.
class CodeCard extends StatelessWidget {
  final String code;
  final String host;

  const CodeCard(this.code, {super.key, this.host = ''});

  @override
  Widget build(BuildContext context) {
    final ink = context.c.onPrimaryContainer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(20, 34, 20, 26),
        decoration: BoxDecoration(color: context.c.primaryContainer, borderRadius: BorderRadius.circular(32)),
        child: Column(children: [
          FittedBox(
            child: Text(code, style: flex(58, w: 600, h: 1, color: ink).copyWith(letterSpacing: 5, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          const Gap(24),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink)),
            const Gap(12),
            Flexible(child: Txt(host.isEmpty ? tr('Waiting for your PC') : tr('Waiting for {host}', {'host': host}), 16, w: 500, color: ink)),
          ]),
        ]),
      ),
      const Gap(10),
      Group([GroupRow(tr('Confirm on your PC'), sub: tr('Only allow it if your PC shows this code'), subLines: 2, icon: Icons.verified_user_rounded)]),
    ]);
  }
}

/// Makes a new Vault Key and waits until the PC allows it. Closes with true when it did.
class VaultKeySheet extends StatefulWidget {
  final HyprApiClient api;

  const VaultKeySheet(this.api, {super.key});

  static Future<bool> show(BuildContext context, HyprApiClient api) async => await showSheet<bool>(context, (_) => VaultKeySheet(api)) == true;

  @override
  State<VaultKeySheet> createState() => _VaultKeySheetState();
}

class _VaultKeySheetState extends State<VaultKeySheet> {
  Map<String, dynamic> _request = const {};
  String _error = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final res = await widget.api.submitVaultKey(await DeviceKey.createVaultKey(widget.api.session.slot));
      if (!mounted) return;
      setState(() => res['ok'] == true ? _request = res : _error = '${res['error'] ?? tr("The PC isn't responding")}');
      if (res['ok'] == true) _timer = Timer.periodic(const Duration(milliseconds: 1400), (_) => _poll());
    } on DeviceKeyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr("The PC isn't responding"));
    }
  }

  Future<void> _poll() async {
    final String status;
    try {
      status = '${(await widget.api.pollQrPairing('${_request['request_id']}', '${_request['poll_secret']}'))['status']}';
    } catch (_) {
      return; // the next poll tries again
    }
    if (_timer?.isActive != true || !const {'approved', 'denied', 'expired'}.contains(status)) return;
    _timer?.cancel();
    if (status == 'approved') await DeviceKey.vaultKeyAllowed(widget.api.session.slot);
    if (!mounted) return;
    if (status == 'approved') return Navigator.pop(context, true);
    setState(() => _error = status == 'denied' ? tr('This was declined on the PC.') : tr('The request timed out. Try again.'));
  }

  @override
  Widget build(BuildContext context) => SheetBody(title: tr('Allow on the PC'), children: [
        if (_error.isNotEmpty)
          Notice(_error)
        else if (_request.isEmpty)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else
          CodeCard('${_request['code']}', host: widget.api.session.hostname),
        const Gap(16),
        Pill(tr('Cancel'), height: 54, size: 16, onTap: () => Navigator.pop(context, false)),
      ]);
}
