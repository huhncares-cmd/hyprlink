import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/hypr_api_client.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/markdown_message_view.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Chat with the desktop assistant (same sessions as the Quickshell sidebar).
class AssistantTab extends StatefulWidget {
  final AppState state;
  final ValueChanged<String> onRunInShell;
  const AssistantTab({super.key, required this.state, required this.onRunInShell});

  @override
  State<AssistantTab> createState() => _AssistantTabState();
}

class _AssistantTabState extends State<AssistantTab> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  int _lastCount = 0;

  AppState get s => widget.state;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _maybeScroll(int count) {
    if (count == _lastCount) return;
    _lastCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  void _send() {
    final text = _input.text;
    _input.clear();
    s.send(text);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (!s.vaultOpen) {
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            VaultGate(
              state: s,
              purpose: 'Der Assistent sieht deinen Bildschirm und kann Befehle ausführen – Chats und Gedächtnis sind deshalb geschützt.',
              child: const SizedBox.shrink(),
            ),
          ]);
        }
        final ai = s.ai;
        _maybeScroll(ai.history.length + (ai.history.isNotEmpty ? ai.history.last.text.length ~/ 200 : 0));
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _showSessions,
                  onLongPress: ai.sessionId.isEmpty ? null : () => _renameSession(ai.sessionId, ai.sessionTitle),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(children: [
                      Icon(Icons.forum_rounded, size: 18, color: HyprTheme.accent),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(ai.sessionTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                      ),
                      Icon(Icons.expand_more_rounded, size: 18, color: HyprTheme.textMuted),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Material(
                color: HyprTheme.accent.withValues(alpha: 0.14),
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: _showModels,
                  child: Container(
                    height: 32,
                    constraints: const BoxConstraints(maxWidth: 130),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.auto_awesome_rounded, size: 14, color: HyprTheme.accent),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(ai.model.isEmpty ? 'Modell' : ai.model,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, height: 1.0, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                      ),
                    ]),
                  ),
                ),
              ),
              SmallIconButton(Icons.psychology_outlined, tooltip: 'Gedächtnis', onPressed: _showMemory),
              SmallIconButton(Icons.add_comment_rounded, color: HyprTheme.accent, tooltip: 'Neuer Chat', onPressed: () => s.sessionAction('new')),
            ]),
          ),
          Expanded(
            child: ai.history.isEmpty
                ? _empty()
                : ListView.separated(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    itemCount: ai.history.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 18),
                    itemBuilder: (_, i) => _message(ai.history[i], live: i == ai.history.length - 1 && s.busy),
                  ),
          ),
          if (s.busy && s.liveStatus.isNotEmpty && (ai.history.isEmpty || !ai.history.last.streaming))
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Row(children: [
                const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                const SizedBox(width: 10),
                Expanded(child: Text(s.liveStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted))),
              ]),
            ),
          _composer(ai),
        ]);
      },
    );
  }

  Widget _empty() {
    Widget suggestion(IconData icon, String q) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: HyprTheme.bgSurface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => s.send(q),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  Icon(icon, size: 18, color: HyprTheme.accent),
                  const SizedBox(width: 12),
                  Expanded(child: Text(q, style: TextStyle(fontSize: 13.5, height: 1.2, color: HyprTheme.textPrimary))),
                  Icon(Icons.north_east_rounded, size: 16, color: HyprTheme.textMuted),
                ]),
              ),
            ),
          ),
        );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconBadge(Icons.auto_awesome_rounded, size: 56),
          const SizedBox(height: 14),
          Text('Wobei kann ich helfen?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
          const SizedBox(height: 6),
          Text('Der Assistent läuft auf deinem Desktop und kann dort Befehle ausführen.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
          const SizedBox(height: 20),
          suggestion(Icons.monitor_rounded, 'Was ist gerade auf meinem Bildschirm?'),
          suggestion(Icons.storage_rounded, 'Zeig Speicherplatz und Top-Prozesse'),
          suggestion(Icons.window_rounded, 'Liste alle offenen Fenster auf'),
        ]),
      ),
    );
  }

  Widget _message(ChatMessageItem m, {required bool live}) {
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: HyprTheme.accent.withValues(alpha: 0.18),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18), topRight: Radius.circular(18), bottomLeft: Radius.circular(18), bottomRight: Radius.circular(6)),
          ),
          child: SelectableText(m.text, style: TextStyle(fontSize: 14.5, height: 1.4, color: HyprTheme.textPrimary)),
        ),
      );
    }
    final details = m.steps.length + m.actions.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (details > 0 || m.thinking.isNotEmpty)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              dense: true,
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(left: 4, bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(
                live && s.liveStatus.isNotEmpty
                    ? s.liveStatus
                    : [
                        if (m.thinking.isNotEmpty) 'Überlegungen',
                        if (m.steps.isNotEmpty) '${m.steps.length} Schritte',
                        if (m.actions.isNotEmpty) '${m.actions.length} Befehle',
                      ].join(' · '),
                style: TextStyle(fontSize: 12.5, color: HyprTheme.textMuted),
              ),
              children: [
                if (m.thinking.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(m.thinking, style: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: HyprTheme.textMuted)),
                  ),
                for (final a in m.actions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText(
                      '\$ ${a['command'] ?? ''}${(a['output'] ?? '').toString().isNotEmpty ? '\n${a['output']}' : ''}',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: HyprTheme.textSecondary),
                    ),
                  ),
                if (m.actions.isEmpty)
                  for (final st in m.steps) Text(st.title, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              ],
            ),
          ),
        if (m.text.trim().isNotEmpty)
          GestureDetector(
            onLongPress: () {
              Clipboard.setData(ClipboardData(text: m.text));
              toast(context, 'Antwort kopiert');
            },
            child: MarkdownMessageView(text: m.text, onRunCommand: widget.onRunInShell),
          ),
      ],
    );
  }

  Widget _composer(HyprAiState ai) {
    void toggle(String key, bool v) => s.updateConfig({key: v, if (key == 'attach_screenshot' && v) 'screen_context': true});
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 0),
        decoration: BoxDecoration(
          color: HyprTheme.bgSurface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: HyprTheme.borderSubtle.withValues(alpha: 0.7)),
        ),
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: 'Nachricht',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 4),
              child: GestureDetector(
                onLongPress: s.busy
                    ? null
                    : () async {
                        HapticFeedback.mediumImpact();
                        final spoken = await Native.voiceRecognize();
                        if (!mounted || spoken == null) return;
                        setState(() {
                          _input.text = _input.text.isEmpty ? spoken : '${_input.text} $spoken';
                        });
                      },
                child: IconButton(
                  tooltip: 'Spracheingabe (Halten: nur einfügen)',
                  style: IconButton.styleFrom(
                    backgroundColor: HyprTheme.bgElevated,
                    foregroundColor: HyprTheme.accentCyan,
                    fixedSize: const Size(40, 40),
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: s.busy
                      ? null
                      : () async {
                          HapticFeedback.selectionClick();
                          final spoken = await Native.voiceRecognize();
                          if (!mounted || spoken == null) return;
                          s.send(spoken);
                        },
                  icon: const Icon(Icons.mic_rounded, size: 20),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4, right: 2),
              child: IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: HyprTheme.accent,
                  foregroundColor: HyprTheme.bgBase,
                  disabledBackgroundColor: HyprTheme.bgElevated,
                  fixedSize: const Size(40, 40),
                ),
                padding: EdgeInsets.zero,
                onPressed: s.busy ? null : _send,
                icon: s.busy
                    ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: HyprTheme.accent))
                    : const Icon(Icons.arrow_upward_rounded, size: 22),
              ),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 10, 10),
            child: Row(children: [
              Expanded(
                child: OptionChip(label: 'Kontext', icon: Icons.monitor_rounded, selected: ai.screenContext, onChanged: (v) => toggle('screen_context', v)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OptionChip(
                    label: 'Bild', icon: Icons.image_outlined, selected: ai.screenContext && ai.attachScreenshot, onChanged: (v) => toggle('attach_screenshot', v)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OptionChip(label: 'Befehle', icon: Icons.terminal_rounded, selected: ai.systemActions, onChanged: (v) => toggle('system_actions', v)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  // ------------------------------------------------------------- sheets
  /// Asks for a new chat title; returns true if it was saved.
  Future<bool> _renameSession(String id, String current) async {
    final ctrl = TextEditingController(text: current)..selection = TextSelection(baseOffset: 0, extentOffset: current.length);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Chat umbenennen'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: 'Titel'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Speichern')),
        ],
      ),
    );
    ctrl.dispose();
    final t = title?.trim() ?? '';
    if (t.isEmpty || t == current) return false;
    await s.sessionAction('rename', id: id, title: t);
    return true;
  }

  void _showSessions() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        var results = <ChatSessionInfo>[];
        var query = '';
        Timer? debounce;
        return StatefulBuilder(builder: (ctx, setSheet) {
          final items = query.isEmpty ? s.ai.sessions : results;
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.7,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(ctx).bottom + 12),
              child: Column(children: [
                TextField(
                  decoration: const InputDecoration(hintText: 'Chats durchsuchen', prefixIcon: Icon(Icons.search_rounded, size: 20)),
                  onChanged: (v) {
                    debounce?.cancel();
                    debounce = Timer(const Duration(milliseconds: 280), () async {
                      final q = v.trim();
                      final found = q.isEmpty ? <ChatSessionInfo>[] : await s.api.searchSessions(q);
                      setSheet(() {
                        query = q;
                        results = found;
                      });
                    });
                  },
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: items.isEmpty
                      ? Hint(query.isEmpty ? 'Noch keine Chats' : 'Keine Treffer')
                      : ListView(children: [
                          for (final c in items)
                            ListTile(
                              selected: c.id == s.ai.sessionId,
                              selectedTileColor: HyprTheme.bgElevated,
                              title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: (c.match.isNotEmpty || c.preview.isNotEmpty)
                                  ? Text(c.match.isNotEmpty ? c.match : c.preview,
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted))
                                  : null,
                              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                SmallIconButton(Icons.edit_outlined, tooltip: 'Umbenennen', onPressed: () async {
                                  if (!await _renameSession(c.id, c.title)) return;
                                  final found = query.isEmpty ? <ChatSessionInfo>[] : await s.api.searchSessions(query);
                                  setSheet(() => results = found);
                                }),
                                SmallIconButton(Icons.delete_outline_rounded, tooltip: 'Löschen', onPressed: () async {
                                  await s.sessionAction('delete', id: c.id);
                                  setSheet(() => results = results.where((e) => e.id != c.id).toList());
                                }),
                              ]),
                              onTap: () {
                                Navigator.pop(ctx);
                                if (c.id != s.ai.sessionId) s.sessionAction('switch', id: c.id);
                              },
                            ),
                        ]),
                ),
              ]),
            ),
          );
        });
      },
    );
  }

  void _showModels() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        var provider = s.ai.provider;
        var syncing = false;
        return StatefulBuilder(builder: (ctx, setSheet) {
          final models = s.ai.modelsFor(provider);
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.65,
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
                                fontWeight: provider == p.key ? FontWeight.w700 : FontWeight.w500,
                                color: provider == p.key ? HyprTheme.textPrimary : HyprTheme.textSecondary,
                              ),
                              selected: provider == p.key,
                              showCheckmark: false,
                              color: WidgetStateProperty.resolveWith(
                                  (st) => st.contains(WidgetState.selected) ? HyprTheme.accent.withValues(alpha: 0.32) : HyprTheme.bgElevated),
                              side: BorderSide(color: provider == p.key ? HyprTheme.accent : Colors.transparent),
                              onSelected: (_) => setSheet(() => provider = p.key),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  IconButton(
                    onPressed: syncing
                        ? null
                        : () async {
                            setSheet(() => syncing = true);
                            try {
                              s.setAi(await s.api.syncModels());
                            } catch (_) {}
                            setSheet(() => syncing = false);
                          },
                    icon: Icon(Icons.sync_rounded, color: HyprTheme.textSecondary),
                  ),
                ]),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView(children: [
                    for (final m in models)
                      ListTile(
                        selected: provider == s.ai.provider && m['id'] == s.ai.model,
                        selectedTileColor: HyprTheme.accent.withValues(alpha: 0.18),
                        selectedColor: HyprTheme.textPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: provider == s.ai.provider && m['id'] == s.ai.model ? HyprTheme.accent.withValues(alpha: 0.6) : Colors.transparent),
                        ),
                        title: Text(m['label'] ?? m['id']!, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: m['label'] != m['id'] ? Text(m['id']!, style: TextStyle(fontSize: 12, color: HyprTheme.textSecondary)) : null,
                        trailing: provider == s.ai.provider && m['id'] == s.ai.model ? Icon(Icons.radio_button_checked_rounded, color: HyprTheme.accent) : null,
                        onTap: () {
                          Navigator.pop(ctx);
                          s.updateConfig({'provider': provider, 'model': m['id']});
                        },
                      ),
                  ]),
                ),
              ]),
            ),
          );
        });
      },
    );
  }

  void _showMemory() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        var memories = <Map<String, dynamic>>[];
        var loaded = false;
        final title = TextEditingController();
        final body = TextEditingController();
        return StatefulBuilder(builder: (ctx, setSheet) {
          Future<void> load() async {
            final list = await s.api.fetchMemories();
            setSheet(() {
              memories = list;
              loaded = true;
            });
          }

          if (!loaded) load();
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.75,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(ctx).bottom + 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Notizen in ~/ai-memory, die der Assistent immer kennt.', style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(children: [
                    for (final m in memories)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text((m['title'] ?? m['filename']).toString()),
                        subtitle: Text((m['content'] ?? '').toString(), maxLines: 3, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
                        trailing: SmallIconButton(Icons.delete_outline_rounded, onPressed: () async {
                          await s.api.deleteMemory((m['filename'] ?? '').toString());
                          await load();
                        }),
                      ),
                  ]),
                ),
                TextField(controller: title, decoration: const InputDecoration(hintText: 'Thema')),
                const SizedBox(height: 6),
                TextField(controller: body, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Inhalt (Markdown)')),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () async {
                    if (title.text.trim().isEmpty || body.text.trim().isEmpty) return;
                    await s.api.saveMemory(title.text.trim(), body.text.trim());
                    title.clear();
                    body.clear();
                    await load();
                  },
                  child: const Text('Merken'),
                ),
              ]),
            ),
          );
        });
      },
    );
  }
}
