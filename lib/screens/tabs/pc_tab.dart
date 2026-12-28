import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/app_state.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/pc_pill.dart';
import '../../widgets/terminal_panel.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';
import '../live_screen.dart';

enum PcPage { overview, terminal, windows, system }

/// Picture of the PC, quick actions, and the pages for terminal, windows and system.
class PcTab extends StatefulWidget {
  final AppState state;

  /// Whether this tab is the visible one: only then it asks for a picture of the screen.
  final bool active;
  final ValueChanged<PcPage>? onPage;
  const PcTab({super.key, required this.state, this.active = true, this.onPage});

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
  PcPage _page = PcPage.overview;
  DateTime? _shotAt;

  /// The monitor in use: all of them side by side would be too small to read or to tap.
  static const _output = 'focused';

  AppState get s => widget.state;

  bool _vaultWasOpen = false;

  @override
  void initState() {
    super.initState();
    refresh();
    s.addListener(_onState);
    if (widget.active) _firstPicture();
  }

  @override
  void didUpdateWidget(PcTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _firstPicture();
      if (_page == PcPage.overview) refresh();
    }
    if (!widget.active && _live) _toggleLive(false);
  }

  bool _usable(String id) => s.moduleEnabled(id) && !s.moduleVaultLocked(id);

  /// Shows what is on the PC right now, unless the last picture is still fresh.
  void _firstPicture() {
    final at = _shotAt;
    if (!s.isOnline || !_usable('screen') || (at != null && DateTime.now().difference(at).inSeconds < 30)) return;
    _capture();
  }

  void openPage(PcPage page) {
    if (page != PcPage.overview && _live) _toggleLive(false);
    setState(() => _page = page);
    widget.onPage?.call(page);
    switch (page) {
      case PcPage.terminal:
        s.terminal.connect();
      case PcPage.windows || PcPage.system:
        refresh();
      case PcPage.overview:
        FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  void _onState() {
    if (s.vaultOpen && !_vaultWasOpen) refresh();
    if (s.moduleVaultLocked('screen') && _live) _toggleLive(false);
    if (s.moduleVaultLocked('screen')) _shot = _shotAt = null;
    if (widget.active && _shot == null && _shotAt == null) _firstPicture();
    if (_page != PcPage.overview && !_usable(_page == PcPage.terminal ? 'terminal' : 'windows')) openPage(PcPage.overview);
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
      // The PC may have closed the Vault in the meantime (idle, or locked from its tray).
      if (s.vaultOpen && _usable('terminal') && (await s.api.shellState())['unlocked'] != true) s.setVault(false);
    } catch (_) {}
  }

  /// Types a command into the terminal (used by the assistant's "run in shell").
  Future<void> run(String command) async {
    final c = command.trim();
    if (c.isEmpty) return;
    if (s.moduleVaultLocked('terminal')) return toast(context, tr('Unlock the terminal first'));
    openPage(PcPage.terminal);
    await s.terminal.runCommand(c);
  }

  Future<void> _capture() async {
    _shotAt = DateTime.now();
    final bytes = await s.api.screenshot(output: _output);
    if (mounted && bytes != null && _usable('screen')) setState(() => _shot = bytes);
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
    await s.api.sendMouse(normX: pos.dx / size.width, normY: pos.dy / size.height, button: button, output: _output);
    Future.delayed(const Duration(milliseconds: 300), _capture);
  }

  Future<void> _windowAction(String action, {String? address, int? workspace, int? pid}) async {
    final res = await s.api.windowAction(action, address: address, workspace: workspace, pid: pid);
    if (!mounted) return;
    if (res['ok'] != true) return toast(context, (res['error'] ?? tr('Something went wrong')).toString());
    setState(() {
      _windows = _list(res['windows']);
      _procs = _list(res['processes']);
    });
  }

  Future<void> _desktopAction(String action) async {
    tick();
    var ok = false;
    try {
      ok = (await s.api.desktopAction(action))['ok'] == true;
    } catch (_) {}
    if (!mounted) return;
    if (!ok) return toast(context, tr('Something went wrong'));
    if (action == 'toggle_theme') await s.refresh();
  }

  Future<void> _toggleMute() async {
    if (s.media.isEmpty) return _desktopAction('volume_mute');
    await s.controlMedia(action: 'mute');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.active || _page == PcPage.overview,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && widget.active && _page != PcPage.overview) openPage(PcPage.overview);
      },
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) => switch (_page) {
          PcPage.overview => _overview(),
          PcPage.terminal => TerminalPage(state: s, onBack: () => openPage(PcPage.overview)),
          PcPage.windows => _windowsPage(),
          PcPage.system => _systemPage(),
        },
      ),
    );
  }

  static const _names = {
    'terminal': 'Terminal',
    'quick_actions': 'Quick actions',
    'screen': 'Screen',
    'windows': 'Windows',
    'scrcpy': 'Phone screen',
    'notifications': 'Notifications',
  };

  Widget _overview() {
    final locked = [for (final m in _names.entries) if (s.moduleVaultLocked(m.key)) tr(m.value)];
    final sound = _usable('media');
    final rows = [
      if (_usable('terminal')) GroupRow('Terminal', sub: s.terminal.connected ? tr('Session running') : tr('Run commands on the PC'), icon: Icons.terminal_rounded, chevron: true, onTap: () => openPage(PcPage.terminal)),
      if (_usable('windows')) ...[
        GroupRow(tr('Windows'), sub: _windows.length == 1 ? tr('1 window open') : tr('{n} windows open', {'n': _windows.length}), icon: Icons.web_asset_rounded, chevron: true, onTap: () => openPage(PcPage.windows)),
        GroupRow(tr('System'), sub: _systemLine(), icon: Icons.memory_rounded, chevron: true, onTap: () => openPage(PcPage.system)),
      ],
      if (_usable('scrcpy'))
        GroupRow(tr('Mirror this phone to the PC'), sub: tr('View and control it in a window'), icon: Icons.screen_share_rounded, onTap: () async {
          tick();
          final res = await s.api.launchPhoneScrcpy();
          if (mounted) toast(context, (res['action_message'] ?? res['error'] ?? tr('Opening on the PC…')).toString());
        }),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PageTop('PC', trailing: topActions(s)),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () async {
            if (_usable('screen')) unawaited(_capture());
            await refresh();
          },
          child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            if (_usable('screen')) ...[_picture(), const Gap(16)],
            if (_usable('quick_actions')) ...[
              Circles([
                CircleAction(tr('Lock'), Icons.lock_rounded, () => _desktopAction('lock_screen')),
                CircleAction(tr('Screen on'), Icons.monitor_rounded, () => _desktopAction('monitors_on')),
                CircleAction(tr('Screen off'), Icons.bedtime_rounded, () => _desktopAction('monitors_off')),
                if (s.hasThemeToggle) CircleAction(tr('Theme'), Icons.contrast_rounded, () => _desktopAction('toggle_theme')),
                CircleAction(tr('Fullscreen'), Icons.fullscreen_rounded, () => _desktopAction('fullscreen')),
                CircleAction(tr('Float'), Icons.picture_in_picture_alt_rounded, () => _desktopAction('toggle_floating')),
                CircleAction(tr('Close'), Icons.close_rounded, () => _desktopAction('close_window')),
                if (sound) CircleAction(s.media['muted'] == true ? tr('Unmute') : tr('Mute'), s.media['muted'] == true ? Icons.volume_up_rounded : Icons.volume_off_rounded, _toggleMute),
              ], size: 54),
              const Gap(16),
            ],
            if (rows.isNotEmpty) Group(rows),
            if (locked.isNotEmpty) ...[
              if (rows.isNotEmpty) const Gap(12),
              VaultGate(
                state: s,
                purpose: s.strictLocked ? tr('Unlock with your fingerprint to use this PC.') : tr('Your fingerprint is needed for: {name}.', {'name': locked.join(', ')}),
                child: const SizedBox.shrink(),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  /// The raw values of the PC in words: "7.6 of 15.4 GB", "73 of 436 GB".
  String _value(String key) {
    final raw = (_system[key] ?? '').toString();
    final mb = RegExp(r'^(\d+) / (\d+) MB').firstMatch(raw);
    if (mb != null) return tr('{used} of {total} GB', {'used': decimal(int.parse(mb[1]!) / 1024, 1), 'total': decimal(int.parse(mb[2]!) / 1024, 1)});
    final gb = RegExp(r'^(\d+)G / (\d+)G').firstMatch(raw);
    return gb != null ? tr('{used} of {total} GB', {'used': gb[1], 'total': gb[2]}) : raw;
  }

  String _systemLine() {
    final memory = _value('memory'), up = _value('uptime').split(' ').first;
    return [if (memory.isNotEmpty) '$memory RAM', if (up.isNotEmpty) tr('up {time}', {'time': up.replaceFirst('h', ' h')})].join(', ');
  }

  Widget _picture() {
    final c = context.c;
    final shot = _shot;
    return ClipRRect(
      borderRadius: BorderRadius.circular(30),
      child: ColoredBox(
        color: c.surfaceContainerHigh,
        child: Stack(children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 150),
            child: shot == null
                ? SizedBox(
                    height: 204,
                    width: double.infinity,
                    child: Center(
                      child: Padding(padding: const EdgeInsets.only(bottom: 44), child: Icon(Icons.desktop_windows_rounded, size: 48, color: c.onSurfaceVariant)),
                    ),
                  )
                : Builder(
                    builder: (box) => Semantics(
                      label: tr('PC screen'),
                      image: true,
                      child: GestureDetector(
                        // Only the live view passes taps on; a still picture just loads again.
                        onTapUp: (d) => _live ? _clickAt(d.localPosition, box.size!, 'left') : _capture(),
                        onLongPressStart: _live ? (d) => _clickAt(d.localPosition, box.size!, 'right') : null,
                        child: Image.memory(shot, width: double.infinity, fit: BoxFit.fitWidth, gaplessPlayback: true),
                      ),
                    ),
                  ),
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: Pill.main(_live ? tr('Stop') : tr('Live view'), icon: _live ? Icons.stop_rounded : Icons.play_arrow_rounded, height: 44, onTap: () => _toggleLive(!_live)),
          ),
          Positioned(right: 12, bottom: 12, child: RoundButton(Icons.fullscreen_rounded, tip: tr('Fullscreen'), size: 44, bg: c.surface, fg: c.onSurface, onTap: _openFullscreen)),
        ]),
      ),
    );
  }

  Widget _subPage(String title, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageTop(title, onBack: () => openPage(PcPage.overview), trailing: [IconAction(Icons.refresh_rounded, tip: tr('Refresh'), onTap: refresh)]),
        Expanded(
          child: RefreshIndicator(
            onRefresh: refresh,
            child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: children),
          ),
        ),
      ]);

  Widget _windowsPage() {
    final c = context.c;
    return _subPage(tr('Windows'), [
      if (_windows.isEmpty) Group([GroupRow(tr('No open windows'), icon: Icons.web_asset_off_rounded)]),
      if (_windows.isNotEmpty)
        Group([
          for (final w in _windows)
            GroupRow(
              (w['title'] ?? '').toString(),
              sub: (w['class'] ?? '').toString(),
              leading: Semantics(
                label: tr('Workspace {n}', {'n': w['workspace']}),
                excludeSemantics: true,
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                  child: Txt('${w['workspace']}', 15, w: 600, color: c.onSecondaryContainer),
                ),
              ),
              onTap: () => _windowAction('focus', address: w['address'].toString()),
              trailing: IconAction(Icons.more_horiz_rounded, tip: tr('More options'), onTap: () => _windowMenu(w)),
            ),
        ]),
      if (_windows.isNotEmpty) Hint(tr('Tap a window to switch to it.')),
      if (_procs.isNotEmpty) ...[
        Heading(tr('Most active programs')),
        Group([
          for (final p in _procs.take(8))
            GroupRow(
              (p['name'] ?? '').toString(),
              sub: '${percent(p['cpu'])} CPU, ${formatBytes(((p['rss_mb'] as num?) ?? 0) * 1024 * 1024)} RAM',
              trailing: IconAction(Icons.stop_circle_rounded, tip: s.vaultOpen ? tr('Quit') : tr('Unlock first'), onTap: s.vaultOpen ? () => _stop(p) : null),
            ),
        ]),
      ],
    ]);
  }

  Future<void> _stop(Map<String, dynamic> p) async {
    if (await confirm(context, title: tr('Quit {name}?', {'name': p['name']}), text: tr('Unsaved changes will be lost.'), action: tr('Quit'))) {
      await _windowAction('kill_process', pid: p['pid'] as int);
    }
  }

  void _windowMenu(Map<String, dynamic> w) {
    final address = w['address'].toString();
    showSheet<void>(context, (ctx) {
      void run(String action, {int? workspace}) {
        Navigator.pop(ctx);
        _windowAction(action, address: address, workspace: workspace);
      }

      final current = (w['workspace'] as num?)?.toInt() ?? 0;
      return SheetBody(title: (w['title'] ?? '').toString(), sub: (w['class'] ?? '').toString(), children: [
        Heading(tr('Move to workspace')),
        for (final start in const [1, 4, 7]) ...[
          if (start > 1) const Gap(6),
          Segments(
            [for (var i = start; i < start + 3; i++) (null, '$i')],
            selected: current - start,
            onTap: (i) => run('move_workspace', workspace: start + i),
          ),
        ],
        const Gap(16),
        Group([
          GroupRow(tr('Switch to window'), icon: Icons.flip_to_front_rounded, onTap: () => run('focus')),
          GroupRow(tr('Close'), icon: Icons.close_rounded, danger: true, onTap: () => run('close')),
        ]),
      ]);
    });
  }

  Widget _systemPage() => _subPage(tr('System'), [
        Group([
          for (final (label, key, icon) in [
            (tr('Name'), 'hostname', Icons.computer_rounded),
            (tr('Memory (RAM)'), 'memory', Icons.memory_rounded),
            (tr('Storage'), 'disk_root', Icons.storage_rounded),
            (tr('Uptime'), 'uptime', Icons.schedule_rounded),
            ('Kernel', 'kernel', Icons.settings_rounded),
          ])
            if (_value(key).isNotEmpty) GroupRow(label, sub: _value(key), icon: icon),
        ]),
      ]);
}
