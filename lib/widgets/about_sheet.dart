import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Compact About sheet (accessible from overflow menu / login footer without cluttering main navigation).
class AboutSheet extends StatefulWidget {
  final HyprApiClient? api;

  const AboutSheet({super.key, this.api});

  static Future<void> show(BuildContext context, {HyprApiClient? api}) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => AboutSheet(api: api),
      );

  @override
  State<AboutSheet> createState() => _AboutSheetState();
}

class _AboutSheetState extends State<AboutSheet> {
  Map<String, dynamic> _info = const {};
  DeviceKeyStatus _keyStatus = const DeviceKeyStatus();
  bool _allowScreenshots = Native.allowScreenshots;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait<dynamic>([
      Native.appInfo(),
      DeviceKey.status(),
    ]);
    if (!mounted) return;
    setState(() {
      _info = (results[0] as Map<String, dynamic>?) ?? const {};
      _keyStatus = (results[1] as DeviceKeyStatus?) ?? const DeviceKeyStatus();
    });
  }

  String get _versionName => _known(_info['version_name']);
  String get _versionCode => _known(_info['version_code']);
  static String _known(Object? raw) {
    final value = (raw ?? '').toString();
    return value.isEmpty || value == '0' ? '?' : value;
  }

  String get _packageName => (_info['package_name'] ?? 'dev.matjeschk.hyprlink').toString();
  String get _deviceLabel {
    final model = (_info['device_model'] ?? 'Android').toString();
    final rel = (_info['android_release'] ?? '').toString();
    final sdk = (_info['android_sdk'] ?? '').toString();
    if (rel.isEmpty) return model;
    return '$model · Android $rel${sdk.isNotEmpty ? ' (API $sdk)' : ''}';
  }

  String get _keystoreLabel {
    if (!_keyStatus.paired) return 'Not paired';
    final badge = _keyStatus.securityBadge;
    return badge.isNotEmpty ? badge : 'Android Keystore';
  }

  Future<void> _setAllowScreenshots(bool allow) async {
    setState(() => _allowScreenshots = allow);
    await Native.setAllowScreenshots(allow);
  }

  Future<void> _copyDiagnostics() async {
    final api = widget.api;
    final lines = <String>[
      'HyprLink Android v$_versionName (build $_versionCode)',
      'Package: $_packageName',
      'Auth Protocol: v2 (QR + Two-Key EC P-256)',
      'Keystore: $_keystoreLabel',
      'Device: $_deviceLabel',
      if (api != null && api.hostname.isNotEmpty) 'Desktop: ${api.hostname}',
      if (api != null && api.session.certPin.isNotEmpty) 'TLS Pin: ${api.session.certPin}',
      'License: GPL-3.0-or-later',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (mounted) toast(context, 'Version & diagnostics copied');
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final pin = api?.session.certPin ?? '';
    final pinShort = pin.length > 23 ? '${pin.substring(0, 23)}…' : pin;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [HyprTheme.accent, HyprTheme.accentCyan],
                  ),
                ),
                child: Icon(Icons.link_rounded, size: 24, color: HyprTheme.bgBase),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('HyprLink',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                  Text('v$_versionName (build $_versionCode)',
                      style: TextStyle(fontSize: 12.5, fontFamily: 'JetBrainsMonoNF', color: HyprTheme.accent)),
                ]),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, color: HyprTheme.textMuted),
              ),
            ]),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: HyprTheme.bgElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HyprTheme.borderSubtle),
              ),
              child: Column(children: [
                _row('Auth Protocol', 'v2 · QR + EC P-256'),
                _row('Keystore', _keystoreLabel),
                if (api != null && api.hostname.isNotEmpty) _row('Desktop', api.hostname),
                if (pinShort.isNotEmpty) _row('TLS SHA-256', pinShort, mono: true),
                _row('Device', _deviceLabel),
                _row('License', 'GPL-3.0-or-later'),
                _row('Author', 'Raphael Matjeschk', last: true),
              ]),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              key: const Key('about-allow-screenshots'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              dense: true,
              title: Text('Allow screenshots', style: TextStyle(fontSize: 13.5, color: HyprTheme.textPrimary)),
              subtitle: Text(
                _allowScreenshots
                    ? 'Vault, terminal & live view can be captured by screenshots and screen recordings'
                    : 'Vault, terminal & live view are hidden from screenshots and recents',
                style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
              ),
              value: _allowScreenshots,
              onChanged: _setAllowScreenshots,
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copyDiagnostics,
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text('Copy Info'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool mono = false, bool last = false}) => Padding(
        padding: EdgeInsets.only(bottom: last ? 0 : 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 104,
            child: Text(label, style: TextStyle(fontSize: 12.5, color: HyprTheme.textMuted)),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: mono ? 11.5 : 12.5,
                fontFamily: mono ? 'JetBrainsMonoNF' : null,
                color: HyprTheme.textPrimary,
              ),
            ),
          ),
        ]),
      );
}
