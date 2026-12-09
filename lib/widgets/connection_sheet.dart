import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Bottom sheet allowing the user to switch between LAN / Wi-Fi / VPN endpoints without signing out.
class ConnectionSheet extends StatefulWidget {
  final AppState state;

  const ConnectionSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => ConnectionSheet(state: state),
      );

  @override
  State<ConnectionSheet> createState() => _ConnectionSheetState();
}

class _ConnectionSheetState extends State<ConnectionSheet> {
  final _addrCtrl = TextEditingController();
  bool _scanning = true;
  bool _switching = false;
  String? _error;
  List<DiscoveredHost> _foundHosts = const [];

  AppState get _state => widget.state;
  HyprApiClient get _api => _state.api;

  @override
  void initState() {
    super.initState();
    _runScan();
  }

  @override
  void dispose() {
    _addrCtrl.dispose();
    super.dispose();
  }

  Future<void> _runScan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    final list = await HyprApiClient.scan(
      hint: _api.baseUrl,
      knownUrls: _api.session.allKnownUrls,
      hostname: _api.hostname,
    );
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _foundHosts = list;
    });
  }

  Future<void> _connectTo(String url) async {
    if (_switching || url.trim().isEmpty) return;
    setState(() {
      _switching = true;
      _error = null;
    });
    final err = await _state.switchEndpoint(url);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _switching = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final known = _api.session.allKnownUrls;
    final pin = _api.session.certPin;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(Icons.wifi_find_rounded, color: HyprTheme.accentCyan, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Network & Connection',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                    Text(
                      'Stay signed in — switch to your desktop IP on the current Wi-Fi.',
                      style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                    ),
                  ]),
                ),
                if (_scanning)
                  const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  SmallIconButton(Icons.refresh_rounded, tooltip: 'Scan again', color: HyprTheme.accent, onPressed: _runScan),
              ]),
              const SizedBox(height: 14),
              if (_foundHosts.isNotEmpty) ...[
                Text('Found on this network',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
                const SizedBox(height: 6),
                for (final h in _foundHosts) _hostTile(h, pin),
                const SizedBox(height: 8),
              ] else if (!_scanning) ...[
                const Hint('No desktop found via scan. Pick a remembered address or enter the current IP.'),
                const SizedBox(height: 10),
              ],
              if (known.isNotEmpty) ...[
                Text('Known addresses',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final u in known)
                      ActionChip(
                        avatar: Icon(
                          u == _api.baseUrl ? Icons.radio_button_checked_rounded : Icons.lan_outlined,
                          size: 16,
                          color: u == _api.baseUrl ? HyprTheme.accent : HyprTheme.textMuted,
                        ),
                        label: Text(Uri.tryParse(u)?.host ?? u, style: const TextStyle(fontSize: 12)),
                        onPressed: _switching ? null : () => _connectTo(u),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _addrCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'Manual IP, e.g. 192.168.1.20',
                  prefixIcon: Icon(Icons.dns_rounded, size: 20, color: HyprTheme.textMuted),
                  suffixIcon: _switching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : SmallIconButton(
                          Icons.arrow_forward_rounded,
                          tooltip: 'Connect',
                          color: HyprTheme.accent,
                          onPressed: () => _connectTo(_addrCtrl.text),
                        ),
                ),
                onSubmitted: _connectTo,
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: HyprTheme.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_error!, style: TextStyle(fontSize: 12.5, color: HyprTheme.textPrimary)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _hostTile(DiscoveredHost h, String pin) {
    final isCurrent = h.baseUrl == _api.baseUrl && _state.isOnline;
    final matchesPin = h.fingerprint == pin;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isCurrent ? HyprTheme.accent.withValues(alpha: 0.14) : HyprTheme.bgElevated,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _switching ? null : () => _connectTo(h.baseUrl),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(
                matchesPin ? Icons.verified_rounded : Icons.computer_rounded,
                color: matchesPin ? HyprTheme.success : HyprTheme.textMuted,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    h.hostname.isNotEmpty ? h.hostname : h.ip,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary),
                  ),
                  Text(
                    '${h.ip} · ${h.latencyMs} ms${matchesPin ? ' · Your desktop' : ' · Different desktop'}',
                    style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted),
                  ),
                ]),
              ),
              Icon(Icons.arrow_forward_ios_rounded, size: 14, color: HyprTheme.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}
