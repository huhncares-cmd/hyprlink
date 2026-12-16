import 'package:flutter/material.dart';

import '../../models/hypr_models.dart';
import '../../services/app_state.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/clipboard_section.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Clipboard sync, sending files to the desktop, and the scoped desktop file browser.
class FilesTab extends StatefulWidget {
  final AppState state;
  const FilesTab({super.key, required this.state});

  @override
  State<FilesTab> createState() => FilesTabState();
}

class FilesTabState extends State<FilesTab> {
  final _clipboardKey = GlobalKey<ClipboardSectionState>();
  String _dir = '';
  String _parent = '';
  List<Map<String, dynamic>> _dirs = const [];
  List<Map<String, dynamic>> _files = const [];
  bool _uploading = false;
  bool _loadedOnce = false;
  bool _showHidden = false;

  static const _showHiddenKey = 'files_show_hidden';

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    s.addListener(_onState);
    Native.secureGet(_showHiddenKey).then((v) {
      if (!mounted || v != '1') return;
      setState(() => _showHidden = true);
      if (_loadedOnce) openDir(_dir);
    });
  }

  Future<void> _toggleHidden() async {
    setState(() => _showHidden = !_showHidden);
    await Native.secureSet(_showHiddenKey, _showHidden ? '1' : '0');
    await openDir(_dir);
  }

  @override
  void dispose() {
    s.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (s.moduleEnabled('files') && !s.moduleVaultLocked('files') && !_loadedOnce) {
      _loadedOnce = true;
      openDir(_dir);
    } else if (s.moduleVaultLocked('files')) {
      _loadedOnce = false;
    }
  }

  Future<void> _sendFile({bool open = false}) async {
    final file = await Native.pickFile();
    if (file == null) return;
    setState(() => _uploading = true);
    final res = await s.api.shareToDesktop(filename: file.name, bytes: file.bytes, open: open);
    if (!mounted) return;
    setState(() => _uploading = false);
    toast(context, res['ok'] == true ? '"${file.name}" saved to ~/Downloads/HyprLink' : 'Send failed: ${res['error']}');
  }

  Future<void> openDir(String dir) async {
    final res = await s.api.listFiles(dir, _showHidden);
    if (!mounted) return;
    if (res['requires_vault'] == true || res['requires_2fa'] == true || res['_status'] == 401) {
      return s.setVault(false);
    }
    setState(() {
      _dir = (res['dir'] ?? '').toString();
      _parent = (res['parent'] ?? '').toString();
      _dirs = jsonMaps(res['directories']);
      _files = jsonMaps(res['files']);
    });
  }

  Future<void> _openOnPhone(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'file').toString();
    toast(context, 'Opening "$name"…');
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, 'Download failed');
    final opened = await Native.openFileOnPhone(name, bytes);
    if (!mounted) return;
    if (!opened) {
      final saved = await Native.saveToDownloads(name, bytes);
      if (mounted) toast(context, 'No app found — saved: ${saved ?? name}');
    }
  }

  Future<void> _download(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'file').toString();
    toast(context, 'Downloading "$name"…');
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, 'Download failed');
    final saved = await Native.saveToDownloads(name, bytes);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('Saved: ${saved ?? name}'),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => Native.openFileOnPhone(name, bytes),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final clipLocked = s.moduleVaultLocked('clipboard');
        final filesLocked = s.moduleVaultLocked('files');
        final cards = <Widget>[
          if (clipLocked || filesLocked)
            VaultGate(
              state: s,
              purpose: s.strictLocked
                  ? 'Strict Vault is enabled on desktop — unlock to access clipboard & files.'
                  : 'Vault protection is enabled on desktop for ${[if (clipLocked) 'Clipboard', if (filesLocked) 'Files'].join(' & ')}.',
              child: const SizedBox.shrink(),
            ),
          if (s.moduleEnabled('clipboard') && !clipLocked) ClipboardSection(key: _clipboardKey, state: s),
          if (s.moduleEnabled('files') && !filesLocked) ...[
            Section(
              icon: Icons.upload_file_rounded,
              tint: HyprTheme.accentCyan,
              title: 'Send File to PC',
              subtitle: 'Saved to ~/Downloads/HyprLink',
              child: Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    onPressed: _uploading ? null : () => _sendFile(),
                    icon: _uploading
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.attach_file_rounded, size: 18),
                    label: Text(_uploading ? 'Sending…' : 'Pick file'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    onPressed: _uploading ? null : () => _sendFile(open: true),
                    icon: Icon(Icons.open_in_new_rounded, size: 18, color: HyprTheme.accent),
                    label: const Text('Open on PC'),
                  ),
                ),
              ]),
            ),
            _browser(),
          ],
        ];
        return RefreshIndicator(
          onRefresh: () async {
            if (s.moduleEnabled('clipboard') && !s.moduleVaultLocked('clipboard')) await _clipboardKey.currentState?.reload();
            if (s.moduleEnabled('files') && !s.moduleVaultLocked('files')) await openDir(_dir);
          },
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

  Widget _browser() {
    final home = _dir.split('/').take(3).join('/');
    String label(String path) => path.startsWith(home) ? '~${path.substring(home.length)}' : path;
    return Section(
      icon: Icons.folder_open_rounded,
      tint: HyprTheme.warning,
      title: label(_dir).isEmpty ? 'Desktop' : label(_dir),
      subtitle: '${_dirs.length} folders · ${_files.length} files',
      actions: [
        SmallIconButton(Icons.arrow_upward_rounded, tooltip: 'Parent folder', onPressed: _parent.isEmpty ? null : () => openDir(_parent)),
        SmallIconButton(
          _showHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
          tooltip: _showHidden ? 'Hide hidden files' : 'Show hidden files',
          color: _showHidden ? HyprTheme.accent : null,
          onPressed: _toggleHidden,
        ),
        SmallIconButton(Icons.lock_outline_rounded, tooltip: 'Lock', onPressed: () async {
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
              ('Documents', '~/Documents', Icons.description_rounded),
              ('Pictures', '~/Pictures', Icons.image_rounded),
            ])
              KeyChip(q.$1, icon: q.$3, mono: false, onTap: () => openDir(q.$2)),
          ]),
          const SizedBox(height: 8),
          if (_dirs.isEmpty && _files.isEmpty) const Hint('Folder is empty'),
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
                SmallIconButton(Icons.desktop_windows_rounded, tooltip: 'Open on PC', onPressed: () => s.api.openOnDesktop((f['path'] ?? '').toString())),
                SmallIconButton(Icons.download_rounded, tooltip: 'Save', onPressed: () => _download(f)),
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
