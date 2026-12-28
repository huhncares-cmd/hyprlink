import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/hypr_models.dart';
import '../../services/app_state.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/clipboard_section.dart';
import '../../widgets/pc_pill.dart';
import '../../widgets/share_sheet.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Clipboard, sending files to the PC, and the files in the home folder of the PC.
class FilesTab extends StatefulWidget {
  final AppState state;

  /// The page is on the screen.
  final bool active;
  const FilesTab({super.key, required this.state, this.active = true});

  @override
  State<FilesTab> createState() => FilesTabState();
}

class FilesTabState extends State<FilesTab> {
  final _clipboardKey = GlobalKey<ClipboardSectionState>();
  String _dir = '~';
  String _parent = '';
  List<Map<String, dynamic>> _dirs = const [];
  List<Map<String, dynamic>> _files = const [];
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

  /// Pick first, then the same sheet as when another app shares a file: name, "Open on the PC", send.
  Future<void> _sendFile() async {
    final file = await Native.pickFile();
    if (file == null || !mounted) return;
    await ShareToDesktopSheet.show(context, s, filename: file.name, bytes: file.bytes);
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
    toast(context, tr('Opening {name}…', {'name': name}));
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, tr("Couldn't load the file"));
    final opened = await Native.openFileOnPhone(name, bytes);
    if (!mounted) return;
    if (!opened) {
      final saved = await Native.saveToDownloads(name, bytes);
      if (mounted) toast(context, tr('No app can open this file. Saved: {path}', {'path': saved ?? name}));
    }
  }

  Future<void> _download(Map<String, dynamic> f) async {
    final name = (f['name'] ?? 'file').toString();
    toast(context, tr('Downloading {name}…', {'name': name}));
    final bytes = await s.api.downloadFile((f['path'] ?? '').toString());
    if (!mounted) return;
    if (bytes == null) return toast(context, tr("Couldn't load the file"));
    final saved = await Native.saveToDownloads(name, bytes);
    if (!mounted) return;
    toast(context, tr('Saved: {path}', {'path': saved ?? name}), action: tr('Open'), onAction: () => Native.openFileOnPhone(name, bytes));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final clipLocked = s.moduleVaultLocked('clipboard');
        final filesLocked = s.moduleVaultLocked('files');
        final showFiles = s.moduleEnabled('files') && !filesLocked;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageTop(tr('Files'), trailing: topActions(s)),
          Expanded(
            child: Stack(children: [
              Positioned.fill(
                child: RefreshIndicator(
                  onRefresh: () async {
                    if (s.moduleEnabled('clipboard') && !clipLocked) await _clipboardKey.currentState?.reload();
                    if (showFiles) await openDir(_dir);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 0, 16, showFiles ? 94 : 16),
                    children: [
                      if (s.moduleEnabled('clipboard') && !clipLocked) ClipboardSection(key: _clipboardKey, state: s, active: widget.active),
                      if (clipLocked || filesLocked) ...[
                        const Gap(10),
                        VaultGate(
                          state: s,
                          purpose: tr('Your fingerprint is needed for: {name}.', {'name': [if (clipLocked) tr('Clipboard'), if (filesLocked) tr('Files')].join(', ')}),
                          child: const SizedBox.shrink(),
                        ),
                      ],
                      if (showFiles) ..._browser(),
                    ],
                  ),
                ),
              ),
              if (showFiles)
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Material(
                    color: context.c.primary,
                    elevation: 3,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _sendFile,
                      child: Container(
                        height: 62,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.upload_file_rounded, color: context.c.onPrimary),
                          const Gap(10),
                          Txt(tr('Send file'), 16, w: 600, color: context.c.onPrimary),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ]);
      },
    );
  }

  static const _places = [
    ('Home folder', '~', Icons.home_rounded),
    ('Downloads', '~/Downloads', Icons.download_rounded),
    ('From this phone', '~/Downloads/HyprLink', Icons.smartphone_rounded),
    ('Documents', '~/Documents', Icons.description_rounded),
    ('Pictures', '~/Pictures', Icons.image_rounded),
  ];

  Future<void> _choosePlace() => showSheet<void>(
        context,
        (ctx) => SheetBody(title: tr('Go to'), children: [
          Group([
            for (final p in _places)
              GroupRow(tr(p.$1), icon: p.$3, onTap: () {
                Navigator.pop(ctx);
                openDir(p.$2);
              }),
          ]),
        ]),
      );

  List<Widget> _browser() {
    final home = _dir.split('/').take(3).join('/');
    final title = _dir == '~' || _dir == home ? tr('Home folder') : (_dir.startsWith('$home/') ? _dir.substring(home.length + 1) : _dir);
    return [
      Heading(title, onTap: _choosePlace, trailing: [
        IconAction(_showHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded, tip: _showHidden ? tr('Hide hidden files') : tr('Show hidden files'), onTap: _toggleHidden),
        if (s.vaultOpen) IconAction(Icons.lock_open_rounded, tip: tr('Lock'), onTap: s.lockVault),
        IconAction(Icons.arrow_upward_rounded, tip: tr('Up one folder'), onTap: _parent.isEmpty ? null : () => openDir(_parent)),
      ]),
      if (_dirs.isEmpty && _files.isEmpty)
        Group([GroupRow(tr('This folder is empty'), icon: Icons.folder_open_rounded)])
      else
        Group([
          for (final d in _dirs) GroupRow((d['name'] ?? '').toString(), icon: Icons.folder_rounded, minHeight: 54, onTap: () => openDir((d['path'] ?? '').toString())),
          for (final f in _files)
            GroupRow(
              (f['name'] ?? '').toString(),
              sub: formatBytes((f['size'] as num?) ?? 0),
              icon: _fileIcon((f['name'] ?? '').toString()),
              onTap: () => _openOnPhone(f),
              trailing: PopupMenuButton<String>(
                tooltip: tr('More options'),
                icon: Icon(Icons.more_horiz_rounded, color: context.c.onSurfaceVariant),
                onSelected: (a) => switch (a) { 'pc' => s.api.openOnDesktop((f['path'] ?? '').toString()), 'save' => _download(f), _ => _openOnPhone(f) },
                itemBuilder: (_) => [
                  menuItem(context, 'open', tr('Open on phone'), icon: Icons.smartphone_rounded),
                  menuItem(context, 'pc', tr('Open on PC'), icon: Icons.computer_rounded),
                  menuItem(context, 'save', tr('Save to phone'), icon: Icons.download_rounded),
                ],
              ),
            ),
        ]),
    ];
  }

  static IconData _fileIcon(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (const ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'heic'].contains(ext)) return Icons.image_rounded;
    if (const ['mp4', 'mkv', 'webm', 'mov', 'avi'].contains(ext)) return Icons.movie_rounded;
    if (const ['mp3', 'flac', 'wav', 'ogg', 'm4a', 'opus'].contains(ext)) return Icons.audiotrack_rounded;
    if (const ['pdf'].contains(ext)) return Icons.picture_as_pdf_rounded;
    if (const ['zip', 'tar', 'gz', 'xz', 'zst', '7z', 'rar'].contains(ext)) return Icons.inventory_2_rounded;
    if (const ['py', 'dart', 'js', 'ts', 'kt', 'c', 'cpp', 'h', 'hpp', 'rs', 'go', 'java', 'sh', 'lua', 'qml', 'json', 'yaml', 'toml'].contains(ext)) {
      return Icons.code_rounded;
    }
    if (const ['txt', 'md', 'log', 'csv', 'doc', 'docx', 'odt'].contains(ext)) return Icons.article_rounded;
    return Icons.insert_drive_file_rounded;
  }
}
