import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';
import 'vault_gate.dart';

const assistantLocked = 'Your PC asks for your fingerprint before it shows the chats and what the assistant remembers.';

/// The PC can lock itself while a sheet is open. Then the sheet asks for the fingerprint, too, instead
/// of looking empty. Afterwards [builder] makes the content anew.
class _Unlocked extends StatelessWidget {
  final AppState state;
  final String title;
  final WidgetBuilder builder;
  const _Unlocked(this.state, this.title, this.builder);

  static Future<void> show(BuildContext context, AppState state, String title, WidgetBuilder builder) =>
      showSheet<void>(context, (_) => _Unlocked(state, title, builder));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => state.moduleVaultLocked('ai')
            ? SheetBody(title: title, children: [VaultGate(state: state, purpose: assistantLocked, child: const SizedBox.shrink())])
            : builder(context),
      );
}

/// The model that answers; opens the list of all models.
Widget modelRow(BuildContext context, AppState s) => GroupRow(
      s.ai.model.isEmpty ? 'Choose a model' : s.ai.modelLabel,
      sub: AppState.providerLabel(s.ai.provider),
      icon: Icons.tune_rounded,
      chevron: true,
      onTap: () => ModelsSheet.show(context, s),
    );

/// Asks for a new chat title; returns true if it was saved.
Future<bool> showRenameSessionDialog(BuildContext context, AppState state, String id, String current) async {
  final ctrl = TextEditingController(text: current)
    ..selection = TextSelection(baseOffset: 0, extentOffset: current.length);
  final title = await showSheet<String>(
    context,
    (ctx) => SheetBody(title: 'Rename the chat', children: [
      Field(controller: ctrl, hint: 'Title', autofocus: true, maxLength: 80, onSubmitted: (v) => Navigator.pop(ctx, v)),
      const Gap(16),
      Pill.main('Save', height: 54, size: 16, onTap: () => Navigator.pop(ctx, ctrl.text)),
    ]),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
  final trimmed = title?.trim() ?? '';
  if (trimmed.isEmpty || trimmed == current) return false;
  await state.sessionAction('rename', id: id, title: trimmed);
  return true;
}

/// All chats: search, switch, rename, delete, and the model that answers.
class SessionsSheet extends StatefulWidget {
  final AppState state;
  const SessionsSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => _Unlocked.show(context, state, 'Chats', (_) => SessionsSheet(state: state));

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
    return SheetBody(title: 'Chats', children: [
      Field(hint: 'Search', icon: Icons.search_rounded, onChanged: _onSearchChanged),
      const Gap(12),
      if (items.isEmpty) Hint(_query.isNotEmpty ? 'Nothing found' : _s.aiLocked ? 'Loading' : 'No chats yet'),
      if (items.isNotEmpty)
        Group([
          for (final chat in items)
            GroupRow(
              chat.title,
              sub: chat.match.isNotEmpty ? chat.match : chat.preview,
              selected: chat.id == _s.ai.sessionId,
              trailing: PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz_rounded, color: context.c.onSurfaceVariant),
                onSelected: (a) => a == 'rename' ? _rename(chat) : _delete(chat),
                itemBuilder: (_) => [
                  menuItem(context, 'rename', 'Rename', icon: Icons.edit_rounded),
                  menuItem(context, 'delete', 'Delete', icon: Icons.delete_outline_rounded, danger: true),
                ],
              ),
              onTap: () {
                Navigator.pop(context);
                if (chat.id != _s.ai.sessionId) _s.sessionAction('switch', id: chat.id);
              },
            ),
        ]),
      const Heading('Answers come from'),
      Group([modelRow(context, _s)]),
    ]);
  }

  Future<void> _rename(ChatSessionInfo chat) async {
    if (!await showRenameSessionDialog(context, _s, chat.id, chat.title)) return;
    final found = _query.isEmpty ? <ChatSessionInfo>[] : await _s.api.searchSessions(_query);
    if (mounted) setState(() => _results = found);
  }

  Future<void> _delete(ChatSessionInfo chat) async {
    if (!await confirm(context, title: 'Delete this chat?', text: chat.title, action: 'Delete')) return;
    await _s.sessionAction('delete', id: chat.id);
    if (mounted) setState(() => _results = _results.where((e) => e.id != chat.id).toList());
  }
}

/// Provider and model; the list comes from the PC.
class ModelsSheet extends StatefulWidget {
  final AppState state;
  const ModelsSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => _Unlocked.show(context, state, 'Model', (_) => ModelsSheet(state: state));

  @override
  State<ModelsSheet> createState() => _ModelsSheetState();
}

class _ModelsSheetState extends State<ModelsSheet> {
  String? _picked;
  bool _syncing = false;

  AppState get _s => widget.state;

  Future<void> _sync() async {
    setState(() => _syncing = true);
    await _s.syncModels();
    if (mounted) setState(() => _syncing = false);
  }

  @override
  Widget build(BuildContext context) {
    final provider = _picked ?? _s.ai.provider;
    final models = _s.ai.modelsFor(provider);
    const providers = HyprTheme.providerLabels;
    return SheetBody(
      title: 'Model',
      trailing: [
        if (_syncing)
          const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)))
        else
          IconAction(Icons.sync_rounded, tip: 'Load the list again', onTap: _sync),
      ],
      children: [
        Segments(
          [for (final p in providers.values) (null, p.replaceFirst(' API', ''))],
          selected: providers.keys.toList().indexOf(provider),
          size: 14,
          onTap: (i) => setState(() => _picked = providers.keys.elementAt(i)),
        ),
        const Gap(12),
        if (models.isEmpty) Hint(_s.aiLocked ? 'Loading' : 'No models here. Set this provider up in HyprLink on the PC.'),
        if (models.isNotEmpty)
          Group([
            for (final m in models)
              GroupRow(
                m['label'] ?? m['id']!,
                sub: m['label'] != m['id'] ? m['id'] : null,
                selected: provider == _s.ai.provider && m['id'] == _s.ai.model,
                onTap: () {
                  Navigator.pop(context);
                  _s.updateConfig({'provider': provider, 'model': m['id']});
                },
              ),
          ]),
      ],
    );
  }
}

/// Notes in ~/ai-memory that the assistant always knows: read, add, delete.
class MemorySheet extends StatefulWidget {
  final AppState state;
  const MemorySheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => _Unlocked.show(context, state, 'What it remembers', (_) => MemorySheet(state: state));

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
            ? 'Unlock first to change the notes'
            : (res['error'] ?? 'Not saved').toString(),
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
    return SheetBody(title: 'What it remembers', sub: 'Notes in ~/ai-memory on the PC', children: [
      if (_memories.isEmpty) const Hint('Nothing yet. Add what the assistant should always know.'),
      if (_memories.isNotEmpty)
        Group([
          for (final m in _memories)
            GroupRow(
              (m['title'] ?? m['filename']).toString(),
              sub: (m['content'] ?? '').toString().trim(),
              subLines: 3,
              trailing: IconAction(Icons.delete_outline_rounded, tip: 'Delete', onTap: () => _delete(m)),
            ),
        ]),
      const Heading('Add a note'),
      Field(controller: _title, hint: 'Topic', action: TextInputAction.next),
      const Gap(8),
      Field(controller: _body, hint: 'What it should know', maxLines: 5),
      const Gap(12),
      Pill.main('Save', height: 54, size: 16, onTap: _save),
    ]);
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    if (!await confirm(context, title: 'Delete this note?', text: (m['title'] ?? m['filename']).toString(), action: 'Delete')) return;
    if (_accepted(await _s.api.deleteMemory((m['filename'] ?? '').toString()))) await _load();
  }
}
