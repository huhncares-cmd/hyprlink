import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/terminal_panel.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';
import '../live_screen.dart';

/// Terminal, quick actions, live view, windows/processes and system info.
class PcTab extends StatefulWidget {
  final AppState state;
  const PcTab({super.key, required this.state});

  @override
  State<PcTab> createState() => PcTabState();
}

class PcTabState extends State<PcTab> {
  Uint8List? _shot;
  bool _live = false;
  Timer? _liveTimer;
  Map<String, dynamic> _system = const {};
  List<Map<String, dynamic>> _windows = const [];
  List<Map<String, dynamic>> _procs = const [];
  bool _notifPerm = false;
  bool _notifEnabled = true;

  AppState get s => widget.state;

  bool _vaultWasOpen = false;

  @override
  void initState() {
    super.initState();
    refresh();
    _loadNotifStatus();
    s.addListener(_onState);
  }

  Future<void> _loadNotifStatus() async {
    final st = await Native.notificationMirrorStatus();
    if (mounted) {
      setState(() {
        _notifPerm = st.permission;
        _notifEnabled = st.enabled;
      });
    }
  }

  void _onState() {
    if (s.vaultOpen && !_vaultWasOpen) refresh();
    if (!s.vaultOpen && _live) _toggleLive(false);
    if (s.vaultOpen != _vaultWasOpen && mounted) setState(() {}); // live view is vault-gated
    _vaultWasOpen = s.vaultOpen;
  }

  @override
  void dispose() {
    s.removeListener(_onState);
    _liveTimer?.cancel();
    super.dispose();
  }

  List<Map<String, dynamic>> _list(dynamic raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  Future<void> refresh() async {
    unawaited(_loadNotifStatus());
    try {
      final sys = await s.api.fetchSystem();
      if (!mounted) return;
      setState(() {
        _system = sys;
        _windows = _list(sys['windows']);
        _procs = _list(sys['processes']);
      });
      if (s.vaultOpen) {
        final st = await s.api.shellState();
        if (st['unlocked'] == true) {
          s.terminal.connect();
        } else {
          s.setVault(false);
        }
      }
    } catch (_) {}
  }

  /// Types a command into the terminal (used by the assistant's "run in shell").
  Future<void> run(String command) async {
    final c = command.trim();
    if (c.isEmpty) return;
    if (!s.vaultOpen) return toast(context, 'Erst entsperren');
    await s.terminal.runCommand(c);
  }

  Future<void> _capture() async {
    final bytes = await s.api.screenshot();
    if (mounted && bytes != null) setState(() => _shot = bytes);
  }

  void _toggleLive(bool on) {
    setState(() => _live = on);
    _liveTimer?.cancel();
    if (on) {
      _capture();
      _liveTimer = Timer.periodic(const Duration(seconds: 2), (_) => _capture());
    }
  }

  Future<void> _openFullscreen() async {
    final wasLive = _live;
    if (wasLive) _toggleLive(false);
    final monitors = _list(_system['monitors']).map((m) => (m['name'] ?? '').toString()).where((n) => n.isNotEmpty).toList();
    await LiveScreen.open(context, s, monitors: monitors);
    if (mounted && wasLive) _toggleLive(true);
  }

  Future<void> _clickAt(Offset pos, Size size, String button) async {
    HapticFeedback.lightImpact();
    await s.api.sendMouse(normX: pos.dx / size.width, normY: pos.dy / size.height, button: button);
    Future.delayed(const Duration(milliseconds: 300), _capture);
  }

  Future<void> _windowAction(String action, {String? address, int? workspace, int? pid}) async {
    final res = await s.api.windowAction(action, address: address, workspace: workspace, pid: pid);
    if (!mounted) return;
    if (res['ok'] != true) return toast(context, (res['error'] ?? 'Fehlgeschlagen').toString());
    setState(() {
      _windows = _list(res['windows']);
      _procs = _list(res['processes']);
    });
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => VaultGate(
              state: s,
              purpose: 'Shell und Prozessverwaltung brauchen eine zweite Freigabe.',
              child: _shell(),
            ),
          ),
          const SizedBox(height: 12),
          Section(
            icon: Icons.bolt_rounded,
            tint: HyprTheme.warning,
            title: 'Schnellaktionen',
            child: ActionGrid(tiles: [
              for (final a in const [
                ('Leiser', 'volume_down', Icons.volume_down_rounded),
                ('Stumm', 'volume_mute', Icons.volume_off_rounded),
                ('Lauter', 'volume_up', Icons.volume_up_rounded),
                ('Play/Pause', 'media_play_pause', Icons.play_arrow_rounded),
                ('Weiter', 'media_next', Icons.skip_next_rounded),
                ('Sperren', 'lock_screen', Icons.lock_rounded),
                ('Monitore', 'monitors_on', Icons.monitor_rounded),
                ('Theme', 'toggle_theme', Icons.contrast_rounded),
                ('Shell neu', 'reload_bar', Icons.restart_alt_rounded),
                ('KI-Leiste', 'toggle_ai', Icons.auto_awesome_rounded),
                ('Kalender', 'toggle_calendar', Icons.calendar_month_rounded),
                ('Vollbild', 'fullscreen', Icons.fullscreen_rounded),
              ])
                ActionTile(
                  icon: a.$3,
                  label: a.$1,
                  tint: a.$2 == 'lock_screen' ? HyprTheme.danger : null,
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    final res = await s.api.desktopAction(a.$2);
                    if (context.mounted && res['ok'] != true) toast(context, 'Fehlgeschlagen');
                  },
                ),
            ]),
          ),
          const SizedBox(height: 12),
          _phoneToDesktopSection(),
          const SizedBox(height: 12),
          _liveView(),
          const SizedBox(height: 12),
          _windowsSection(),
          const SizedBox(height: 12),
          if (_system.isNotEmpty)
            Section(
              icon: Icons.memory_rounded,
              tint: HyprTheme.success,
              title: _system['hostname']?.toString() ?? 'System',
              subtitle: 'Systemstatus',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final row in [
                  ('Kernel', _system['kernel']),
                  ('Laufzeit', _system['uptime']),
                  ('Speicher', _system['memory']),
                  ('Festplatte /', _system['disk_root']),
                ])
                  if (row.$2 != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        SizedBox(width: 100, child: Text(row.$1, style: TextStyle(fontSize: 13, color: HyprTheme.textMuted))),
                        Expanded(child: Text(row.$2.toString(), style: TextStyle(fontSize: 13, color: HyprTheme.textPrimary))),
                      ]),
                    ),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _phoneToDesktopSection() {
    return Section(
      icon: Icons.phonelink_ring_rounded,
      tint: HyprTheme.accentCyan,
      title: 'Handy → PC',
      subtitle: 'Benachrichtigungen, 2FA-Codes & Handy-Bildschirm',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_notifPerm)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OutlinedButton.icon(
              onPressed: () async {
                await Native.openNotificationSettings();
                Future.delayed(const Duration(seconds: 2), _loadNotifStatus);
              },
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: const Text('Benachrichtigungszugriff erlauben'),
            ),
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('Benachrichtigungen & 2FA-Codes an PC', style: TextStyle(fontSize: 13.5, color: HyprTheme.textPrimary)),
            subtitle: Text('Klick am PC öffnet die App via scrcpy', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
            value: _notifEnabled,
            onChanged: (v) async {
              setState(() => _notifEnabled = v);
              await Native.setNotificationMirror(v);
            },
          ),
        FilledButton.tonalIcon(
          onPressed: () async {
            HapticFeedback.selectionClick();
            final res = await s.api.launchPhoneScrcpy();
            if (!mounted) return;
            toast(context, (res['action_message'] ?? res['error'] ?? 'Handy-Bildschirm gestartet').toString());
          },
          icon: const Icon(Icons.screen_share_rounded, size: 18),
          label: const Text('Handy-Bildschirm am PC öffnen (scrcpy)'),
        ),
      ]),
    );
  }

  Widget _shell() {
    final t = s.terminal;
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) => Section(
        icon: Icons.terminal_rounded,
        title: 'Terminal',
        actions: [
          SmallIconButton(Icons.restart_alt_rounded, tooltip: 'Neu starten', onPressed: t.restart),
          SmallIconButton(Icons.open_in_full_rounded, tooltip: 'Vollbild', color: HyprTheme.accent, onPressed: () => TerminalScreen.open(context, s)),
          SmallIconButton(Icons.lock_outline_rounded, tooltip: 'Sperren', onPressed: () async {
            await s.api.lockVault();
            s.setVault(false);
          }),
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.only(bottom: 8), child: TerminalStatus(term: t)),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(height: 360, child: HyprTerminalView(state: s)),
          ),
          const SizedBox(height: 6),
          TerminalKeyBar(term: t),
        ]),
      ),
    );
  }


  Widget _liveView() {
    if (!s.vaultOpen) {
      return Section(
        icon: Icons.monitor_rounded,
        tint: HyprTheme.accentCyan,
        title: 'Bildschirm',
        subtitle: 'Gesperrt – oben entsperren',
        child: Row(children: [
          Icon(Icons.lock_outline_rounded, size: 18, color: HyprTheme.textMuted),
          const SizedBox(width: 10),
          Expanded(child: Text('Die Live-Ansicht zeigt deinen Desktop und ist deshalb hinter der zweiten Freigabe.',
              style: TextStyle(fontSize: 13, color: HyprTheme.textMuted))),
        ]),
      );
    }
    return Section(
      icon: Icons.monitor_rounded,
      tint: HyprTheme.accentCyan,
      title: 'Bildschirm',
      actions: [
        OptionChip(label: 'Live', icon: Icons.videocam_outlined, selected: _live, onChanged: _toggleLive),
        SmallIconButton(Icons.refresh_rounded, onPressed: _capture),
        SmallIconButton(Icons.fullscreen_rounded, tooltip: 'Vollbild', onPressed: _openFullscreen),
      ],
      child: _shot == null
          ? const Hint('Tippen = Linksklick, Halten = Rechtsklick auf dem Desktop. Vollbild zeigt den aktiven Monitor live.')
          : LayoutBuilder(
              builder: (context, box) => GestureDetector(
                onTapUp: (d) => _clickAt(d.localPosition, context.size ?? box.biggest, 'left'),
                onLongPressStart: (d) => _clickAt(d.localPosition, context.size ?? box.biggest, 'right'),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(_shot!, fit: BoxFit.contain, width: double.infinity, gaplessPlayback: true),
                ),
              ),
            ),
    );
  }

  Widget _windowsSection() {
    return Section(
      icon: Icons.web_asset_rounded,
      tint: HyprTheme.accent,
      title: 'Fenster',
      subtitle: '${_windows.length} offen',
      actions: [SmallIconButton(Icons.refresh_rounded, onPressed: refresh)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_windows.isEmpty) const Hint('Keine offenen Fenster'),
          for (final w in _windows)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: HyprTheme.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                child: Text('${w['workspace']}', style: TextStyle(fontSize: 13, height: 1.0, fontWeight: FontWeight.w700, color: HyprTheme.accent)),
              ),
              minLeadingWidth: 28,
              title: Text((w['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text((w['class'] ?? '').toString(), style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              onTap: () => _windowAction('focus', address: w['address'].toString()),
              trailing: PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: HyprTheme.textMuted),
                onSelected: (v) => v == 'close'
                    ? _windowAction('close', address: w['address'].toString())
                    : _windowAction('move_workspace', address: w['address'].toString(), workspace: int.parse(v)),
                itemBuilder: (_) => [
                  for (var ws = 1; ws <= 9; ws++) PopupMenuItem(value: '$ws', child: Text('Auf Workspace $ws')),
                  const PopupMenuItem(value: 'close', child: Text('Schließen')),
                ],
              ),
            ),
          if (_procs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Prozesse', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
            for (final p in _procs.take(8))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.memory_rounded, size: 20, color: HyprTheme.textMuted),
                minLeadingWidth: 28,
                title: Text((p['name'] ?? '').toString()),
                subtitle: Text('CPU ${p['cpu']} % · ${p['rss_mb']} MB', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
                trailing: ListenableBuilder(
                  listenable: s,
                  builder: (context, _) => SmallIconButton(
                    Icons.stop_circle_outlined,
                    tooltip: s.vaultOpen ? 'Beenden' : 'Erst entsperren',
                    onPressed: s.vaultOpen ? () => _windowAction('kill_process', pid: p['pid'] as int) : null,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
