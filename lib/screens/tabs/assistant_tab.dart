import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/hypr_api_client.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/assistant_sheets.dart';
import '../../widgets/markdown_message_view.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Chat with the desktop assistant (shared sessions with hyprlink-desktop and hyprlink-shell).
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
        if (s.moduleVaultLocked('ai')) {
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            VaultGate(
              state: s,
              purpose: 'AI Assistant chats, memory and tool confirmations are protected by the Vault policy on your PC.',
              child: const SizedBox.shrink(),
            ),
          ]);
        }
        final ai = s.ai;
        _maybeScroll(ai.history.length + (ai.history.isNotEmpty ? ai.history.last.text.length ~/ 200 : 0));
        return Column(children: [
          _header(ai),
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
                Expanded(
                  child: Text(s.liveStatus,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
                ),
              ]),
            ),
          if (s.pendingConfirmation != null) _commandConfirmCard(s.pendingConfirmation!),
          _composer(ai),
        ]);
      },
    );
  }

  Widget _header(HyprAiState ai) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
        child: Row(children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => SessionsSheet.show(context, s),
              onLongPress: ai.sessionId.isEmpty ? null : () => showRenameSessionDialog(context, s, ai.sessionId, ai.sessionTitle),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Icon(Icons.forum_rounded, size: 18, color: HyprTheme.accent),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(ai.sessionTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
              onTap: () => ModelsSheet.show(context, s),
              child: Container(
                height: 32,
                constraints: const BoxConstraints(maxWidth: 130),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_awesome_rounded, size: 14, color: HyprTheme.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(ai.model.isEmpty ? 'Model' : ai.model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, height: 1.0, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                  ),
                ]),
              ),
            ),
          ),
          SmallIconButton(Icons.psychology_outlined, tooltip: 'Memory', onPressed: () => MemorySheet.show(context, s)),
          SmallIconButton(Icons.add_comment_rounded, color: HyprTheme.accent, tooltip: 'New chat', onPressed: () => s.sessionAction('new')),
        ]),
      );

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
          Text('How can I help?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
          const SizedBox(height: 6),
          Text('The assistant runs on your desktop and can inspect windows or execute commands.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
          const SizedBox(height: 20),
          suggestion(Icons.monitor_rounded, 'What is currently on my screen?'),
          suggestion(Icons.storage_rounded, 'Show disk usage and top processes'),
          suggestion(Icons.window_rounded, 'List all open windows'),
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
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            ),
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
                        if (m.thinking.isNotEmpty) 'Reasoning',
                        if (m.steps.isNotEmpty) '${m.steps.length} steps',
                        if (m.actions.isNotEmpty) '${m.actions.length} commands',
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
              toast(context, 'Response copied');
            },
            child: MarkdownMessageView(text: m.text, onRunCommand: widget.onRunInShell),
          ),
      ],
    );
  }

  Widget _commandConfirmCard(PendingCommandConfirmation pend) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HyprTheme.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HyprTheme.warning.withValues(alpha: 0.55)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.terminal_rounded, size: 18, color: HyprTheme.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              pend.description.isNotEmpty ? 'Confirm: ${pend.description}' : 'Confirm Shell Command',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: HyprTheme.bgBase,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HyprTheme.borderSubtle),
          ),
          child: SelectableText(
            '\$ ${pend.command}',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: HyprTheme.textPrimary),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => s.confirmAiCommand(false),
              style: OutlinedButton.styleFrom(foregroundColor: HyprTheme.danger),
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text('Reject'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              onPressed: () => s.confirmAiCommand(true),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Run Command'),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _composer(HyprAiState ai) {
    void desktopOnlyHint() => toast(context, 'Manage AI permissions in Desktop Settings');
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
                  hintText: 'Message',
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
                  tooltip: 'Voice input (long-press to insert only)',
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
                child: OptionChip(
                  label: 'Context',
                  icon: Icons.monitor_rounded,
                  selected: ai.screenContext,
                  onChanged: (_) => desktopOnlyHint(),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: OptionChip(
                  label: 'Screen',
                  icon: Icons.image_outlined,
                  selected: ai.screenContext && ai.attachScreenshot,
                  onChanged: (_) => desktopOnlyHint(),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: OptionChip(
                  label: 'Shell',
                  icon: Icons.terminal_rounded,
                  selected: ai.systemActions,
                  onChanged: (_) => desktopOnlyHint(),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: OptionChip(
                  label: 'Mem',
                  icon: Icons.psychology_outlined,
                  selected: ai.memoryWrites,
                  onChanged: (_) => desktopOnlyHint(),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
