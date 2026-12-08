import 'package:flutter/material.dart';

import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import '../widgets/ui.dart';

/// Finds the desktop on the LAN and signs in with the Linux account. The TLS certificate
/// fingerprint shown here gets pinned; compare it with the one in the desktop's power menu.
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
  late final _url = TextEditingController(text: widget.api.session.baseUrl);
  late final _user = TextEditingController(text: widget.api.session.username);
  final _password = TextEditingController();
  List<DiscoveredHost> _hosts = const [];
  DiscoveredHost? _selected;
  bool _scanning = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.autoScan) {
      if (_url.text.isNotEmpty) _probe();
      _scan();
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    final host = await HyprApiClient.probe(_url.text, timeout: const Duration(seconds: 3));
    if (!mounted) return;
    setState(() {
      _selected = host;
      if (host != null && _user.text.isEmpty) _user.text = host.username;
      _error = host == null ? 'Desktop unreachable' : null;
    });
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    final hosts = await HyprApiClient.scan(
      hint: _url.text.isEmpty ? null : HyprApiClient.normalizeBaseUrl(_url.text),
      knownUrls: widget.api.session.allKnownUrls,
      hostname: widget.api.session.hostname,
    );
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _hosts = hosts;
    });
    if (_selected == null && hosts.isNotEmpty) _select(hosts.first);
  }

  void _select(DiscoveredHost host) {
    setState(() {
      _selected = host;
      _url.text = host.baseUrl;
      if (_user.text.isEmpty) _user.text = host.username;
      _error = null;
    });
  }

  Future<void> _login() async {
    final host = _selected;
    if (host == null) return setState(() => _error = 'Select a reachable desktop first');
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return setState(() => _error = 'Enter username and password');
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final res = await widget.api.login(
        baseUrl: host.baseUrl,
        username: _user.text,
        password: _password.text,
        expectedFingerprint: host.fingerprint,
        extraUrls: host.allUrls,
      );
      if (!mounted) return;
      if (res['ok'] == true && widget.api.token.isNotEmpty) {
        widget.onAuthenticated();
      } else {
        setState(() => _error = (res['error'] ?? 'Sign-in failed').toString());
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Connection failed: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: HyprTheme.textMuted);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // ---- brand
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
                Text('Connect to your Linux desktop', textAlign: TextAlign.center, style: muted),
                const SizedBox(height: 24),

                // ---- discovery
                Section(
                  icon: Icons.wifi_find_rounded,
                  tint: HyprTheme.accentCyan,
                  title: 'Found on network',
                  subtitle: _scanning ? 'Scanning…' : '${_hosts.length} desktop${_hosts.length == 1 ? '' : 's'}',
                  actions: [
                    if (_scanning)
                      const Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else
                      SmallIconButton(Icons.refresh_rounded, tooltip: 'Scan again', color: HyprTheme.accent, onPressed: _scan),
                  ],
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (_hosts.isEmpty && !_scanning) Hint('No desktop found — enter the address below.'),
                    for (final h in _hosts) _hostTile(h),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _url,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        hintText: 'Address, e.g. 192.168.1.20',
                        prefixIcon: Icon(Icons.dns_rounded, size: 20, color: HyprTheme.textMuted),
                        suffixIcon: SmallIconButton(Icons.arrow_forward_rounded, tooltip: 'Check', onPressed: _probe),
                      ),
                      onSubmitted: (_) => _probe(),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),

                // ---- account
                Section(
                  icon: Icons.person_rounded,
                  title: 'Linux Account',
                  subtitle: 'Same credentials as your desktop login',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      controller: _user,
                      decoration: InputDecoration(hintText: 'Username', prefixIcon: Icon(Icons.person_outline_rounded, size: 20, color: HyprTheme.textMuted)),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _password,
                      obscureText: true,
                      decoration: InputDecoration(hintText: 'Password', prefixIcon: Icon(Icons.password_rounded, size: 20, color: HyprTheme.textMuted)),
                      onSubmitted: (_) => _login(),
                    ),
                  ]),
                ),

                if (_selected != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: HyprTheme.warning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: HyprTheme.warning.withValues(alpha: 0.35)),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.verified_user_outlined, size: 20, color: HyprTheme.warning),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Verify TLS Certificate', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                          const SizedBox(height: 2),
                          Text('Compare this fingerprint with HyprLink on your desktop.', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
                          const SizedBox(height: 6),
                          SelectableText(_selected!.fingerprint,
                              style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.4, color: HyprTheme.textSecondary)),
                        ]),
                      ),
                    ]),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: HyprTheme.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      Icon(Icons.error_outline_rounded, size: 20, color: HyprTheme.danger),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_error!, style: TextStyle(fontSize: 13, color: HyprTheme.textPrimary))),
                    ]),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _submitting ? null : _login,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  icon: _submitting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.login_rounded),
                  label: Text(_submitting ? 'Connecting…' : 'Sign in'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hostTile(DiscoveredHost h) {
    final selected = _selected?.baseUrl == h.baseUrl;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? HyprTheme.accent.withValues(alpha: 0.14) : HyprTheme.bgElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? HyprTheme.accent.withValues(alpha: 0.6) : Colors.transparent),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _select(h),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(Icons.computer_rounded, color: selected ? HyprTheme.accent : HyprTheme.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(h.hostname, style: TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                  Text('${h.ip} · ${h.latencyMs} ms', style: TextStyle(fontSize: 12, height: 1.3, color: HyprTheme.textMuted)),
                ]),
              ),
              Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 20, color: selected ? HyprTheme.accent : HyprTheme.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}
