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
    // Tapping the media notification lands on the player.
    DesktopMediaNotification.listenForOpen(_openPlayer).then((coldStart) {
      if (coldStart) WidgetsBinding.instance.addPostFrameCallback((_) => _openPlayer());
    });
  }

  void _openPlayer() {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    MediaPlayerSheet.show(context, _state);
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
          titleSpacing: 16,
          title: Row(children: [
            IconBadge(Icons.laptop_chromebook_rounded, size: 36),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.api.hostname.isEmpty ? 'HyprLink' : widget.api.hostname,
                  style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: HyprTheme.success, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text('Verbunden · HyprLink', style: TextStyle(fontSize: 12, height: 1.2, color: HyprTheme.textMuted)),
              ]),
            ]),
          ]),
          actions: [
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert_rounded, color: HyprTheme.textSecondary),
              onSelected: (v) {
                if (v == 'refresh') _state.refresh();
                if (v == 'player') _openPlayer();
                if (v == 'logout') _logout();
                if (v == 'logout_all') _logout(everywhere: true);
              },
              itemBuilder: (_) => [
                _menuItem('refresh', Icons.refresh_rounded, 'Aktualisieren'),
                _menuItem('player', Icons.music_note_rounded, 'Wiedergabe'),
                const PopupMenuDivider(),
                _menuItem('logout', Icons.logout_rounded, 'Abmelden'),
                _menuItem('logout_all', Icons.devices_other_rounded, 'Alle Geräte abmelden', danger: true),
              ],
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: IndexedStack(index: _tab, children: tabs),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          NowPlayingBar(state: _state),
          HyprNavBar(
            selected: _tab,
            onSelected: (i) => setState(() => _tab = i),
            items: const [
              (Icons.touch_app_outlined, Icons.touch_app_rounded, 'Steuerung'),
              (Icons.folder_outlined, Icons.folder_rounded, 'Dateien'),
              (Icons.terminal_outlined, Icons.terminal_rounded, 'PC'),
              (Icons.auto_awesome_outlined, Icons.auto_awesome_rounded, 'Assistent'),
            ],
          ),
        ]),
      ),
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
