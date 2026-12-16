import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Shows a dialog to rename a chat session; returns true if the new title was saved.
Future<bool> showRenameSessionDialog(BuildContext context, AppState state, String id, String current) async {
  final ctrl = TextEditingController(text: current)
    ..selection = TextSelection(baseOffset: 0, extentOffset: current.length);
  final title = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Rename chat'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: 80,
        decoration: const InputDecoration(hintText: 'Title'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Save')),
      ],
    ),
  );
  ctrl.dispose();
  final trimmed = title?.trim() ?? '';
  if (trimmed.isEmpty || trimmed == current) return false;
  await state.sessionAction('rename', id: id, title: trimmed);
  return true;
}

/// Bottom sheet to search, switch, rename, and delete AI chat sessions.
class SessionsSheet extends StatefulWidget {
  final AppState state;
  const SessionsSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SessionsSheet(state: state),
      );

  @override
  State<SessionsSheet> createState() => _SessionsSheetState();
}

class _SessionsSheetState extends State<SessionsSheet> {
  List<ChatSessionInfo> _results = const [];
  String _query = '';
  Timer? _debounce;

  AppState get _s => widget.state;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () async {
      final q = raw.trim();
      final found = q.isEmpty ? <ChatSessionInfo>[] : await _s.api.searchSessions(q);
      if (!mounted) return;
      setState(() {
        _query = q;
        _results = found;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = _query.isEmpty ? _s.ai.sessions : _results;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 12),
        child: Column(children: [
          TextField(
            decoration: const InputDecoration(hintText: 'Search chats', prefixIcon: Icon(Icons.search_rounded, size: 20)),
            onChanged: _onSearchChanged,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: items.isEmpty
                ? Hint(_query.isEmpty ? 'No chats yet' : 'No matches')
                : ListView(children: [
                    for (final c in items)
                      ListTile(
                        selected: c.id == _s.ai.sessionId,
                        selectedTileColor: HyprTheme.bgElevated,
                        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: (c.match.isNotEmpty || c.preview.isNotEmpty)
                            ? Text(
                                c.match.isNotEmpty ? c.match : c.preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                              )
                            : null,
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          SmallIconButton(Icons.edit_outlined, tooltip: 'Rename', onPressed: () async {
                            if (!await showRenameSessionDialog(context, _s, c.id, c.title)) return;
                            final found = _query.isEmpty ? <ChatSessionInfo>[] : await _s.api.searchSessions(_query);
                            if (mounted) setState(() => _results = found);
                          }),
                          SmallIconButton(Icons.delete_outline_rounded, tooltip: 'Delete', onPressed: () async {
                            await _s.sessionAction('delete', id: c.id);
                            if (mounted) setState(() => _results = _results.where((e) => e.id != c.id).toList());
                          }),
                        ]),
                        onTap: () {
                          Navigator.pop(context);
                          if (c.id != _s.ai.sessionId) _s.sessionAction('switch', id: c.id);
                        },
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// Bottom sheet to pick the active AI provider & model or refresh models from the desktop.
class ModelsSheet extends StatefulWidget {
  final AppState state;
  const ModelsSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => ModelsSheet(state: state),
      );

  @override
  State<ModelsSheet> createState() => _ModelsSheetState();
}

class _ModelsSheetState extends State<ModelsSheet> {
  late String _provider = widget.state.ai.provider;
  bool _syncing = false;

  AppState get _s => widget.state;

  Future<void> _sync() async {
    setState(() => _syncing = true);
    try {
      _s.setAi(await _s.api.syncModels());
    } catch (_) {}
    if (mounted) setState(() => _syncing = false);
  }

  @override
  Widget build(BuildContext context) {
    final models = _s.ai.modelsFor(_provider);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final p in HyprTheme.providerLabels.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(p.value),
                        labelStyle: TextStyle(
                          fontWeight: _provider == p.key ? FontWeight.w700 : FontWeight.w500,
                          color: _provider == p.key ? HyprTheme.textPrimary : HyprTheme.textSecondary,
                        ),
                        selected: _provider == p.key,
                        showCheckmark: false,
                        color: WidgetStateProperty.resolveWith(
                          (st) => st.contains(WidgetState.selected) ? HyprTheme.accent.withValues(alpha: 0.32) : HyprTheme.bgElevated,
                        ),
                        side: BorderSide(color: _provider == p.key ? HyprTheme.accent : Colors.transparent),
                        onSelected: (_) => setState(() => _provider = p.key),
                      ),
                    ),
                ]),
              ),
            ),
            IconButton(
              onPressed: _syncing ? null : _sync,
              icon: Icon(Icons.sync_rounded, color: HyprTheme.textSecondary),
            ),
          ]),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(children: [
              for (final m in models)
                ListTile(
                  selected: _provider == _s.ai.provider && m['id'] == _s.ai.model,
                  selectedTileColor: HyprTheme.accent.withValues(alpha: 0.18),
                  selectedColor: HyprTheme.textPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: _provider == _s.ai.provider && m['id'] == _s.ai.model
                          ? HyprTheme.accent.withValues(alpha: 0.6)
                          : Colors.transparent,
                    ),
                  ),
                  title: Text(m['label'] ?? m['id']!, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: m['label'] != m['id']
                      ? Text(m['id']!, style: TextStyle(fontSize: 12, color: HyprTheme.textSecondary))
                      : null,
                  trailing: _provider == _s.ai.provider && m['id'] == _s.ai.model
                      ? Icon(Icons.radio_button_checked_rounded, color: HyprTheme.accent)
                      : null,
                  onTap: () {
                    Navigator.pop(context);
                    _s.updateConfig({'provider': _provider, 'model': m['id']});
                  },
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Bottom sheet to view, create, and delete Markdown memory notes in ~/ai-memory.
class MemorySheet extends StatefulWidget {
  final AppState state;
  const MemorySheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => MemorySheet(state: state),
      );

  @override
  State<MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<MemorySheet> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  List<Map<String, dynamic>> _memories = const [];

  AppState get _s => widget.state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await _s.api.fetchMemories();
    if (mounted) setState(() => _memories = list);
  }

  /// Returns true on success; otherwise explains why (e.g. locked Vault) in a toast.
  bool _accepted(Map<String, dynamic> res) {
    if (res['ok'] == true) return true;
    if (mounted) {
      toast(
        context,
        res['requires_vault'] == true
            ? 'Unlock the Vault to edit memory notes'
            : (res['error'] ?? 'Memory update failed').toString(),
      );
    }
    return false;
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) return;
    final res = await _s.api.saveMemory(_title.text.trim(), _body.text.trim());
    if (!_accepted(res)) return;
    _title.clear();
    _body.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Notes in ~/ai-memory that the assistant always remembers.',
              style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(children: [
              for (final m in _memories)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text((m['title'] ?? m['filename']).toString()),
                  subtitle: Text(
                    (m['content'] ?? '').toString(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: HyprTheme.textMuted),
                  ),
                  trailing: SmallIconButton(Icons.delete_outline_rounded, onPressed: () async {
                    if (_accepted(await _s.api.deleteMemory((m['filename'] ?? '').toString()))) await _load();
                  }),
                ),
            ]),
          ),
          TextField(controller: _title, decoration: const InputDecoration(hintText: 'Topic')),
          const SizedBox(height: 6),
          TextField(controller: _body, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Content (Markdown)')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ]),
      ),
    );
  }
}
