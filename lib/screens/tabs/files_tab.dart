import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Clipboard sync, sending files to the desktop and the desktop file browser.
class FilesTab extends StatefulWidget {
  final AppState state;
  const FilesTab({super.key, required this.state});

  @override
  State<FilesTab> createState() => FilesTabState();
}

class FilesTabState extends State<FilesTab> {
  List<Map<String, dynamic>> _clips = const [];
  String _dir = '';
  String _parent = '';
  List<Map<String, dynamic>> _dirs = const [];
  List<Map<String, dynamic>> _files = const [];
  bool _uploading = false;
  bool _loadedOnce = false;

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    loadClipboard();
    s.addListener(_onState);
  }

  @override
  void dispose() {
    s.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (s.vaultOpen && !_loadedOnce) {
      _loadedOnce = true;
      openDir(_dir);
    } else if (!s.vaultOpen) {
      _loadedOnce = false;
    }
  }

  List<Map<String, dynamic>> _list(dynamic raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  Future<void> loadClipboard() async {
    try {
      final res = await s.api.fetchClipboard();
      if (mounted) setState(() => _clips = _list(res['history']));
    } catch (_) {}
  }

  Future<void> _clipAction(String action, [String? id]) async {
    final res = await s.api.clipboardAction(action, id);
    if (mounted && res['history'] is List) setState(() => _clips = _list(res['history']));
  }

  Future<void> _pullClipboard() async {
    final res = await s.api.fetchClipboard();
    final text = (res['text'] ?? '').toString();
    if (!mounted) return;
    setState(() => _clips = _list(res['history']));
    if (text.isEmpty) return toast(context, 'Zwischenablage am Desktop ist leer');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) toast(context, 'Vom Desktop übernommen');
  }

  Future<void> _pushClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (text.isEmpty) {
      if (mounted) toast(context, 'Zwischenablage am Handy ist leer');
      return;
    }
    await s.api.sendClipboard(text);
    await loadClipboard();
    if (mounted) toast(context, 'An den Desktop gesendet');
  }

  Future<void> _sendFile({bool open = false}) async {
    final file = await Native.pickFile();
    if (file == null) return;
    setState(() => _uploading = true);
    final res = await s.api.shareToDesktop(filename: file.name, bytes: file.bytes, open: open);
    if (!mounted) return;
    setState(() => _uploading = false);
    toast(context, res['ok'] == true ? '„${file.name}“ liegt in ~/Downloads/HyprLink' : 'Senden fehlgeschlagen: ${res['error']}');
  }

  Future<void> openDir(String dir) async {
    final res = await s.api.listFiles(dir);
    if (!mounted) return;
    if (res['requires_2fa'] == true) return s.setVault(false);
    setState(() {
      _dir = (res['dir'] ?? '').toString();
      _parent = (res['parent'] ?? '').toString();
      _dirs = _list(res['directories']);
      _files = _list(res['files']);
    });
  }

  Future<void> _download(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'datei').toString();
    toast(context, 'Lade „$name“…');
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, 'Download fehlgeschlagen');
    final saved = await Native.saveToDownloads(name, bytes);
    if (mounted) toast(context, 'Gespeichert: ${saved ?? name}');
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        await loadClipboard();
        if (s.vaultOpen) await openDir(_dir);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Section(
            title: 'Zwischenablage',
            actions: [
              if (_clips.isNotEmpty) SmallIconButton(Icons.clear_all_rounded, tooltip: 'Leeren', onPressed: () => _clipAction('clear')),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: _pullClipboard, child: const Text('Vom PC holen'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton(onPressed: _pushClipboard, child: const Text('An PC senden'))),
                ]),
                const SizedBox(height: 6),
                for (final c in _clips.take(12))
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 4),
                    leading: c['pinned'] == true ? Icon(Icons.push_pin_rounded, size: 16, color: HyprTheme.accent) : null,
                    minLeadingWidth: 16,
                    title: Text((c['text'] ?? '').toString().replaceAll(RegExp(r'\s+'), ' '), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: PopupMenuButton<String>(
                      icon: Icon(Icons.more_horiz_rounded, size: 18, color: HyprTheme.textMuted),
                      onSelected: (a) => _clipAction(a, c['id'].toString()),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'pin', child: Text(c['pinned'] == true ? 'Lösen' : 'Anheften')),
                        const PopupMenuItem(value: 'delete', child: Text('Löschen')),
                      ],
                    ),
                    onTap: () async {
                      final text = (c['text'] ?? '').toString();
                      await Clipboard.setData(ClipboardData(text: text));
                      await s.api.sendClipboard(text);
                      if (context.mounted) toast(context, 'Kopiert (Handy & PC)');
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Section(
            title: 'Datei an den PC',
            child: Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: _uploading ? null : () => _sendFile(),
                  child: Text(_uploading ? 'Sende…' : 'Datei wählen'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _uploading ? null : () => _sendFile(open: true), child: const Text('Senden & öffnen')),
            ]),
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => VaultGate(
              state: s,
              purpose: 'Der Zugriff auf die Dateien des Desktops ist zusätzlich geschützt.',
              child: _browser(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _browser() {
    final home = _dir.split('/').take(3).join('/');
    String label(String path) => path.startsWith(home) ? '~${path.substring(home.length)}' : path;
    return Section(
      title: label(_dir).isEmpty ? 'Desktop' : label(_dir),
      actions: [
        SmallIconButton(Icons.arrow_upward_rounded, tooltip: 'Übergeordneter Ordner', onPressed: _parent.isEmpty ? null : () => openDir(_parent)),
        SmallIconButton(Icons.lock_outline_rounded, tooltip: 'Sperren', onPressed: () async {
          await s.api.lockVault();
          s.setVault(false);
        }),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final q in const [('HyprLink', '~/Downloads/HyprLink'), ('Downloads', '~/Downloads'), ('Dokumente', '~/Documents'), ('Bilder', '~/Pictures'), ('Home', '~')])
              KeyChip(q.$1, mono: false, onTap: () => openDir(q.$2)),
          ]),
          const SizedBox(height: 8),
          if (_dirs.isEmpty && _files.isEmpty) const Hint('Ordner ist leer'),
          for (final d in _dirs)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.folder_outlined, color: HyprTheme.textMuted),
              title: Text((d['name'] ?? '').toString()),
              onTap: () => openDir((d['path'] ?? '').toString()),
            ),
          for (final f in _files)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.insert_drive_file_outlined, color: HyprTheme.textMuted),
              title: Text((f['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(formatBytes((f['size'] as num?) ?? 0), style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                SmallIconButton(Icons.open_in_new_rounded, tooltip: 'Am PC öffnen', onPressed: () => s.api.openOnDesktop((f['path'] ?? '').toString())),
                SmallIconButton(Icons.download_rounded, tooltip: 'Aufs Handy', onPressed: () => _download(f)),
              ]),
              onTap: () => _download(f),
            ),
        ],
      ),
    );
  }
}
