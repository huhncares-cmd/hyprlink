import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/session_store.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Everything about the PC itself: where it is, the player, other PCs, signing out.
class PcSheet extends StatefulWidget {
  final AppState state;
  final VoidCallback? onPlayer;
  final VoidCallback onLogout;
  final VoidCallback onLogoutEverywhere;
  final void Function(StoredSession pc) onSwitch;
  final VoidCallback onAdd;

  const PcSheet({
    super.key,
    required this.state,
    this.onPlayer,
    required this.onLogout,
    required this.onLogoutEverywhere,
    required this.onSwitch,
    required this.onAdd,
  });

  @override
  State<PcSheet> createState() => _PcSheetState();
}

class _PcSheetState extends State<PcSheet> {
  final _addrCtrl = TextEditingController();
  bool _scanning = true;
  bool _switching = false;
  String? _error;
  List<DiscoveredHost> _foundHosts = const [];
  List<StoredSession> _others = const [];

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
    final others = await SessionStore.others();
    if (!mounted) return;
    setState(() => _others = others);
    final list = await HyprApiClient.scan(
      hint: _api.baseUrl,
      knownUrls: [..._api.session.allKnownUrls, for (final pc in others) ...pc.allKnownUrls],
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

  void _refresh() {
    _state.refresh();
    _runScan();
  }

  Future<void> _logout({bool everywhere = false}) async {
    final host = _api.hostname.isEmpty ? tr('your PC') : _api.hostname;
    final yes = await confirm(
      context,
      title: everywhere ? tr('Sign out everywhere?') : tr('Sign out?'),
      text: everywhere ? tr('All phones are signed out of {host} and locked. This phone has to scan the QR code again.', {'host': host}) : tr('To reconnect to {host}, scan its QR code again.', {'host': host}),
      action: tr('Sign out'),
    );
    if (yes) everywhere ? widget.onLogoutEverywhere() : widget.onLogout();
  }

  static String _nameOf(StoredSession pc) => pc.hostname.isEmpty ? _hostOf(pc.baseUrl) : pc.hostname;

  Future<void> _remove(StoredSession pc) async {
    final yes = await confirm(
      context,
      title: tr('Remove {host}?', {'host': _nameOf(pc)}),
      text: tr('To reconnect to {host}, scan its QR code again.', {'host': _nameOf(pc)}),
      action: tr('Remove'),
    );
    if (!yes) return;
    await SessionStore.remove(pc);
    await DeviceKey.clear(pc.slot);
    if (mounted) setState(() => _others = [for (final o in _others) if (o.slot != pc.slot) o]);
    try {
      await HyprApiClient(pc, saves: false).request('POST', '/api/v1/auth/logout', body: {'everywhere': false});
    } catch (_) {
      // Not reachable: the login runs out by itself.
    }
  }

  static String _hostOf(String url) => Uri.tryParse(url)?.host ?? url;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final pin = _api.session.certPin;
    final found = {for (final h in _foundHosts) h.baseUrl: h};
    final byPin = {for (final h in _foundHosts) h.fingerprint: h};
    final paired = {for (final pc in _others) pc.certPin};
    // Our PC first, then addresses it had before, then PCs with HyprLink that this phone does not know.
    final urls = [
      ...found.values.where((h) => h.fingerprint == pin).map((h) => h.baseUrl),
      ..._api.session.allKnownUrls.where((u) => !found.containsKey(u)),
      ...found.values.where((h) => h.fingerprint != pin && !paired.contains(h.fingerprint)).map((h) => h.baseUrl),
    ];
    final check = Icon(Icons.check_rounded, color: c.primary);

    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) => SheetBody(
        title: _api.hostname.isEmpty ? tr('My PC') : _api.hostname,
        sub: _state.isOnline ? tr('Connected via {address}', {'address': _state.currentHostIp}) : _state.connectionDetail,
        trailing: [
          if (_scanning)
            const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)))
          else
            IconAction(Icons.refresh_rounded, tip: tr('Search again'), onTap: _refresh),
        ],
        children: [
          Group([
            for (final u in urls)
              GroupRow(
                found[u] != null && found[u]!.fingerprint != pin && found[u]!.hostname.isNotEmpty ? found[u]!.hostname : _hostOf(u),
                sub: u == _api.baseUrl && _state.isOnline
                    ? tr('Connected')
                    : found[u] == null
                        ? tr('Previously used')
                        : found[u]!.fingerprint == pin
                            ? tr('Reachable ({ms} ms)', {'ms': found[u]!.latencyMs})
                            : tr('Different PC at {address}', {'address': found[u]!.ip}),
                icon: found[u] == null && u != _api.baseUrl ? Icons.history_rounded : Icons.lan_rounded,
                trailing: u == _api.baseUrl && _state.isOnline ? check : null,
                onTap: _switching ? null : found[u] != null && found[u]!.fingerprint != pin ? widget.onAdd : () => _connectTo(u),
              ),
            if (urls.isEmpty) GroupRow(_scanning ? tr('Searching the network…') : tr('No PC found'), icon: Icons.lan_rounded),
          ]),
          const Gap(8),
          Field(
            controller: _addrCtrl,
            hint: tr('Enter address, e.g. 192.168.1.20'),
            keyboardType: TextInputType.url,
            onSubmitted: _connectTo,
            trailing: [RoundButton(Icons.arrow_forward_rounded, tip: tr('Connect'), size: 42, iconSize: 20, busy: _switching, onTap: _switching ? null : () => _connectTo(_addrCtrl.text))],
          ),
          if (_error != null) ...[const Gap(8), Notice(_error!)],
          const Gap(16),
          Group([
            for (final pc in _others)
              GroupRow(
                _nameOf(pc),
                sub: byPin[pc.certPin] == null ? tr('Paired') : tr('Reachable ({ms} ms)', {'ms': byPin[pc.certPin]!.latencyMs}),
                icon: Icons.computer_rounded,
                trailing: IconAction(Icons.delete_outline_rounded, tip: tr('Remove {host}', {'host': _nameOf(pc)}), onTap: () => _remove(pc)),
                onTap: () => widget.onSwitch(byPin[pc.certPin] == null ? pc : pc.withActiveUrl(byPin[pc.certPin]!.baseUrl)),
              ),
            GroupRow(tr('Pair another PC'), icon: Icons.add_rounded, onTap: widget.onAdd),
          ]),
          const Gap(10),
          if (widget.onPlayer != null) ...[
            Group([GroupRow(tr('Media player'), icon: Icons.music_note_rounded, chevron: true, onTap: widget.onPlayer)]),
            const Gap(10),
          ],
          Group([
            GroupRow(tr('Sign out'), icon: Icons.logout_rounded, onTap: _logout),
            GroupRow(tr('Sign out on all phones'), icon: Icons.phonelink_erase_rounded, danger: true, onTap: () => _logout(everywhere: true)),
          ]),
        ],
      ),
    );
  }
}
