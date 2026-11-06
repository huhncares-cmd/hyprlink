import 'package:flutter/material.dart';

import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';

class LoginScreen extends StatefulWidget {
  final HyprApiClient apiClient;
  final VoidCallback onAuthenticated;

  const LoginScreen({
    super.key,
    required this.apiClient,
    required this.onAuthenticated,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _userController;
  final TextEditingController _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _checkingHealth = false;
  bool _scanningLan = false;
  bool _submitting = false;
  HyprHealthInfo? _health;
  List<DiscoveredHost> _discoveredHosts = const [];
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.apiClient.baseUrl);
    _userController = TextEditingController(text: widget.apiClient.username);
    _probeServer();
    _scanNetwork();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _probeServer() async {
    if (_checkingHealth) return;
    setState(() {
      _checkingHealth = true;
    });
    final info = await widget.apiClient.checkHealth(_urlController.text);
    if (!mounted) return;
    setState(() {
      _checkingHealth = false;
      _health = info;
      if (info.ok && info.username.isNotEmpty) {
        if (_userController.text.trim().isEmpty) {
          _userController.text = info.username;
        }
      }
    });
  }

  Future<void> _scanNetwork() async {
    if (_scanningLan) return;
    setState(() {
      _scanningLan = true;
    });
    try {
      final hosts = await widget.apiClient.scanLocalNetwork();
      if (!mounted) return;
      setState(() {
        _scanningLan = false;
        _discoveredHosts = hosts;
      });
      if (hosts.isNotEmpty) {
        // If current URL is unreachable, auto-select the fastest discovered host
        if (_health?.ok != true) {
          _selectDiscoveredHost(hosts.first);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _scanningLan = false;
      });
    }
  }

  void _selectDiscoveredHost(DiscoveredHost host) {
    setState(() {
      _urlController.text = host.baseUrl;
      if (host.username.isNotEmpty) {
        _userController.text = host.username;
      }
      _errorMsg = null;
    });
    _probeServer();
  }

  Future<void> _handleLogin() async {
    if (_submitting) return;
    final serverUrl = _urlController.text.trim();
    final user = _userController.text.trim();
    final pw = _passwordController.text;

    if (user.isEmpty || pw.isEmpty) {
      setState(() {
        _errorMsg = 'Please enter your Linux username and account password.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMsg = null;
    });

    try {
      final res = await widget.apiClient.loginWithPam(
        serverUrl: serverUrl,
        linuxUsername: user,
        linuxPassword: pw,
      );

      if (!mounted) return;

      if (res['ok'] == true && widget.apiClient.token.isNotEmpty) {
        setState(() {
          _submitting = false;
        });
        widget.onAuthenticated();
      } else {
        setState(() {
          _submitting = false;
          _errorMsg = (res['error'] ??
                  'Authentication failed. Check host address and Linux password.')
              .toString();
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = 'Connection error: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final healthOk = _health?.ok == true;

    return Scaffold(
      backgroundColor: HyprTheme.bgBase,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: HyprTheme.accentSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: HyprTheme.accent.withValues(alpha: 0.65),
                            width: 1.2,
                          ),
                        ),
                        child: Icon(
                          Icons.devices_rounded,
                          color: HyprTheme.accent,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'HyprLink',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: HyprTheme.textPrimary,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Hyprland Desktop Bridge · Input, Files & Shell',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: HyprTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Reachability Status Bar
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: healthOk
                          ? HyprTheme.success.withValues(alpha: 0.10)
                          : HyprTheme.bgSurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: healthOk
                            ? HyprTheme.success.withValues(alpha: 0.55)
                            : HyprTheme.borderSubtle,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _checkingHealth
                                ? HyprTheme.warning
                                : (healthOk
                                    ? HyprTheme.success
                                    : HyprTheme.danger),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _checkingHealth
                                ? 'Checking desktop bridge...'
                                : (healthOk
                                    ? 'Online · ${_health!.hostname} (${_health!.username})'
                                    : (_health?.error ??
                                        'Host offline — scan LAN below or check IP')),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: healthOk
                                  ? HyprTheme.success
                                  : HyprTheme.textSecondary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _checkingHealth ? null : _probeServer,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          color: HyprTheme.accent,
                          tooltip: 'Ping Host',
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Automatic LAN Device Scanner Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: HyprTheme.bgSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: HyprTheme.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.radar_rounded,
                              size: 17,
                              color: HyprTheme.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Discovered Desktops on LAN',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HyprTheme.textPrimary,
                                ),
                              ),
                            ),
                            SizedBox(
                              height: 30,
                              child: OutlinedButton.icon(
                                onPressed: _scanningLan ? null : _scanNetwork,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: HyprTheme.accent,
                                  side: BorderSide(color: HyprTheme.borderFocus),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                ),
                                icon: _scanningLan
                                    ? SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: HyprTheme.accent,
                                        ),
                                      )
                                    : const Icon(Icons.wifi_find_rounded, size: 14),
                                label: Text(
                                  _scanningLan ? 'Scanning...' : 'Scan LAN',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_scanningLan && _discoveredHosts.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Text(
                              'Scanning local /24 subnet for HyprLink bridges on port 8765...',
                              style: TextStyle(
                                fontSize: 12,
                                color: HyprTheme.textMuted,
                              ),
                            ),
                          )
                        else if (_discoveredHosts.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'No hosts auto-discovered yet. Tap "Scan LAN" or enter the IP below.',
                              style: TextStyle(
                                fontSize: 12,
                                color: HyprTheme.textMuted,
                              ),
                            ),
                          )
                        else
                          Column(
                            children: [
                              for (final host in _discoveredHosts)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: _buildDiscoveredHostTile(host),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Host Address & Linux PAM Login Card
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: HyprTheme.bgSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: HyprTheme.borderFocus),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Host & Linux Account Sign-In',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: HyprTheme.accent,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _urlController,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            color: HyprTheme.textPrimary,
                          ),
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            labelText: 'Desktop Address (IP:Port)',
                            hintText: HyprTheme.defaultServerUrl,
                            prefixIcon: Icon(
                              Icons.lan_outlined,
                              size: 18,
                              color: HyprTheme.accent,
                            ),
                            suffixIcon: TextButton(
                              onPressed: _probeServer,
                              child: Text(
                                'Ping',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: HyprTheme.accent,
                                ),
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _probeServer(),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _userController,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: HyprTheme.textPrimary,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Linux Username',
                            hintText: 'huhncares',
                            prefixIcon: Icon(
                              Icons.person_outline_rounded,
                              size: 19,
                              color: HyprTheme.accent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: HyprTheme.textPrimary,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Linux Password (PAM)',
                            hintText: 'Your Arch Linux account password',
                            prefixIcon: Icon(
                              Icons.lock_outline_rounded,
                              size: 19,
                              color: HyprTheme.accent,
                            ),
                            suffixIcon: IconButton(
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 18,
                                color: HyprTheme.textMuted,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _handleLogin(),
                        ),
                        if (_errorMsg != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: HyprTheme.danger.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: HyprTheme.danger.withValues(alpha: 0.55),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.error_outline_rounded,
                                  size: 17,
                                  color: HyprTheme.danger,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMsg!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: HyprTheme.danger,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _submitting ? null : _handleLogin,
                          style: FilledButton.styleFrom(
                            backgroundColor: HyprTheme.accent,
                            foregroundColor: HyprTheme.bgBase,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: _submitting
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: HyprTheme.bgBase,
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 19),
                          label: Text(
                            _submitting ? 'Connecting...' : 'Sign In to Desktop',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDiscoveredHostTile(DiscoveredHost host) {
    final isSelected =
        HyprApiClient.normalizeBaseUrl(_urlController.text) == host.baseUrl;
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: () => _selectDiscoveredHost(host),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? HyprTheme.accentSoft : HyprTheme.bgElevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: isSelected ? HyprTheme.accent : HyprTheme.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.computer_rounded,
              size: 19,
              color: isSelected ? HyprTheme.accent : HyprTheme.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${host.hostname} (${host.ip}:${host.port})',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: HyprTheme.textPrimary,
                    ),
                  ),
                  Text(
                    'User: ${host.username} · ${host.latencyMs} ms',
                    style: TextStyle(
                      fontSize: 11,
                      color: HyprTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: HyprTheme.accent,
              ),
          ],
        ),
      ),
    );
  }
}
