import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import 'ui.dart';

/// Version, how this phone is paired, screenshots, licences.
class AboutSheet extends StatefulWidget {
  final HyprApiClient? api;

  const AboutSheet({super.key, this.api});

  static Future<void> show(BuildContext context, {HyprApiClient? api}) => showSheet<void>(context, (_) => AboutSheet(api: api));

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
    return '$model, Android $rel${sdk.isNotEmpty ? ' (API $sdk)' : ''}';
  }

  String get _keystoreLabel {
    if (!_keyStatus.paired) return 'Not paired yet';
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
    if (mounted) toast(context, 'Copied');
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final pin = api?.session.certPin ?? '';
    return SheetBody(
      title: 'HyprLink',
      sub: 'Version $_versionName, build $_versionCode',
      trailing: [IconAction(Icons.copy_rounded, tip: 'Copy this for a bug report', onTap: _copyDiagnostics)],
      children: [
        Group([
          if (api != null && api.hostname.isNotEmpty) GroupRow(api.hostname, sub: 'Paired PC', icon: Icons.computer_rounded),
          GroupRow(_deviceLabel, sub: 'This phone', icon: Icons.smartphone_rounded),
          GroupRow('Keys', sub: _keystoreLabel, icon: Icons.key_rounded),
          if (pin.isNotEmpty) GroupRow('Certificate', sub: pin, subLines: 3, icon: Icons.verified_user_rounded),
        ]),
        const Gap(10),
        Group([
          ToggleRow(
            'Allow screenshots',
            key: const Key('about-allow-screenshots'),
            sub: _allowScreenshots ? 'Everything can be captured, also the terminal' : 'Terminal, live view and locked parts stay hidden',
            icon: Icons.screenshot_rounded,
            value: _allowScreenshots,
            onChanged: _setAllowScreenshots,
          ),
        ]),
        const Gap(10),
        Group([
          const GroupRow('Raphael Matjeschk', sub: 'Made by', icon: Icons.person_rounded),
          GroupRow('Licences', sub: 'Free software, GPL-3.0-or-later', icon: Icons.description_rounded, chevron: true, onTap: () => showLicensePage(context: context, applicationName: 'HyprLink', applicationVersion: _versionName)),
        ]),
      ],
    );
  }
}
