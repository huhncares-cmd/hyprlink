import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';
import '../live_screen.dart';

/// Remote shell, quick actions, live view, windows/processes and system info.
class PcTab extends StatefulWidget {
  final AppState state;
  const PcTab({super.key, required this.state});

  @override
  State<PcTab> createState() => PcTabState();
}

class PcTabState extends State<PcTab> {
  final _cmd = TextEditingController();
  final _scroll = ScrollController();
  final List<String> _recent = [];
  int _recentIndex = -1;
  List<Map<String, dynamic>> _entries = const [];
  String _prompt = '~';
  bool _running = false;
  Uint8List? _shot;
  bool _live = false;
  Timer? _liveTimer;
  Map<String, dynamic> _system = const {};
  List<Map<String, dynamic>> _windows = const [];
  List<Map<String, dynamic>> _procs = const [];

  AppState get s => widget.state;

  bool _vaultWasOpen = false;

  @override
  void initState() {
    super.initState();
    refresh();
    s.addListener(_onState);
  }

  void _onState() {
    if (s.vaultOpen && !_vaultWasOpen) refresh();
    _vaultWasOpen = s.vaultOpen;
  }

  @override
  void dispose() {
    s.removeListener(_onState);
    _liveTimer?.cancel();
    _cmd.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _list(dynamic raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  Future<void> refresh() async {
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
          _applyShell(st);
        } else {
          s.setVault(false);
        }
      }
    } catch (_) {}
  }

  void _applyShell(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      _prompt = (data['short_cwd'] ?? _prompt).toString() + ((data['git_branch'] ?? '').toString().isNotEmpty ? ' (${data['git_branch']})' : '');
      if (data['history'] is List) _entries = _list(data['history']);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> run(String command) async {
    final c = command.trim();
    if (c.isEmpty || _running) return;
    if (!s.vaultOpen) return toast(context, 'Erst entsperren');
    if (_recent.isEmpty || _recent.last != c) _recent.add(c);
    _recentIndex = -1;
    _cmd.clear();
    setState(() => _running = true);
    final res = await s.api.runCommand(c);
    if (!mounted) return;
    setState(() => _running = false);
    if (res['requires_2fa'] == true) return s.setVault(false);
    _applyShell(res);
  }

  void _recall(int delta) {
    if (_recent.isEmpty) return;
    _recentIndex = _recentIndex == -1 ? _recent.length - 1 : (_recentIndex + delta).clamp(0, _recent.length - 1);
    _cmd.text = _recent[_recentIndex];
    _cmd.selection = TextSelection.collapsed(offset: _cmd.text.length);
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
            title: 'Schnellaktionen',
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final a in const [
                ('Leiser', 'volume_down'),
                ('Stumm', 'volume_mute'),
                ('Lauter', 'volume_up'),
                ('Play/Pause', 'media_play_pause'),
                ('Weiter', 'media_next'),
                ('Sperren', 'lock_screen'),
                ('Monitore an', 'monitors_on'),
                ('Theme', 'toggle_theme'),
                ('Shell neu laden', 'reload_bar'),
              ])
                KeyChip(a.$1, mono: false, onTap: () async {
                  HapticFeedback.selectionClick();
                  final res = await s.api.desktopAction(a.$2);
                  if (context.mounted && res['ok'] != true) toast(context, 'Fehlgeschlagen');
                }),
            ]),
          ),
          const SizedBox(height: 12),
          _liveView(),
          const SizedBox(height: 12),
          _windowsSection(),
          const SizedBox(height: 12),
          if (_system.isNotEmpty)
            Section(
              title: _system['hostname']?.toString() ?? 'System',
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

  Widget _shell() {
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35, color: HyprTheme.textPrimary);
    return Section(
      title: 'Shell',
      actions: [
        SmallIconButton(Icons.cleaning_services_outlined, tooltip: 'Leeren', onPressed: () => run('clear')),
        SmallIconButton(Icons.lock_outline_rounded, tooltip: 'Sperren', onPressed: () async {
          await s.api.lockVault();
          s.setVault(false);
        }),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 280,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: HyprTheme.bgBase, borderRadius: BorderRadius.circular(12)),
            child: ListView.builder(
              controller: _scroll,
              itemCount: _entries.length,
              itemBuilder: (_, i) {
                final e = _entries[i];
                final err = (e['stderr'] ?? '').toString();
                final out = (e['stdout'] ?? '').toString();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SelectableText.rich(TextSpan(style: mono, children: [
                    TextSpan(text: '${e['short_cwd'] ?? ''} ❯ ', style: TextStyle(color: HyprTheme.accent)),
                    TextSpan(text: '${e['command']}\n'),
                    if (out.isNotEmpty) TextSpan(text: '$out\n', style: TextStyle(color: HyprTheme.textSecondary)),
                    if (err.isNotEmpty) TextSpan(text: err, style: TextStyle(color: HyprTheme.danger)),
                  ])),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _cmd,
            style: mono,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              prefixText: '$_prompt ❯ ',
              prefixStyle: mono.copyWith(color: HyprTheme.accent),
              suffixIcon: _running
                  ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                  : SmallIconButton(Icons.keyboard_return_rounded, onPressed: () => run(_cmd.text)),
            ),
            onSubmitted: run,
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            KeyChip('↑', onTap: () => _recall(-1)),
            KeyChip('↓', onTap: () => _recall(1)),
            for (final c in const ['cd ..', 'cd ~', 'cd -', 'ls -la', 'git status -sb']) KeyChip(c, onTap: () => run(c)),
          ]),
        ],
      ),
    );
  }

  Widget _liveView() {
    return Section(
      title: 'Bildschirm',
      actions: [
        Text('Live', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
        Switch(value: _live, onChanged: _toggleLive),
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
      title: 'Fenster',
      actions: [SmallIconButton(Icons.refresh_rounded, onPressed: refresh)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_windows.isEmpty) const Hint('Keine offenen Fenster'),
          for (final w in _windows)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Text('${w['workspace']}', style: TextStyle(fontFamily: 'monospace', color: HyprTheme.textMuted)),
              minLeadingWidth: 16,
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
