import 'package:flutter/material.dart';

import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';

/// Finds the desktop on the LAN and signs in with the Linux account. The TLS certificate
/// fingerprint shown here gets pinned; compare it with the one in the desktop's power menu.
class LoginScreen extends StatefulWidget {
  final HyprApiClient api;
  final VoidCallback onAuthenticated;

  const LoginScreen({super.key, required this.api, required this.onAuthenticated});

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
    if (_url.text.isNotEmpty) _probe();
    _scan();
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
      _error = host == null ? 'Desktop nicht erreichbar' : null;
    });
  }

  Future<void> _scan() async {
    setState(() => _scanning = true);
    final hosts = await HyprApiClient.scan(hint: _url.text.isEmpty ? null : HyprApiClient.normalizeBaseUrl(_url.text));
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
    if (host == null) return setState(() => _error = 'Erst einen erreichbaren Desktop wählen');
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return setState(() => _error = 'Benutzer und Passwort eingeben');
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
      );
      if (!mounted) return;
      if (res['ok'] == true && widget.api.token.isNotEmpty) {
        widget.onAuthenticated();
      } else {
        setState(() => _error = (res['error'] ?? 'Anmeldung fehlgeschlagen').toString());
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Verbindung fehlgeschlagen: $e');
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
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('HyprLink', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                const SizedBox(height: 4),
                Text('Mit deinem Desktop verbinden', style: muted),
                const SizedBox(height: 28),
                Row(children: [
                  Expanded(child: Text('Gefunden', style: TextStyle(fontWeight: FontWeight.w600, color: HyprTheme.textSecondary))),
                  if (_scanning)
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    TextButton(onPressed: _scan, child: const Text('Erneut suchen')),
                ]),
                if (_hosts.isEmpty && !_scanning) Text('Kein Desktop im Netzwerk gefunden – Adresse unten eingeben.', style: muted),
                for (final h in _hosts)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    selected: _selected?.baseUrl == h.baseUrl,
                    selectedTileColor: HyprTheme.bgSurface,
                    leading: const Icon(Icons.computer_rounded),
                    title: Text(h.hostname),
                    subtitle: Text('${h.ip} · ${h.latencyMs} ms', style: muted),
                    onTap: () => _select(h),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(hintText: 'Adresse, z. B. 192.168.1.20'),
                  onSubmitted: (_) => _probe(),
                  onEditingComplete: _probe,
                ),
                const SizedBox(height: 8),
                TextField(controller: _user, decoration: const InputDecoration(hintText: 'Linux-Benutzer')),
                const SizedBox(height: 8),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(hintText: 'Linux-Passwort'),
                  onSubmitted: (_) => _login(),
                ),
                if (_selected != null) ...[
                  const SizedBox(height: 12),
                  Text('Zertifikat (SHA-256) – mit dem Power-Menü am Desktop vergleichen:', style: muted),
                  const SizedBox(height: 4),
                  SelectableText(_selected!.fingerprint,
                      style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: HyprTheme.textSecondary)),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: HyprTheme.danger)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _submitting ? null : _login,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  child: Text(_submitting ? 'Verbinde…' : 'Anmelden'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
