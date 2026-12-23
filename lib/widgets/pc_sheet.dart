import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'about_sheet.dart';
import 'ui.dart';

/// Everything about the PC itself: where it is, the player, about, signing out.
class PcSheet extends StatefulWidget {
  final AppState state;
  final VoidCallback? onPlayer;
  final VoidCallback onLogout;
  final VoidCallback onLogoutEverywhere;

  const PcSheet({super.key, required this.state, this.onPlayer, required this.onLogout, required this.onLogoutEverywhere});

  static Future<void> show(BuildContext context, AppState state, {VoidCallback? onPlayer, required VoidCallback onLogout, required VoidCallback onLogoutEverywhere}) =>
      showSheet<void>(context, (_) => PcSheet(state: state, onPlayer: onPlayer, onLogout: onLogout, onLogoutEverywhere: onLogoutEverywhere));

  @override
  State<PcSheet> createState() => _PcSheetState();
}

class _PcSheetState extends State<PcSheet> {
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

  void _refresh() {
    _state.refresh();
    _runScan();
  }

  Future<void> _logout({bool everywhere = false}) async {
    final host = _api.hostname.isEmpty ? 'the PC' : _api.hostname;
    final yes = await confirm(
      context,
      title: everywhere ? 'Sign out everywhere?' : 'Sign out?',
      text: everywhere ? 'Every phone signed in to $host has to be paired again.' : 'To use $host again, you scan its QR code once more.',
      action: 'Sign out',
    );
    if (yes) everywhere ? widget.onLogoutEverywhere() : widget.onLogout();
  }

  static String _hostOf(String url) => Uri.tryParse(url)?.host ?? url;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final pin = _api.session.certPin;
    final found = {for (final h in _foundHosts) h.baseUrl: h};
    // Our PC first, then addresses it had before, then other PCs with HyprLink.
    final urls = [
      ...found.values.where((h) => h.fingerprint == pin).map((h) => h.baseUrl),
      ..._api.session.allKnownUrls.where((u) => !found.containsKey(u)),
      ...found.values.where((h) => h.fingerprint != pin).map((h) => h.baseUrl),
    ];
    final check = Icon(Icons.check_rounded, color: c.primary);

    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) => SheetBody(
        title: _api.hostname.isEmpty ? 'My PC' : _api.hostname,
        sub: _state.isOnline ? 'Connected over ${_state.currentHostIp}' : _state.connectionDetail,
        trailing: [
          if (_scanning)
            const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)))
          else
            IconAction(Icons.refresh_rounded, tip: 'Search again', onTap: _refresh),
        ],
        children: [
          Group([
            for (final u in urls)
              GroupRow(
                found[u] != null && found[u]!.fingerprint != pin && found[u]!.hostname.isNotEmpty ? found[u]!.hostname : _hostOf(u),
                sub: u == _api.baseUrl && _state.isOnline
                    ? 'In use'
                    : found[u] == null
                        ? 'Address from before'
                        : found[u]!.fingerprint == pin
                            ? 'Answers in ${found[u]!.latencyMs} ms'
                            : 'Another PC at ${found[u]!.ip}',
                icon: found[u] == null && u != _api.baseUrl ? Icons.history_rounded : Icons.lan_rounded,
                trailing: u == _api.baseUrl && _state.isOnline ? check : null,
                onTap: _switching ? null : () => _connectTo(u),
              ),
            if (urls.isEmpty) GroupRow(_scanning ? 'Searching the network' : 'No PC found', icon: Icons.lan_rounded),
          ]),
          const Gap(8),
          Field(
            controller: _addrCtrl,
            hint: 'Other address, e.g. 192.168.1.20',
            keyboardType: TextInputType.url,
            onSubmitted: _connectTo,
            trailing: [RoundButton(Icons.arrow_forward_rounded, tip: 'Connect', size: 42, iconSize: 20, busy: _switching, onTap: _switching ? null : () => _connectTo(_addrCtrl.text))],
          ),
          if (_error != null) ...[const Gap(8), Notice(_error!)],
          const Gap(16),
          Group([
            if (widget.onPlayer != null) GroupRow('Player', icon: Icons.music_note_rounded, chevron: true, onTap: widget.onPlayer),
            GroupRow('About HyprLink', icon: Icons.info_rounded, chevron: true, onTap: () => AboutSheet.show(context, api: _api)),
          ]),
          const Gap(10),
          Group([
            GroupRow('Sign out', icon: Icons.logout_rounded, onTap: _logout),
            GroupRow('Sign out on all phones', icon: Icons.phonelink_erase_rounded, danger: true, onTap: () => _logout(everywhere: true)),
          ]),
        ],
      ),
    );
  }
}
