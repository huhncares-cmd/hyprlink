import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/hypr_models.dart';
import '../services/app_state.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// What lies on the PC clipboard, older entries, and the switches for automatic sync.
class ClipboardSection extends StatefulWidget {
  final AppState state;

  /// The page is on the screen: only then something new on the PC is loaded, pictures can be big.
  final bool active;

  const ClipboardSection({super.key, required this.state, this.active = true});

  @override
  State<ClipboardSection> createState() => ClipboardSectionState();
}

class ClipboardSectionState extends State<ClipboardSection> {
  static const _maxThumbCache = 16;

  List<Map<String, dynamic>> _clips = const [];

  /// What a paste on the PC would insert right now.
  Map<String, dynamic> _current = const {};
  final Map<String, Uint8List> _thumbCache = {};
  final Set<String> _thumbLoading = {};
  bool _expanded = false;
  bool _loading = false;

  /// The [AppState.clipboardSeq] the list belongs to.
  int _loadedSeq = -1;

  AppState get _s => widget.state;

  @override
  void initState() {
    super.initState();
    _s.addListener(_reloadIfNew);
    reload();
  }

  @override
  void didUpdateWidget(ClipboardSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _reloadIfNew();
  }

  @override
  void dispose() {
    _s.removeListener(_reloadIfNew);
    super.dispose();
  }

  void _reloadIfNew() {
    if (widget.active && _s.isOnline && !_loading && _s.clipboardSeq != _loadedSeq) reload();
  }

  Future<void> reload() async {
    final seq = _s.clipboardSeq;
    _loading = true;
    try {
      _show(await _s.api.fetchClipboard());
      _loadedSeq = seq;
    } catch (_) {
      // The next answer of the PC tries again.
    } finally {
      _loading = false;
    }
  }

  void _show(Map<String, dynamic> res) {
    if (!mounted || res['history'] is! List) return;
    final clips = jsonMaps(res['history']);
    final item = res['item'] is Map ? Map<String, dynamic>.from(res['item'] as Map) : const <String, dynamic>{};
    final text = (res['text'] ?? item['text'] ?? '').toString();
    final media = (item['media_id'] ?? '').toString();
    setState(() {
      _clips = clips;
      _current = clips.firstWhere(
        (c) => media.isNotEmpty ? c['media_id'] == media : text.isNotEmpty && c['text'] == text,
        orElse: () => clips.firstWhere((c) => c['id'] == _current['id'], orElse: () => clips.isEmpty ? const {} : clips.first),
      );
    });
    _prefetchVisibleThumbnails();
  }

  List<Map<String, dynamic>> get _older => _clips.where((c) => !identical(c, _current)).toList();

  void _prefetchVisibleThumbnails() {
    for (final c in [_current, ..._older.take(_expanded ? 15 : 2)]) {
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
      if (bytes == null || bytes.isEmpty) return; // tried again when the list is loaded again
      if (_thumbCache.length >= _maxThumbCache) {
        _thumbCache.remove(_thumbCache.keys.first);
      }
      setState(() => _thumbCache[mediaId] = bytes);
    } catch (_) {
      // Same here
    } finally {
      _thumbLoading.remove(mediaId);
    }
  }

  Future<void> _clipAction(String action, [String? id]) async {
    final res = await _s.api.clipboardAction(action, id);
    _show(res);
  }

  Future<void> _pullClipboard() async {
    try {
      final res = await _s.api.fetchClipboard();
      if (!mounted) return;
      _show(res);

      final item = res['item'] is Map ? Map<String, dynamic>.from(res['item'] as Map) : const <String, dynamic>{};
      final kind = (item['kind'] ?? 'text').toString();
      if ((kind == 'image' || kind == 'file') && (item['media_id'] ?? '').toString().isNotEmpty) {
        final mediaId = item['media_id'].toString();
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        await _copyMediaToPhone(
          mediaId: mediaId,
          filename: filename,
                    showDownloadingToast: true,
        );
        return;
      }

      final text = (res['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        toast(context, tr('The PC clipboard is empty'));
        return;
      }
      _s.rememberSyncedClip(text);
      final ok = await Native.setClipboard(text);
      if (!mounted) return;
      final preview = text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final short = preview.length > 36 ? '${preview.substring(0, 36)}…' : preview;
      toast(context, ok ? tr('Copied: {text}', {'text': short}) : tr("Couldn't copy"));
    } catch (e) {
      if (mounted) toast(context, tr("The PC isn't responding"));
    }
  }

  Future<void> _pushClipboard() async {
    try {
      final item = await Native.getClipboardItem();
      final kind = (item['kind'] ?? 'empty').toString();
      if (kind == 'image' || kind == 'file') {
        final bytes = item['bytes'];
        if (bytes is! Uint8List || bytes.isEmpty) {
          if (mounted) toast(context, tr('The phone clipboard is empty'));
          return;
        }
        final filename = (item['filename'] ?? (kind == 'image' ? 'clipboard.png' : 'clipboard.bin')).toString();
        final mime = (item['mime'] ?? 'application/octet-stream').toString();
        final sig = (item['sig'] ?? '').toString();
        if (sig.isNotEmpty) _s.rememberSyncedClip(sig);
        if (mounted) toast(context, tr('Sending {name}…', {'name': filename}));
        final res = await _s.api.sendClipboardMedia(filename, mime, bytes, notify: true);
        if (!mounted) return;
        await _applyHistoryOrReload(res);
        if (mounted) {
          toast(context, res['ok'] == true ? tr('{name} copied to the PC clipboard', {'name': filename}) : tr("Couldn't send: {error}", {'error': res['error'] ?? ''}));
        }
        return;
      }

      final text = (item['text'] ?? '').toString();
      if (text.trim().isEmpty) {
        if (mounted) toast(context, tr('The phone clipboard is empty'));
        return;
      }
      _s.rememberSyncedClip(text);
      final res = await _s.api.sendClipboard(text, notify: true);
      if (!mounted) return;
      await _applyHistoryOrReload(res);
      if (mounted) {
        toast(context, res['ok'] == true ? tr('Copied to the PC clipboard') : tr("Couldn't send: {error}", {'error': res['error'] ?? ''}));
      }
    } catch (e) {
      if (mounted) toast(context, tr("The PC isn't responding"));
    }
  }

  Future<void> _applyHistoryOrReload(Map<String, dynamic> res) async {
    if (res['history'] is List) return _show(res);
    await reload();
  }

  Future<void> _copyMediaToPhone({
    required String mediaId,
    required String filename,
    bool showDownloadingToast = false,
  }) async {
    Uint8List? bytes = _thumbCache[mediaId];
    if (bytes == null) {
      if (showDownloadingToast) toast(context, tr('Downloading {name}…', {'name': filename}));
      bytes = await _s.api.downloadClipboardMedia(mediaId);
      if (!mounted) return;
      if (bytes != null && bytes.isNotEmpty) {
        _thumbCache[mediaId] = bytes;
      }
    }
    if (bytes == null || bytes.isEmpty) {
      toast(context, showDownloadingToast ? tr("Couldn't load {name}", {'name': filename}) : tr('No longer available on the PC'));
      return;
    }
    _s.rememberSyncedClip('media:$mediaId');
    final ok = await Native.setClipboardMedia(filename, bytes, mediaId: mediaId);
    if (!mounted) return;
    final data = bytes;
    toast(context, ok ? tr('Copied: {text}', {'text': filename}) : tr("Couldn't copy"), action: tr('Open'), onAction: () => Native.openFileOnPhone(filename, data));
  }

  Future<void> _onTapHistoryItem(Map<String, dynamic> c) async {
    final kind = (c['kind'] ?? 'text').toString();
    final mediaId = (c['media_id'] ?? '').toString();
    if ((kind == 'image' || kind == 'file') && mediaId.isNotEmpty) {
      await _copyMediaToPhone(
        mediaId: mediaId,
        filename: (c['filename'] ?? 'clipboard.bin').toString(),
              );
      return;
    }
    final text = (c['text'] ?? '').toString();
    _s.rememberSyncedClip(text);
    await Native.setClipboard(text);
    await _s.api.sendClipboard(text, notify: false);
    if (mounted) toast(context, tr('Copied on both devices'));
  }

  void _showImagePreview(String mediaId, String filename, Uint8List bytes) {
    showSheet<void>(
      context,
      (ctx) => SheetBody(title: filename, children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: ColoredBox(
              color: ctx.c.surfaceContainerLowest,
              child: InteractiveViewer(minScale: 1, maxScale: 4, child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true)),
            ),
          ),
        ),
        const Gap(16),
        Row(children: [
          Expanded(
            child: Pill(tr('Open'), icon: Icons.open_in_new_rounded, height: 54, onTap: () {
              Navigator.pop(ctx);
              Native.openFileOnPhone(filename, bytes);
            }),
          ),
          const Gap(8),
          Expanded(
            child: Pill.main(tr('Copy'), icon: Icons.copy_rounded, height: 54, onTap: () {
              Navigator.pop(ctx);
              _copyMediaToPhone(mediaId: mediaId, filename: filename);
            }),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s,
      builder: (context, _) {
        final older = _older;
        final hidden = (older.length - 2).clamp(0, 13);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _currentCard(),
          if (older.isNotEmpty) const Gap(10),
          Group([
            for (final c in older.take(_expanded ? 15 : 2)) _historyRow(c),
            if (hidden > 0)
              GroupRow(
                _expanded ? tr('Show less') : tr('Show {n} more', {'n': hidden}),
                icon: _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                onTap: () {
                  setState(() => _expanded = !_expanded);
                  _prefetchVisibleThumbnails();
                },
              ),
          ]),
        ]);
      },
    );
  }

  static String _titleOf(Map<String, dynamic> c) => (c['filename'] ?? c['text'] ?? '').toString().trim();

  static bool _isMedia(Map<String, dynamic> c) => c['kind'] == 'image' || c['kind'] == 'file';

  Widget _currentCard() {
    final c = context.c;
    final ink = c.onPrimaryContainer;
    final empty = _current.isEmpty;
    final image = _thumbCache[(_current['media_id'] ?? '').toString()];
    return Material(
      color: c.primaryContainer,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(30),
      child: InkWell(
        onTap: empty ? null : () => _onTapHistoryItem(_current),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 40,
              child: Row(children: [
                Expanded(child: Txt(tr('PC clipboard'), 14, w: 550, color: ink)),
                if (!empty) _menu(_current, color: ink, all: true),
              ]),
            ),
            if (empty)
              Text(tr('Nothing copied yet'), style: flex(16, color: ink))
            else if (_isMedia(_current))
              Row(children: [
                _thumb(_current, 64),
                const Gap(14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Txt(_titleOf(_current), 16.5, w: 500, lines: 2, color: ink),
                    if (_current['size'] is num) Txt(formatBytes(_current['size'] as num), 13.5, color: ink),
                  ]),
                ),
                if (image != null) IconAction(Icons.zoom_out_map_rounded, tip: tr('Preview'), color: ink, onTap: () => _showImagePreview(_current['media_id'].toString(), _titleOf(_current), image)),
              ])
            else
              Text(_titleOf(_current), maxLines: 3, overflow: TextOverflow.ellipsis, style: mono(16, color: ink)),
            const Gap(16),
            Row(children: [
              Expanded(child: Pill.main(tr('From PC'), icon: Icons.download_rounded, onTap: _pullClipboard)),
              const Gap(8),
              Expanded(child: Pill(tr('To PC'), icon: Icons.upload_rounded, bg: c.surface, fg: c.onSurface, onTap: _pushClipboard)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _thumb(Map<String, dynamic> c, double size) {
    final id = (c['media_id'] ?? '').toString();
    final bytes = _thumbCache[id];
    final icon = Icon(c['kind'] == 'image' ? Icons.image_rounded : Icons.insert_drive_file_rounded, size: size * 0.5, color: context.c.onSecondaryContainer);
    return GestureDetector(
      onTap: c['kind'] == 'image' && bytes != null ? () => _showImagePreview(id, _titleOf(c), bytes) : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: SizedBox(
          width: size,
          height: size,
          child: ColoredBox(
            color: context.c.secondaryContainer,
            child: bytes == null ? icon : Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 200, gaplessPlayback: true, errorBuilder: (_, _, _) => icon),
          ),
        ),
      ),
    );
  }

  Widget _menu(Map<String, dynamic> clip, {Color? color, bool all = false}) => PopupMenuButton<String>(
        tooltip: tr('More options'),
        icon: Icon(Icons.more_horiz_rounded, color: color ?? context.c.onSurfaceVariant),
        onSelected: (a) => a == 'clear' ? _clipAction('clear') : _clipAction(a, clip['id'].toString()),
        itemBuilder: (_) => [
          menuItem(context, 'pin', clip['pinned'] == true ? tr('Unpin') : tr('Pin'), icon: Icons.push_pin_outlined),
          menuItem(context, 'delete', tr('Delete'), icon: Icons.delete_outline_rounded, danger: true),
          if (all) menuItem(context, 'clear', tr('Clear all'), icon: Icons.delete_sweep_rounded, danger: true),
        ],
      );

  Widget _historyRow(Map<String, dynamic> c) {
    final media = _isMedia(c);
    return GroupRow(
      _titleOf(c).replaceAll(RegExp(r'\s+'), ' '),
      sub: media && c['size'] is num ? '${c['kind'] == 'image' ? tr('Image') : tr('File')}, ${formatBytes(c['size'] as num)}' : null,
      leading: media
          ? _thumb(c, 40)
          : c['pinned'] == true
              ? Icon(Icons.push_pin_rounded, size: 20, color: context.c.primary)
              : null,
      trailing: _menu(c),
      onTap: () => _onTapHistoryItem(c),
    );
  }
}
