import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/hypr_models.dart';
import '../services/app_state.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Bidirectional desktop/phone clipboard sync controls and desktop clipboard history.
class ClipboardSection extends StatefulWidget {
  final AppState state;

  const ClipboardSection({super.key, required this.state});

  @override
  State<ClipboardSection> createState() => ClipboardSectionState();
}

class ClipboardSectionState extends State<ClipboardSection> {
  static const _maxThumbCache = 16;

  List<Map<String, dynamic>> _clips = const [];
  final Map<String, Uint8List?> _thumbCache = {};
  final Set<String> _thumbLoading = {};
  bool _expanded = false;

  AppState get _s => widget.state;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final res = await _s.api.fetchClipboard();
      if (mounted) {
        setState(() => _clips = jsonMaps(res['history']));
        _prefetchVisibleThumbnails();
      }
    } catch (_) {}
  }

  void _prefetchVisibleThumbnails() {
    for (final c in _clips.take(_expanded ? 15 : 3)) {
      if (c['kind'] != 'image') continue;
      final mediaId = (c['media_id'] ?? '').toString();
      if (mediaId.isEmpty || _thumbCache.containsKey(mediaId) || _thumbLoading.contains(mediaId)) continue;
      unawaited(_loadThumbnail(mediaId));
    }
  }

  Future<void> _loadThumbnail(String mediaId) async {
    _thumbLoading.add(mediaId);
    try {
      final bytes = await _s.api.downloadClipboardMedia(mediaId);
      if (!mounted) return;
      if (_thumbCache.length >= _maxThumbCache) {
        _thumbCache.remove(_thumbCache.keys.first);
      }
      setState(() => _thumbCache[mediaId] = (bytes != null && bytes.isNotEmpty) ? bytes : null);
    } catch (_) {
      if (mounted) setState(() => _thumbCache[mediaId] = null);
    } finally {
      _thumbLoading.remove(mediaId);
    }
  }

  Future<void> _clipAction(String action, [String? id]) async {
    final res = await _s.api.clipboardAction(action, id);
    if (mounted && res['history'] is List) {
      setState(() => _clips = jsonMaps(res['history']));
      _prefetchVisibleThumbnails();
    }
  }

  Future<void> _pullClipboard() async {
    try {
      final res = await _s.api.fetchClipboard();
      if (!mounted) return;
      if (res['history'] is List) {
        setState(() => _clips = jsonMaps(res['history']));
        _prefetchVisibleThumbnails();
      }

      final item = res['item'] is Map ? Map<String, dynamic>.from(res['item'] as Map) : const <String, dynamic>{};
      final kind = (item['kind'] ?? 'text').toString();
      if ((kind == 'image' || kind == 'file') && (item['media_id'] ?? '').toString().isNotEmpty) {
        final mediaId = item['media_id'].toString();
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        await _copyMediaToPhone(
          mediaId: mediaId,
          filename: filename,
          labelPrefix: '${kind == 'image' ? 'Image' : 'File'} copied to clipboard',
          showDownloadingToast: true,
        );
        return;
      }

      final text = (res['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        toast(context, 'Desktop clipboard is empty');
        return;
      }
      _s.rememberSyncedClip(text);
      final ok = await Native.setClipboard(text);
      if (!mounted) return;
      final preview = text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final short = preview.length > 36 ? '${preview.substring(0, 36)}…' : preview;
      toast(context, ok ? 'Copied: "$short"' : 'Could not copy to clipboard');
    } catch (e) {
      if (mounted) toast(context, 'Fetch error: $e');
    }
  }

  Future<void> _pushClipboard() async {
    try {
      final item = await Native.getClipboardItem();
      final kind = (item['kind'] ?? 'empty').toString();
      if (kind == 'image' || kind == 'file') {
        final bytes = item['bytes'];
        if (bytes is! Uint8List || bytes.isEmpty) {
          if (mounted) toast(context, 'Phone clipboard is empty');
          return;
        }
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        final mime = (item['mime'] ?? 'application/octet-stream').toString();
        final sig = (item['sig'] ?? '').toString();
        if (sig.isNotEmpty) _s.rememberSyncedClip(sig);
        if (mounted) toast(context, 'Sending "$filename"…');
        final res = await _s.api.sendClipboardMedia(filename, mime, bytes, notify: true);
        if (!mounted) return;
        await _applyHistoryOrReload(res);
        if (mounted) {
          toast(context, res['ok'] == true ? '"$filename" in PC clipboard (Ctrl+V)' : 'Send failed: ${res['error'] ?? ''}');
        }
        return;
      }

      final text = (item['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        if (mounted) toast(context, 'Phone clipboard is empty');
        return;
      }
      _s.rememberSyncedClip(text);
      final res = await _s.api.sendClipboard(text, notify: true);
      if (!mounted) return;
      await _applyHistoryOrReload(res);
      if (mounted) {
        toast(context, res['ok'] == true ? 'Sent to PC' : 'Send failed: ${res['error'] ?? ''}');
      }
    } catch (e) {
      if (mounted) toast(context, 'Send error: $e');
    }
  }

  Future<void> _applyHistoryOrReload(Map<String, dynamic> res) async {
    if (res['history'] is List) {
      setState(() => _clips = jsonMaps(res['history']));
      _prefetchVisibleThumbnails();
    } else {
      await reload();
    }
  }

  Future<void> _copyMediaToPhone({
    required String mediaId,
    required String filename,
    required String labelPrefix,
    bool showDownloadingToast = false,
  }) async {
    Uint8List? bytes = _thumbCache[mediaId];
    if (bytes == null) {
      if (showDownloadingToast) toast(context, 'Downloading "$filename"…');
      bytes = await _s.api.downloadClipboardMedia(mediaId);
      if (!mounted) return;
      if (bytes != null && bytes.isNotEmpty) {
        _thumbCache[mediaId] = bytes;
      }
    }
    if (bytes == null || bytes.isEmpty) {
      toast(context, showDownloadingToast ? 'Could not download "$filename"' : 'Media no longer cached');
      return;
    }
    _s.rememberSyncedClip('media:$mediaId');
    final ok = await Native.setClipboardMedia(filename, bytes, mediaId: mediaId);
    if (!mounted) return;
    final data = bytes;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(ok ? '$labelPrefix: $filename' : 'Copy failed'),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => Native.openFileOnPhone(filename, data),
        ),
      ));
  }

  Future<void> _onTapHistoryItem(Map<String, dynamic> c) async {
    final kind = (c['kind'] ?? 'text').toString();
    final mediaId = (c['media_id'] ?? '').toString();
    if ((kind == 'image' || kind == 'file') && mediaId.isNotEmpty) {
      await _copyMediaToPhone(
        mediaId: mediaId,
        filename: (c['filename'] ?? 'clipboard.bin').toString(),
        labelPrefix: 'Copied to clipboard',
      );
      return;
    }
    final text = (c['text'] ?? '').toString();
    _s.rememberSyncedClip(text);
    await Native.setClipboard(text);
    await _s.api.sendClipboard(text, notify: false);
    if (mounted) toast(context, 'Copied (phone & PC)');
  }

  void _showImagePreview(String mediaId, String filename, Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: HyprTheme.bgSurface,
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(children: [
                Expanded(
                  child: Text(
                    filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary),
                  ),
                ),
                SmallIconButton(Icons.close_rounded, tooltip: 'Close', onPressed: () => Navigator.pop(ctx)),
              ]),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.58),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    color: HyprTheme.bgBase,
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 4,
                      child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      Native.openFileOnPhone(filename, bytes);
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Open'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _copyMediaToPhone(mediaId: mediaId, filename: filename, labelPrefix: 'Copied to clipboard');
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy'),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s,
      builder: (context, _) => Section(
        icon: Icons.content_paste_rounded,
        title: 'Clipboard',
        subtitle: _s.autoClipboardSync
            ? (_s.autoClipboardMediaSync ? 'Auto-sync: text & images on' : 'Auto-sync: text · images manual')
            : (_s.autoClipboardMediaSync ? 'Auto-sync: images only' : 'Manual · tap copies to both'),
        actions: [
          if (_clips.isNotEmpty) SmallIconButton(Icons.clear_all_rounded, tooltip: 'Clear', onPressed: () => _clipAction('clear')),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(spacing: 8, runSpacing: 6, children: [
              OptionChip(
                label: 'Auto text',
                icon: Icons.sync_rounded,
                selected: _s.autoClipboardSync,
                onChanged: _s.setAutoClipboardSync,
              ),
              OptionChip(
                label: 'Auto images',
                icon: Icons.image_outlined,
                selected: _s.autoClipboardMediaSync,
                onChanged: _s.setAutoClipboardMediaSync,
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: _pullClipboard,
                  icon: Icon(Icons.download_rounded, size: 18, color: HyprTheme.accent),
                  label: const Text('From PC'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  onPressed: _pushClipboard,
                  icon: Icon(Icons.upload_rounded, size: 18, color: HyprTheme.accent),
                  label: const Text('To PC'),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            for (final c in _clips.take(_expanded ? 15 : 3)) _historyTile(c),
            if (_clips.length > 3)
              Center(
                child: TextButton.icon(
                  onPressed: () {
                    setState(() => _expanded = !_expanded);
                    _prefetchVisibleThumbnails();
                  },
                  icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                  label: Text(_expanded ? 'Show less' : 'Show ${(_clips.length - 3).clamp(0, 12)} more'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _leadingWidget(Map<String, dynamic> c, bool isPinned, String kind, bool isMedia) {
    final mediaId = (c['media_id'] ?? '').toString();
    if (kind == 'image' && mediaId.isNotEmpty) {
      final bytes = _thumbCache[mediaId];
      if (bytes != null) {
        final filename = (c['filename'] ?? 'clipboard.png').toString();
        return GestureDetector(
          onTap: () => _showImagePreview(mediaId, filename, bytes),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 38,
                  height: 38,
                  color: HyprTheme.bgElevated,
                  child: Image.memory(
                    bytes,
                    width: 38,
                    height: 38,
                    fit: BoxFit.cover,
                    cacheWidth: 120,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => Icon(Icons.image_outlined, size: 18, color: HyprTheme.accentCyan),
                  ),
                ),
              ),
              if (isPinned)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(color: HyprTheme.bgSurface, shape: BoxShape.circle),
                    child: Icon(Icons.push_pin_rounded, size: 11, color: HyprTheme.accent),
                  ),
                ),
            ],
          ),
        );
      }
    }
    return Icon(
      isPinned
          ? Icons.push_pin_rounded
          : kind == 'image'
              ? Icons.image_outlined
              : kind == 'file'
                  ? Icons.insert_drive_file_outlined
                  : Icons.notes_rounded,
      size: 18,
      color: isPinned ? HyprTheme.accent : (isMedia ? HyprTheme.accentCyan : HyprTheme.textMuted),
    );
  }

  Widget _historyTile(Map<String, dynamic> c) {
    final isPinned = c['pinned'] == true;
    final kind = (c['kind'] ?? 'text').toString();
    final isMedia = kind == 'image' || kind == 'file';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 4),
      leading: _leadingWidget(c, isPinned, kind, isMedia),
      minLeadingWidth: 18,
      title: Text(
        (c['filename'] ?? c['text'] ?? '').toString().replaceAll(RegExp(r'\s+'), ' '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: isMedia && c['size'] is num
          ? Text('${kind == 'image' ? 'Image' : 'File'} · ${formatBytes(c['size'] as num)}',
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
              Text(isPinned ? 'Unpin' : 'Pin'),
            ]),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Row(children: [
              Icon(Icons.delete_outline_rounded, size: 18, color: HyprTheme.danger),
              const SizedBox(width: 12),
              Text('Delete', style: TextStyle(color: HyprTheme.danger)),
            ]),
          ),
        ],
      ),
      onTap: () => _onTapHistoryItem(c),
    );
  }
}
