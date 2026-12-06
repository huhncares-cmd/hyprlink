import 'dart:typed_data';

import 'package:flutter/material.dart';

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
  bool _clipsExpanded = false;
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
    try {
      final res = await s.api.fetchClipboard();
      if (!mounted) return;
      if (res['history'] is List) {
        setState(() => _clips = _list(res['history']));
      }
      final item = res['item'] is Map ? Map<String, dynamic>.from(res['item'] as Map) : const <String, dynamic>{};
      final kind = (item['kind'] ?? 'text').toString();
      if ((kind == 'image' || kind == 'file') && (item['media_id'] ?? '').toString().isNotEmpty) {
        final mediaId = item['media_id'].toString();
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        toast(context, 'Lade „$filename“…');
        final bytes = await s.api.downloadClipboardMedia(mediaId);
        if (!mounted) return;
        if (bytes == null || bytes.isEmpty) {
          toast(context, 'Konnte „$filename“ nicht laden');
          return;
        }
        s.rememberSyncedClip('media:$mediaId');
        final ok = await Native.setClipboardMedia(filename, bytes, mediaId: mediaId);
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(
            content: Text(ok ? '${kind == 'image' ? 'Bild' : 'Datei'} in Zwischenablage: $filename' : 'Kopieren fehlgeschlagen'),
            action: SnackBarAction(
              label: 'Öffnen',
              onPressed: () => Native.openFileOnPhone(filename, bytes),
            ),
          ));
        return;
      }
      final text = (res['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        toast(context, 'Zwischenablage am Desktop ist leer');
        return;
      }
      s.rememberSyncedClip(text);
      final ok = await Native.setClipboard(text);
      if (mounted) {
        final preview = text.trim().replaceAll(RegExp(r'\s+'), ' ');
        final short = preview.length > 36 ? '${preview.substring(0, 36)}…' : preview;
        toast(context, ok ? 'Übernommen: „$short“' : 'Konnte nicht in die Zwischenablage kopieren');
      }
    } catch (e) {
      if (mounted) toast(context, 'Fehler beim Abrufen: $e');
    }
  }

  Future<void> _pushClipboard() async {
    try {
      final item = await Native.getClipboardItem();
      final kind = (item['kind'] ?? 'empty').toString();
      if (kind == 'image' || kind == 'file') {
        final bytes = item['bytes'];
        if (bytes is! Uint8List || bytes.isEmpty) {
          if (mounted) toast(context, 'Zwischenablage am Handy ist leer');
          return;
        }
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        final mime = (item['mime'] ?? 'application/octet-stream').toString();
        final sig = (item['sig'] ?? '').toString();
        if (sig.isNotEmpty) s.rememberSyncedClip(sig);
        if (mounted) toast(context, 'Sende „$filename“…');
        final res = await s.api.sendClipboardMedia(filename, mime, bytes, notify: true);
        if (!mounted) return;
        if (res['history'] is List) {
          setState(() => _clips = _list(res['history']));
        } else {
          await loadClipboard();
        }
        if (mounted) {
          toast(context, res['ok'] == true ? '„$filename“ im PC-Clipboard (Strg+V)' : 'Senden fehlgeschlagen: ${res['error'] ?? ''}');
        }
        return;
      }
      final text = (item['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        if (mounted) toast(context, 'Zwischenablage am Handy ist leer');
        return;
      }
      s.rememberSyncedClip(text);
      final res = await s.api.sendClipboard(text, notify: true);
      if (!mounted) return;
      if (res['history'] is List) {
        setState(() => _clips = _list(res['history']));
      } else {
        await loadClipboard();
      }
      if (mounted) {
        toast(context, res['ok'] == true ? 'An den PC gesendet' : 'Senden fehlgeschlagen: ${res['error'] ?? ''}');
      }
    } catch (e) {
      if (mounted) toast(context, 'Fehler beim Senden: $e');
    }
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

  Future<void> _openOnPhone(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'datei').toString();
    toast(context, 'Öffne „$name“…');
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, 'Laden fehlgeschlagen');
    final opened = await Native.openFileOnPhone(name, bytes);
    if (!mounted) return;
    if (!opened) {
      final saved = await Native.saveToDownloads(name, bytes);
      if (mounted) toast(context, 'Keine App gefunden – gespeichert: ${saved ?? name}');
    }
  }

  Future<void> _download(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'datei').toString();
    toast(context, 'Lade „$name“…');
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, 'Download fehlgeschlagen');
    final saved = await Native.saveToDownloads(name, bytes);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('Gespeichert: ${saved ?? name}'),
        action: SnackBarAction(
          label: 'Öffnen',
          onPressed: () => Native.openFileOnPhone(name, bytes),
        ),
      ));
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
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => Section(
              icon: Icons.content_paste_rounded,
              title: 'Zwischenablage',
              subtitle: s.autoClipboardSync
                  ? (s.autoClipboardMediaSync ? 'Auto-Sync: Text & Bilder aktiv' : 'Auto-Sync: Text · Bilder nur manuell')
                  : (s.autoClipboardMediaSync ? 'Auto-Sync: nur Bilder aktiv' : 'Manuell · Tippen kopiert auf beide'),
              actions: [
                if (_clips.isNotEmpty) SmallIconButton(Icons.clear_all_rounded, tooltip: 'Leeren', onPressed: () => _clipAction('clear')),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    OptionChip(
                      label: 'Text auto',
                      icon: Icons.sync_rounded,
                      selected: s.autoClipboardSync,
                      onChanged: (v) => s.setAutoClipboardSync(v),
                    ),
                    OptionChip(
                      label: 'Bilder auto',
                      icon: Icons.image_outlined,
                      selected: s.autoClipboardMediaSync,
                      onChanged: (v) => s.setAutoClipboardMediaSync(v),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                        onPressed: _pullClipboard,
                        icon: Icon(Icons.download_rounded, size: 18, color: HyprTheme.accent),
                        label: const Text('Vom PC'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                        onPressed: _pushClipboard,
                        icon: Icon(Icons.upload_rounded, size: 18, color: HyprTheme.accent),
                        label: const Text('An den PC'),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  for (final c in _clips.take(_clipsExpanded ? 15 : 3))
                    ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(left: 4),
                      leading: Icon(
                        c['pinned'] == true
                            ? Icons.push_pin_rounded
                            : c['kind'] == 'image'
                                ? Icons.image_outlined
                                : c['kind'] == 'file'
                                    ? Icons.insert_drive_file_outlined
                                    : Icons.notes_rounded,
                        size: 18,
                        color: c['pinned'] == true
                            ? HyprTheme.accent
                            : (c['kind'] == 'image' || c['kind'] == 'file')
                                ? HyprTheme.accentCyan
                                : HyprTheme.textMuted,
                      ),
                      minLeadingWidth: 18,
                      title: Text((c['filename'] ?? c['text'] ?? '').toString().replaceAll(RegExp(r'\s+'), ' '),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: (c['kind'] == 'image' || c['kind'] == 'file') && c['size'] is num
                          ? Text('${c['kind'] == 'image' ? 'Bild' : 'Datei'} · ${formatBytes(c['size'] as num)}',
                              style: TextStyle(fontSize: 11, color: HyprTheme.textMuted))
                          : null,
                      trailing: PopupMenuButton<String>(
                        icon: Icon(Icons.more_horiz_rounded, size: 18, color: HyprTheme.textMuted),
                        onSelected: (a) => _clipAction(a, c['id'].toString()),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'pin',
                              child: Row(children: [
                                Icon(Icons.push_pin_outlined, size: 18, color: HyprTheme.textSecondary),
                                const SizedBox(width: 12),
                                Text(c['pinned'] == true ? 'Lösen' : 'Anheften'),
                              ])),
                          PopupMenuItem(
                              value: 'delete',
                              child: Row(children: [
                                Icon(Icons.delete_outline_rounded, size: 18, color: HyprTheme.danger),
                                const SizedBox(width: 12),
                                Text('Löschen', style: TextStyle(color: HyprTheme.danger)),
                              ])),
                        ],
                      ),
                      onTap: () async {
                        final kind = (c['kind'] ?? 'text').toString();
                        final mediaId = (c['media_id'] ?? '').toString();
                        if ((kind == 'image' || kind == 'file') && mediaId.isNotEmpty) {
                          final filename = (c['filename'] ?? 'clipboard.bin').toString();
                          final bytes = await s.api.downloadClipboardMedia(mediaId);
                          if (!context.mounted) return;
                          if (bytes == null || bytes.isEmpty) {
                            toast(context, 'Medium nicht mehr im Cache');
                            return;
                          }
                          s.rememberSyncedClip('media:$mediaId');
                          await Native.setClipboardMedia(filename, bytes, mediaId: mediaId);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(SnackBar(
                              content: Text('In Zwischenablage: $filename'),
                              action: SnackBarAction(
                                label: 'Öffnen',
                                onPressed: () => Native.openFileOnPhone(filename, bytes),
                              ),
                            ));
                          return;
                        }
                        final text = (c['text'] ?? '').toString();
                        s.rememberSyncedClip(text);
                        await Native.setClipboard(text);
                        await s.api.sendClipboard(text, notify: false);
                        if (context.mounted) toast(context, 'Kopiert (Handy & PC)');
                      },
                    ),
                  if (_clips.length > 3)
                    Center(
                      child: TextButton.icon(
                        onPressed: () => setState(() => _clipsExpanded = !_clipsExpanded),
                        icon: Icon(_clipsExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                        label: Text(_clipsExpanded ? 'Weniger anzeigen' : '${(_clips.length - 3).clamp(0, 12)} weitere anzeigen'),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Section(
            icon: Icons.upload_file_rounded,
            tint: HyprTheme.accentCyan,
            title: 'Datei an den PC',
            subtitle: 'Landet in ~/Downloads/HyprLink',
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: _uploading ? null : () => _sendFile(),
                  icon: _uploading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.attach_file_rounded, size: 18),
                  label: Text(_uploading ? 'Sende…' : 'Datei wählen'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: _uploading ? null : () => _sendFile(open: true),
                  icon: Icon(Icons.open_in_new_rounded, size: 18, color: HyprTheme.accent),
                  label: const Text('Am PC öffnen'),
                ),
              ),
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
      icon: Icons.folder_open_rounded,
      tint: HyprTheme.warning,
      title: label(_dir).isEmpty ? 'Desktop' : label(_dir),
      subtitle: '${_dirs.length} Ordner · ${_files.length} Dateien',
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
            for (final q in const [
              ('Home', '~', Icons.home_rounded),
              ('Downloads', '~/Downloads', Icons.download_rounded),
              ('HyprLink', '~/Downloads/HyprLink', Icons.phone_android_rounded),
              ('Dokumente', '~/Documents', Icons.description_rounded),
              ('Bilder', '~/Pictures', Icons.image_rounded),
            ])
              KeyChip(q.$1, icon: q.$3, mono: false, onTap: () => openDir(q.$2)),
          ]),
          const SizedBox(height: 8),
          if (_dirs.isEmpty && _files.isEmpty) const Hint('Ordner ist leer'),
          for (final d in _dirs)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.folder_rounded, color: HyprTheme.warning),
              title: Text((d['name'] ?? '').toString()),
              onTap: () => openDir((d['path'] ?? '').toString()),
            ),
          for (final f in _files)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(_fileIcon((f['name'] ?? '').toString()), color: HyprTheme.accent),
              title: Text((f['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(formatBytes((f['size'] as num?) ?? 0), style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                SmallIconButton(Icons.desktop_windows_rounded, tooltip: 'Am PC öffnen', onPressed: () => s.api.openOnDesktop((f['path'] ?? '').toString())),
                SmallIconButton(Icons.download_rounded, tooltip: 'Speichern', onPressed: () => _download(f)),
              ]),
              onTap: () => _openOnPhone(f),
            ),
        ],
      ),
    );
  }

  static IconData _fileIcon(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (const ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'heic'].contains(ext)) return Icons.image_outlined;
    if (const ['mp4', 'mkv', 'webm', 'mov', 'avi'].contains(ext)) return Icons.movie_outlined;
    if (const ['mp3', 'flac', 'wav', 'ogg', 'm4a', 'opus'].contains(ext)) return Icons.audiotrack_outlined;
    if (const ['pdf'].contains(ext)) return Icons.picture_as_pdf_outlined;
    if (const ['zip', 'tar', 'gz', 'xz', 'zst', '7z', 'rar'].contains(ext)) return Icons.inventory_2_outlined;
    if (const ['py', 'dart', 'js', 'ts', 'kt', 'c', 'cpp', 'h', 'hpp', 'rs', 'go', 'java', 'sh', 'lua', 'qml', 'json', 'yaml', 'toml'].contains(ext)) {
      return Icons.code_rounded;
    }
    if (const ['txt', 'md', 'log', 'csv', 'doc', 'docx', 'odt'].contains(ext)) return Icons.article_outlined;
    return Icons.insert_drive_file_outlined;
  }
}
