import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/desktop_media.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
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

class _HomeScreenState extends State<HomeScreen> {
  late final AppState _state = AppState(widget.api, onSessionLost: _sessionLost);
  final _pcTab = GlobalKey<PcTabState>();
  StreamSubscription<String>? _messages;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _state.start();
    _messages = _state.messages.listen((m) {
      if (mounted) toast(context, m);
    });
    DesktopMediaNotification.start(
      baseUrl: widget.api.baseUrl,
      token: widget.api.token,
      pin: widget.api.session.certPin,
      host: widget.api.hostname,
    );
    Native.files.setMethodCallHandler((call) async {
      if (call.method == 'onSharedIntent' && call.arguments is Map) _onShare(Map<dynamic, dynamic>.from(call.arguments as Map));
    });
    Native.files.invokeMethod<dynamic>('consumeSharedIntent').then((initial) {
      if (initial is Map) WidgetsBinding.instance.addPostFrameCallback((_) => _onShare(initial));
    });
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final tabs = [
      ControlTab(state: _state),
      FilesTab(state: _state),
      PcTab(key: _pcTab, state: _state),
      AssistantTab(state: _state, onRunInShell: _runInShell),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: HyprTheme.bgBase,
          surfaceTintColor: Colors.transparent,
          title: Text(widget.api.hostname.isEmpty ? 'HyprLink' : widget.api.hostname,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
          actions: [
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert_rounded, color: HyprTheme.textSecondary),
              onSelected: (v) {
                if (v == 'refresh') _state.refresh();
                if (v == 'logout') _logout();
                if (v == 'logout_all') _logout(everywhere: true);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'refresh', child: Text('Aktualisieren')),
                PopupMenuItem(value: 'logout', child: Text('Abmelden')),
                PopupMenuItem(value: 'logout_all', child: Text('Alle Geräte abmelden')),
              ],
            ),
          ],
        ),
        body: IndexedStack(index: _tab, children: tabs),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.touch_app_outlined), selectedIcon: Icon(Icons.touch_app_rounded), label: 'Steuerung'),
            NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Dateien'),
            NavigationDestination(icon: Icon(Icons.computer_outlined), selectedIcon: Icon(Icons.computer_rounded), label: 'PC'),
            NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Assistent'),
          ],
        ),
      ),
    );
  }
}
