import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/app_state.dart';
import '../../services/hypr_api_client.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/assistant_sheets.dart';
import '../../widgets/markdown_message_view.dart';
import '../../widgets/pc_pill.dart';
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
        final top = PageTop(tr('Assistant'), trailing: topActions(s));
        if (s.moduleVaultLocked('ai')) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            top,
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 14), children: [
                VaultGate(state: s, purpose: assistantLocked, child: const SizedBox.shrink()),
              ]),
            ),
          ]);
        }
        final ai = s.ai;
        final pending = s.pendingConfirmation;
        _maybeScroll(ai.history.length + (pending == null ? 0 : 1) + (ai.history.isNotEmpty ? ai.history.last.text.length ~/ 200 : 0));
        final waiting = s.busy && pending == null && (ai.history.isEmpty || !ai.history.last.streaming);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          top,
          _bar(ai),
          Expanded(
            child: ai.history.isEmpty && pending == null
                ? _empty(ai)
                : ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(16, 18, 16, 10), children: [
                    for (final (i, m) in ai.history.indexed) ...[
                      if (i > 0) const Gap(10),
                      _message(m, live: i == ai.history.length - 1 && s.busy),
                    ],
                    if (waiting) ...[const Gap(10), _Working(s.liveStatus)],
                    if (pending != null) ...[const Gap(10), _confirmation(pending)],
                  ]),
          ),
          _composer(ai),
        ]);
      },
    );
  }

  Widget _bar(HyprAiState ai) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Expanded(
          child: Pill(
            chatTitle(ai.sessionTitle),
            icon: Icons.expand_more_rounded,
            bg: c.surfaceContainerHigh,
            fg: c.onSurface,
            onTap: () => SessionsSheet.show(context, s),
            onLongPress: ai.sessionId.isEmpty ? null : () => showRenameSessionDialog(context, s, ai.sessionId, ai.sessionTitle),
          ),
        ),
        const Gap(8),
        RoundButton(Icons.psychology_rounded, tip: tr('Memory'), bg: c.surfaceContainerHigh, fg: c.onSurface, onTap: () => MemorySheet.show(context, s)),
        const Gap(8),
        RoundButton(Icons.add_rounded, tip: tr('New chat'), onTap: () => s.sessionAction('new')),
      ]),
    );
  }

  Widget _empty(HyprAiState ai) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Txt(tr('How can I help?'), 26, w: 600, round: 100, color: context.c.onSurface),
          ),
          const Gap(16),
          Group([
            for (final (icon, q) in [
              (Icons.monitor_rounded, tr("What's on my screen right now?")),
              (Icons.storage_rounded, tr("What's using my disk space?")),
              (Icons.web_asset_rounded, tr('List all open windows')),
            ])
              GroupRow(q, icon: icon, onTap: () => s.send(q)),
          ]),
          Heading(tr('Model')),
          Group([modelRow(context, s)]),
        ]),
      ),
    );
  }

  static const _bubble = Radius.circular(24), _corner = Radius.circular(8);

  Widget _message(ChatMessageItem m, {required bool live}) {
    final c = context.c;
    final width = MediaQuery.sizeOf(context).width;
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: width * 0.8),
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
          decoration: BoxDecoration(color: c.primaryContainer, borderRadius: const BorderRadius.only(topLeft: _bubble, topRight: _bubble, bottomLeft: _bubble, bottomRight: _corner)),
          child: SelectableText(m.text, style: flex(16, h: 1.38, color: c.onPrimaryContainer)),
        ),
      );
    }
    final work = [
      if (m.thinking.isNotEmpty) tr('reasoning'),
      if (m.actions.length == 1) tr('1 command') else if (m.actions.isNotEmpty) tr('{n} commands', {'n': m.actions.length}),
      if (m.actions.isEmpty && m.steps.isNotEmpty) m.steps.length == 1 ? tr('1 step') : tr('{n} steps', {'n': m.steps.length}),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (work.isNotEmpty) _Work(live && s.liveStatus.isNotEmpty ? s.liveStatus : tr('Show {what}', {'what': work.join(tr(' and '))}), m),
      if (m.text.trim().isNotEmpty)
        GestureDetector(
          onLongPress: () {
            Clipboard.setData(ClipboardData(text: m.text));
            toast(context, tr('Answer copied'));
          },
          child: Container(
            constraints: BoxConstraints(maxWidth: width * 0.92),
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
            decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: const BorderRadius.only(topLeft: _bubble, topRight: _bubble, bottomLeft: _corner, bottomRight: _bubble)),
            child: MarkdownMessageView(text: m.text, onRunCommand: widget.onRunInShell),
          ),
        ),
    ]);
  }

  Widget _confirmation(PendingCommandConfirmation pend) {
    final c = context.c;
    final host = s.api.hostname;
    return Group([
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Txt(host.isEmpty ? tr('Run this command on your PC?') : tr('Run this command on {host}?', {'host': host}), 15, w: 600, color: c.onSurface),
          if (pend.description.isNotEmpty) Text(pend.description, style: flex(14, h: 1.35, color: c.onSurfaceVariant)),
          const Gap(8),
          SelectableText(pend.command, style: mono(16, color: c.onSurface)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          Expanded(child: Pill(tr('Deny'), bg: c.surfaceContainerHighest, fg: c.onSurface, onTap: () => s.confirmAiCommand(false))),
          const Gap(8),
          Expanded(child: Pill.main(tr('Run'), onTap: () => s.confirmAiCommand(true))),
        ]),
      ),
    ]);
  }

  Future<void> _speak({required bool send}) async {
    send ? tick() : HapticFeedback.mediumImpact();
    final spoken = await Native.voiceRecognize();
    if (!mounted || spoken == null) return;
    if (send) return s.send(spoken);
    setState(() => _input.text = _input.text.isEmpty ? spoken : '${_input.text} $spoken');
  }

  Widget _composer(HyprAiState ai) {
    final c = context.c;
    final rights = [
      (tr('Windows'), ai.screenContext),
      (tr('Screen'), ai.screenContext && ai.attachScreenshot),
      ('Terminal', ai.systemActions),
      (tr('Memory'), ai.memoryWrites),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Column(children: [
        // Only the PC may change what the assistant is allowed to use.
        Segments(
          [for (final (name, on) in rights) (on ? Icons.check_rounded : null, name)],
          tips: [for (final (name, on) in rights) tr(on ? '{name}, allowed' : '{name}, not allowed', {'name': name})],
          height: 40,
          size: 13.5,
          onTap: (_) => toast(context, tr('You can change this in HyprLink on your PC')),
        ),
        const Gap(8),
        Field(
          controller: _input,
          hint: tr('Message'),
          maxLines: 5,
          minHeight: 58,
          action: TextInputAction.send,
          onSubmitted: (_) => _send(),
          trailing: [
            GestureDetector(
              onLongPress: s.busy ? null : () => _speak(send: false),
              child: Tooltip(
                message: tr('Tap to speak and send, hold to dictate'),
                triggerMode: TooltipTriggerMode.manual,
                child: IconButton(icon: const Icon(Icons.mic_rounded), color: c.onSurfaceVariant, onPressed: s.busy ? null : () => _speak(send: true)),
              ),
            ),
            RoundButton(Icons.arrow_upward_rounded, tip: tr('Send'), size: 46, bg: c.primary, fg: c.onPrimary, busy: s.busy, onTap: s.busy ? null : _send),
          ],
        ),
      ]),
    );
  }
}

/// What the assistant is doing while there is no text yet.
class _Working extends StatelessWidget {
  final String status;
  const _Working(this.status);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4)),
          const Gap(12),
          Expanded(child: Txt(status.isEmpty ? tr('Thinking…') : status, 14, color: context.c.onSurfaceVariant)),
        ]),
      );
}

/// Thoughts, steps and commands behind an answer, folded away until someone wants to see them.
class _Work extends StatefulWidget {
  final String label;
  final ChatMessageItem message;
  const _Work(this.label, this.message);

  @override
  State<_Work> createState() => _WorkState();
}

class _WorkState extends State<_Work> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final m = widget.message;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
            const Gap(6),
            Flexible(child: Txt(widget.label, 13.5, w: 500, color: c.onSurfaceVariant)),
          ]),
        ),
      ),
      if (_open)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: c.surfaceContainer, borderRadius: BorderRadius.circular(22)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            if (m.thinking.isNotEmpty) Text(m.thinking, style: flex(14, h: 1.4, color: c.onSurfaceVariant)),
            for (final a in m.actions) ...[
              SelectableText((a['command'] ?? '').toString(), style: mono(13, color: c.primary)),
              if ((a['output'] ?? '').toString().trim().isNotEmpty) SelectableText(a['output'].toString().trimRight(), style: mono(12.5, color: c.onSurfaceVariant)),
            ],
            if (m.actions.isEmpty)
              for (final st in m.steps) Text(st.title, style: flex(14, h: 1.35, color: c.onSurfaceVariant)),
          ]),
        ),
    ]);
  }
}
