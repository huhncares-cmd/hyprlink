import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/desktop_media.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import '../widgets/media_player.dart';
import '../widgets/ui.dart';
import 'tabs/assistant_tab.dart';
import 'tabs/control_tab.dart';
import 'tabs/files_tab.dart';
import 'tabs/pc_tab.dart';

class HomeScreen extends StatefulWidget {
  final HyprApiClient api;
  final VoidCallback onLogout;

  const HomeScreen({super.key, required this.api, required this.onLogout});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final AppState _state = AppState(
    widget.api,
    onSessionLost: _sessionLost,
    onEndpointChanged: _syncMediaService,
  );
  final _pcTab = GlobalKey<PcTabState>();
  StreamSubscription<String>? _messages;
  int _tab = 0;
  bool _wasBackgrounded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state.start();
    _messages = _state.messages.listen((m) {
      if (mounted) toast(context, m);
    });
    _syncMediaService(widget.api.baseUrl, widget.api.session.allKnownUrls);
    Native.files.setMethodCallHandler((call) async {
      if (call.method == 'onSharedIntent' && call.arguments is Map) {
        _onShare(Map<dynamic, dynamic>.from(call.arguments as Map));
      } else if (call.method == 'onPhoneClipboardChanged' && call.arguments is String) {
        _state.onPhoneClipboardChanged(call.arguments as String);
      } else if (call.method == 'onPhoneClipboardMedia' && call.arguments is Map) {
        _state.onPhoneClipboardMedia(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    Native.files.invokeMethod<dynamic>('consumeSharedIntent').then((initial) {
      if (initial is Map) WidgetsBinding.instance.addPostFrameCallback((_) => _onShare(initial));
    });
    // Tapping the media notification lands on the player.
    DesktopMediaNotification.listenForOpen(_openPlayer).then((coldStart) {
      if (coldStart) WidgetsBinding.instance.addPostFrameCallback((_) => _openPlayer());
    });
  }

  void _syncMediaService(String baseUrl, List<String> knownUrls) {
    DesktopMediaNotification.start(
      baseUrl: baseUrl,
      token: widget.api.token,
      pin: widget.api.session.certPin,
      host: widget.api.hostname,
      knownUrls: knownUrls,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      _state.onAppResumed();
    }
  }

  void _openPlayer() {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    MediaPlayerSheet.show(context, _state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messages?.cancel();
    _state.dispose();
    super.dispose();
  }

  void _sessionLost() {
    if (!mounted) return;
    DesktopMediaNotification.stop(forgetToken: true);
    widget.api.logout();
    widget.onLogout();
  }

  Future<void> _logout({bool everywhere = false}) async {
    await DesktopMediaNotification.stop(forgetToken: true);
    await widget.api.logout(everywhere: everywhere);
    widget.onLogout();
  }

  void _runInShell(String command) {
    setState(() => _tab = 2);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pcTab.currentState?.run(command));
  }

  /// Android share sheet -> send text/URL/file to the desktop.
  void _onShare(Map<dynamic, dynamic> payload) {
    final text = (payload['text'] ?? '').toString().trim();
    final subject = (payload['subject'] ?? '').toString().trim();
    final filename = payload['filename']?.toString();
    final raw = payload['bytes'];
    final bytes = raw is Uint8List ? raw : (raw is List ? Uint8List.fromList(raw.cast<int>()) : null);
    if (text.isEmpty && bytes == null) return;
    var open = RegExp(r'https?://\S+').hasMatch(text);
    var sending = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(ctx).bottom + 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('An ${widget.api.hostname} senden', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
            const SizedBox(height: 10),
            if (text.isNotEmpty) Text(text, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: HyprTheme.textSecondary)),
            if (bytes != null) Text('${filename ?? 'Datei'} · ${formatBytes(bytes.length)}', style: TextStyle(color: HyprTheme.textSecondary)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Am PC öffnen'),
              value: open,
              onChanged: (v) => setSheet(() => open = v),
            ),
            FilledButton(
              onPressed: sending
                  ? null
                  : () async {
                      setSheet(() => sending = true);
                      final res = await widget.api.shareToDesktop(text: text, subject: subject, filename: filename, bytes: bytes, open: open);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) toast(context, res['ok'] == true ? 'An den PC gesendet' : 'Senden fehlgeschlagen');
                    },
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: Text(sending ? 'Sende…' : 'Senden'),
            ),
          ]),
        ),
      ),
    );
  }

  /// Lets the user switch between Wi-Fi / LAN / VPN endpoints without signing out.
  void _showConnectionSheet() {
    final addrCtrl = TextEditingController();
    var scanning = true;
    var switching = false;
    String? error;
    var foundHosts = <DiscoveredHost>[];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        var started = false;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            Future<void> runScan() async {
              setSheet(() {
                scanning = true;
                error = null;
              });
              final list = await HyprApiClient.scan(
                hint: widget.api.baseUrl,
                knownUrls: widget.api.session.allKnownUrls,
                hostname: widget.api.hostname,
              );
              if (!ctx.mounted) return;
              setSheet(() {
                scanning = false;
                foundHosts = list;
              });
            }

            if (!started) {
              started = true;
              Future.microtask(runScan);
            }

            Future<void> connectTo(String url) async {
              if (switching || url.trim().isEmpty) return;
              setSheet(() {
                switching = true;
                error = null;
              });
              final err = await _state.switchEndpoint(url);
              if (!ctx.mounted) return;
              if (err == null) {
                Navigator.pop(ctx);
              } else {
                setSheet(() {
                  switching = false;
                  error = err;
                });
              }
            }

            final known = widget.api.session.allKnownUrls;
            final pin = widget.api.session.certPin;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.viewInsetsOf(ctx).bottom + 20),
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
                            Text('Netzwerk & Verbindung',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                            Text(
                              'Bleib angemeldet – wechsle einfach auf die neue IP im aktuellen WLAN.',
                              style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                            ),
                          ]),
                        ),
                        if (scanning)
                          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        else
                          SmallIconButton(Icons.refresh_rounded, tooltip: 'Neu suchen', color: HyprTheme.accent, onPressed: runScan),
                      ]),
                      const SizedBox(height: 14),
                      if (foundHosts.isNotEmpty) ...[
                        Text('Im aktuellen Netzwerk gefunden',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
                        const SizedBox(height: 6),
                        for (final h in foundHosts)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: h.baseUrl == widget.api.baseUrl && _state.isOnline
                                  ? HyprTheme.accent.withValues(alpha: 0.14)
                                  : HyprTheme.bgElevated,
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: switching ? null : () => connectTo(h.baseUrl),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(children: [
                                    Icon(
                                      h.fingerprint == pin ? Icons.verified_rounded : Icons.computer_rounded,
                                      color: h.fingerprint == pin ? HyprTheme.success : HyprTheme.textMuted,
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
                                          '${h.ip} · ${h.latencyMs} ms${h.fingerprint == pin ? ' · Dein Desktop' : ' · Anderer Desktop'}',
                                          style: TextStyle(fontSize: 11.5, color: HyprTheme.textMuted),
                                        ),
                                      ]),
                                    ),
                                    Icon(Icons.arrow_forward_ios_rounded, size: 14, color: HyprTheme.textMuted),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                      ] else if (!scanning) ...[
                        Hint('Kein Desktop per Scan gefunden. Wähle eine bekannte Adresse oder gib die aktuelle IP ein.'),
                        const SizedBox(height: 10),
                      ],
                      if (known.isNotEmpty) ...[
                        Text('Bekannte Adressen',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final u in known)
                              ActionChip(
                                avatar: Icon(
                                  u == widget.api.baseUrl ? Icons.radio_button_checked_rounded : Icons.lan_outlined,
                                  size: 16,
                                  color: u == widget.api.baseUrl ? HyprTheme.accent : HyprTheme.textMuted,
                                ),
                                label: Text(Uri.tryParse(u)?.host ?? u, style: const TextStyle(fontSize: 12)),
                                onPressed: switching ? null : () => connectTo(u),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        controller: addrCtrl,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          hintText: 'Manuelle IP, z. B. 141.57.63.42',
                          prefixIcon: Icon(Icons.dns_rounded, size: 20, color: HyprTheme.textMuted),
                          suffixIcon: switching
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                                )
                              : SmallIconButton(
                                  Icons.arrow_forward_rounded,
                                  tooltip: 'Verbinden',
                                  color: HyprTheme.accent,
                                  onPressed: () => connectTo(addrCtrl.text),
                                ),
                        ),
                        onSubmitted: connectTo,
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: HyprTheme.danger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(error!, style: TextStyle(fontSize: 12.5, color: HyprTheme.textPrimary)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(addrCtrl.dispose);
  }

  Widget _buildConnectionBanner() {
    if (_state.isOnline || _state.connection == ConnectionStatus.connecting) {
      return const SizedBox.shrink();
    }
    final searching = _state.connection == ConnectionStatus.reconnecting;
    final tint = searching ? HyprTheme.warning : HyprTheme.danger;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        border: Border(bottom: BorderSide(color: tint.withValues(alpha: 0.35))),
      ),
      child: Row(children: [
        if (searching)
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: tint))
        else
          Icon(Icons.wifi_off_rounded, size: 18, color: tint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            searching
                ? (_state.connectionDetail.isNotEmpty ? _state.connectionDetail : 'Suche Desktop im Netzwerk…')
                : '${widget.api.hostname.isEmpty ? 'Desktop' : widget.api.hostname} nicht erreichbar – anderes WLAN?',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: HyprTheme.textPrimary),
          ),
        ),
        if (!searching)
          TextButton(
            onPressed: () => _state.reconnect(deepScan: true, userInitiated: true),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: const Text('Suchen', style: TextStyle(fontSize: 12)),
          ),
        TextButton(
          onPressed: _showConnectionSheet,
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: const Text('Netzwerk', style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final showAi = _state.aiEnabled;
        final tabs = <Widget>[
          ControlTab(state: _state),
          FilesTab(state: _state),
          PcTab(key: _pcTab, state: _state),
          if (showAi) AssistantTab(state: _state, onRunInShell: _runInShell),
        ];
        final navItems = <(IconData, IconData, String)>[
          (Icons.touch_app_outlined, Icons.touch_app_rounded, 'Steuerung'),
          (Icons.folder_outlined, Icons.folder_rounded, 'Dateien'),
          (Icons.terminal_outlined, Icons.terminal_rounded, 'PC'),
          if (showAi) (Icons.auto_awesome_outlined, Icons.auto_awesome_rounded, 'Assistent'),
        ];
        final activeTab = _tab.clamp(0, tabs.length - 1);
        final dotColor = _state.isOnline
            ? HyprTheme.success
            : (_state.isReconnecting ? HyprTheme.warning : HyprTheme.danger);
        final statusLabel = _state.isOnline
            ? 'Verbunden · ${_state.currentHostIp}'
            : (_state.isReconnecting
                ? (_state.connectionDetail.isNotEmpty ? _state.connectionDetail : 'Verbinde…')
                : 'Nicht verbunden · Tippen');

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Scaffold(
            appBar: AppBar(
              backgroundColor: HyprTheme.bgBase,
              surfaceTintColor: Colors.transparent,
              titleSpacing: 16,
              title: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _showConnectionSheet,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconBadge(Icons.laptop_chromebook_rounded, size: 36),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(widget.api.hostname.isEmpty ? 'HyprLink' : widget.api.hostname,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 7, height: 7, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              statusLabel,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                color: _state.isOffline ? HyprTheme.danger : HyprTheme.textMuted,
                              ),
                            ),
                          ),
                        ]),
                      ]),
                    ),
                  ]),
                ),
              ),
              actions: [
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: HyprTheme.textSecondary),
                  onSelected: (v) {
                    if (v == 'refresh') _state.refresh();
                    if (v == 'network') _showConnectionSheet();
                    if (v == 'player') _openPlayer();
                    if (v == 'logout') _logout();
                    if (v == 'logout_all') _logout(everywhere: true);
                  },
                  itemBuilder: (_) => [
                    _menuItem('refresh', Icons.refresh_rounded, 'Aktualisieren'),
                    _menuItem('network', Icons.wifi_find_rounded, 'Netzwerk / Adresse'),
                    _menuItem('player', Icons.music_note_rounded, 'Wiedergabe'),
                    const PopupMenuDivider(),
                    _menuItem('logout', Icons.logout_rounded, 'Abmelden'),
                    _menuItem('logout_all', Icons.devices_other_rounded, 'Alle Geräte abmelden', danger: true),
                  ],
                ),
                const SizedBox(width: 4),
              ],
            ),
            body: Column(children: [
              _buildConnectionBanner(),
              Expanded(child: IndexedStack(index: activeTab, children: tabs)),
            ]),
            bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
              NowPlayingBar(state: _state),
              HyprNavBar(
                selected: activeTab,
                onSelected: (i) => setState(() => _tab = i),
                items: navItems,
              ),
            ]),
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
        value: value,
        child: Row(children: [
          Icon(icon, size: 20, color: danger ? HyprTheme.danger : HyprTheme.textSecondary),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(color: danger ? HyprTheme.danger : HyprTheme.textPrimary)),
        ]),
      );
}
