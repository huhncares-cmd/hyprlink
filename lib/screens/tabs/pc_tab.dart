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
    if (s.moduleVaultLocked('screen') && _live) _toggleLive(false);
    if (s.vaultOpen != _vaultWasOpen && mounted) setState(() {});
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
      if (s.moduleEnabled('windows') && !s.moduleVaultLocked('windows')) {
        final sys = await s.api.fetchSystem();
        if (!mounted) return;
        setState(() {
          _system = sys;
          _windows = _list(sys['windows']);
          _procs = _list(sys['processes']);
        });
      }
      if (s.moduleEnabled('terminal') && !s.moduleVaultLocked('terminal')) {
        if (s.vaultOpen) {
          final st = await s.api.shellState();
          if (st['unlocked'] == true) {
            s.terminal.connect();
          } else {
            s.setVault(false);
          }
        } else {
          s.terminal.connect();
        }
      }
    } catch (_) {}
  }

  /// Types a command into the terminal (used by the assistant's "run in shell").
  Future<void> run(String command) async {
    final c = command.trim();
    if (c.isEmpty) return;
    if (s.moduleVaultLocked('terminal')) return toast(context, 'Unlock vault first');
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
    if (res['ok'] != true) return toast(context, (res['error'] ?? 'Failed').toString());
    setState(() {
      _windows = _list(res['windows']);
      _procs = _list(res['processes']);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final lockedPc = <String>[
          if (s.moduleVaultLocked('terminal')) 'Terminal',
          if (s.moduleVaultLocked('quick_actions')) 'Quick Actions',
          if (s.moduleVaultLocked('screen')) 'Live Screen',
          if (s.moduleVaultLocked('windows')) 'Windows',
          if (s.moduleVaultLocked('scrcpy')) 'Phone Mirror',
          if (s.moduleVaultLocked('notifications')) 'Notifications',
        ];
        final cards = <Widget>[
          if (lockedPc.isNotEmpty)
            VaultGate(
              state: s,
              purpose: s.strictLocked
                  ? 'Strict Vault is enabled on desktop — unlock to access all PC features.'
                  : 'Vault protection is enabled on desktop for: ${lockedPc.join(', ')}.',
              child: const SizedBox.shrink(),
            ),
          if (s.moduleEnabled('terminal') && !s.moduleVaultLocked('terminal')) _shell(),
          if (s.moduleEnabled('quick_actions') && !s.moduleVaultLocked('quick_actions'))
            Section(
              icon: Icons.bolt_rounded,
              tint: HyprTheme.warning,
              title: 'Quick Actions',
              child: ActionGrid(tiles: [
                if (s.moduleEnabled('media') && !s.moduleVaultLocked('media'))
                  for (final a in const [
                    ('Vol -', 'volume_down', Icons.volume_down_rounded),
                    ('Mute', 'volume_mute', Icons.volume_off_rounded),
                    ('Vol +', 'volume_up', Icons.volume_up_rounded),
                    ('Play/Pause', 'media_play_pause', Icons.play_arrow_rounded),
                    ('Next', 'media_next', Icons.skip_next_rounded),
                  ])
                    ActionTile(
                      icon: a.$3,
                      label: a.$1,
                      onTap: () async {
                        HapticFeedback.selectionClick();
                        try {
                          final res = await s.api.desktopAction(a.$2);
                          if (context.mounted && res['ok'] != true) toast(context, 'Failed');
                        } catch (_) {
                          if (context.mounted) toast(context, 'Failed');
                        }
                      },
                    ),
                for (final a in [
                  ('Lock', 'lock_screen', Icons.lock_rounded),
                  ('Wake', 'monitors_on', Icons.monitor_rounded),
                  ('Sleep', 'monitors_off', Icons.bedtime_outlined),
                  ('Fullscreen', 'fullscreen', Icons.fullscreen_rounded),
                  ('Float', 'toggle_floating', Icons.picture_in_picture_alt_rounded),
                  ('Close Win', 'close_window', Icons.close_rounded),
                  if (s.hasThemeToggle) ('Theme', 'toggle_theme', Icons.contrast_rounded),
                ])
                  ActionTile(
                    icon: a.$3,
                    label: a.$1,
                    tint: a.$2 == 'lock_screen' ? HyprTheme.danger : null,
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      try {
                        final res = await s.api.desktopAction(a.$2);
                        if (context.mounted && res['ok'] != true) toast(context, 'Failed');
                      } catch (_) {
                        if (context.mounted) toast(context, 'Failed');
                      }
                    },
                  ),
              ]),
            ),
          if ((s.moduleEnabled('notifications') && !s.moduleVaultLocked('notifications')) ||
              (s.moduleEnabled('scrcpy') && !s.moduleVaultLocked('scrcpy')))
            _phoneToDesktopSection(),
          if (s.moduleEnabled('screen') && !s.moduleVaultLocked('screen')) _liveView(),
          if (s.moduleEnabled('windows') && !s.moduleVaultLocked('windows')) _windowsSection(),
          if (s.moduleEnabled('windows') && !s.moduleVaultLocked('windows') && _system.isNotEmpty)
            Section(
              icon: Icons.memory_rounded,
              tint: HyprTheme.success,
              title: _system['hostname']?.toString() ?? 'System',
              subtitle: 'System status',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final row in [
                  ('Kernel', _system['kernel']),
                  ('Uptime', _system['uptime']),
                  ('Memory', _system['memory']),
                  ('Disk /', _system['disk_root']),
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
        ];

        return RefreshIndicator(
          onRefresh: refresh,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => cards[i],
          ),
        );
      },
    );
  }

  Widget _phoneToDesktopSection() {
    final showNotif = s.moduleEnabled('notifications') && !s.moduleVaultLocked('notifications');
    final showScrcpy = s.moduleEnabled('scrcpy') && !s.moduleVaultLocked('scrcpy');
    if (!showNotif && !showScrcpy) return const SizedBox.shrink();
    return Section(
      icon: Icons.phonelink_ring_rounded,
      tint: HyprTheme.accentCyan,
      title: 'Phone → PC',
      subtitle: 'Notifications, 2FA codes & phone screen mirror',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (showNotif) ...[
          if (!_notifPerm)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Native.openNotificationSettings();
                  Future.delayed(const Duration(seconds: 2), _loadNotifStatus);
                },
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                label: const Text('Grant notification access'),
              ),
            )
          else
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('Mirror notifications & 2FA codes', style: TextStyle(fontSize: 13.5, color: HyprTheme.textPrimary)),
              subtitle: Text('Clicking on PC opens the app via scrcpy', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              value: _notifEnabled,
              onChanged: (v) async {
                setState(() => _notifEnabled = v);
                await Native.setNotificationMirror(v);
              },
            ),
        ],
        if (showScrcpy)
          FilledButton.tonalIcon(
            onPressed: () async {
              HapticFeedback.selectionClick();
              final res = await s.api.launchPhoneScrcpy();
              if (!mounted) return;
              toast(context, (res['action_message'] ?? res['error'] ?? 'Phone screen mirror launched').toString());
            },
            icon: const Icon(Icons.screen_share_rounded, size: 18),
            label: const Text('Mirror phone screen on PC (scrcpy)'),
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
          SmallIconButton(Icons.restart_alt_rounded, tooltip: 'Restart', onPressed: t.restart),
          SmallIconButton(Icons.open_in_full_rounded, tooltip: 'Fullscreen', color: HyprTheme.accent, onPressed: () => TerminalScreen.open(context, s)),
          SmallIconButton(Icons.lock_outline_rounded, tooltip: 'Lock', onPressed: () async {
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
    if (s.moduleVaultLocked('screen')) {
      return Section(
        icon: Icons.monitor_rounded,
        tint: HyprTheme.accentCyan,
        title: 'Screen',
        subtitle: 'Locked — unlock vault above',
        child: Row(children: [
          Icon(Icons.lock_outline_rounded, size: 18, color: HyprTheme.textMuted),
          const SizedBox(width: 10),
          Expanded(child: Text('Live view streams your desktop screen and requires biometric vault unlock.',
              style: TextStyle(fontSize: 13, color: HyprTheme.textMuted))),
        ]),
      );
    }
    return Section(
      icon: Icons.monitor_rounded,
      tint: HyprTheme.accentCyan,
      title: 'Screen',
      actions: [
        OptionChip(label: 'Live', icon: Icons.videocam_outlined, selected: _live, onChanged: _toggleLive),
        SmallIconButton(Icons.refresh_rounded, onPressed: _capture),
        SmallIconButton(Icons.fullscreen_rounded, tooltip: 'Fullscreen', onPressed: _openFullscreen),
      ],
      child: _shot == null
          ? const Hint('Tap = left-click, long-press = right-click on desktop. Fullscreen streams the active monitor live.')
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
      title: 'Windows',
      subtitle: '${_windows.length} open',
      actions: [SmallIconButton(Icons.refresh_rounded, onPressed: refresh)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_windows.isEmpty) const Hint('No open windows'),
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
                  for (var ws = 1; ws <= 9; ws++) PopupMenuItem(value: '$ws', child: Text('Move to workspace $ws')),
                  const PopupMenuItem(value: 'close', child: Text('Close')),
                ],
              ),
            ),
          if (_procs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Processes', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: HyprTheme.textSecondary)),
            for (final p in _procs.take(8))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.memory_rounded, size: 20, color: HyprTheme.textMuted),
                minLeadingWidth: 28,
                title: Text((p['name'] ?? '').toString()),
                subtitle: Text('CPU ${p['cpu']}% · ${p['rss_mb']} MB', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
                trailing: ListenableBuilder(
                  listenable: s,
                  builder: (context, _) => SmallIconButton(
                    Icons.stop_circle_outlined,
                    tooltip: s.vaultOpen ? 'Stop' : 'Unlock vault first',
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
