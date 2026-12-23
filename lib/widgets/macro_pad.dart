import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Shortcuts for the window that has the focus on the PC, plus the user's own macros.
class MacroPadSection extends StatefulWidget {
  final AppState state;
  const MacroPadSection({super.key, required this.state});

  @override
  State<MacroPadSection> createState() => _MacroPadSectionState();
}

class _MacroPadSectionState extends State<MacroPadSection> {
  String _selectedProfile = 'auto';
  Timer? _presTimer;
  int _presSeconds = 0;
  bool _presRunning = false;

  AppState get s => widget.state;

  @override
  void dispose() {
    _presTimer?.cancel();
    super.dispose();
  }

  String _detectProfile() {
    final cls = s.activeWindowClass.toLowerCase();
    final title = s.activeWindowTitle.toLowerCase();
    if (cls.contains('code') ||
        cls.contains('codium') ||
        cls.contains('cursor') ||
        cls.contains('jetbrains') ||
        title.contains('nvim') ||
        title.contains('visual studio code')) {
      return 'code';
    }
    if (cls.contains('impress') ||
        cls.contains('soffice') ||
        cls.contains('evince') ||
        cls.contains('zathura') ||
        cls.contains('okular') ||
        title.contains('slides') ||
        title.contains('powerpoint') ||
        title.contains('.pdf')) {
      return 'presentation';
    }
    if (cls.contains('chrome') ||
        cls.contains('chromium') ||
        cls.contains('firefox') ||
        cls.contains('zen') ||
        cls.contains('brave') ||
        cls.contains('vivaldi')) {
      return 'browser';
    }
    if (cls.contains('kitty') ||
        cls.contains('alacritty') ||
        cls.contains('foot') ||
        cls.contains('wezterm') ||
        cls.contains('ghostty')) {
      return 'terminal';
    }
    return 'media';
  }

  void _sendKey(String key, [List<String> mods = const []]) {
    tick();
    s.api.sendKeyboard(key: key, mods: mods);
  }

  void _togglePresTimer() {
    setState(() {
      _presRunning = !_presRunning;
      _presTimer?.cancel();
      if (_presRunning) {
        _presTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _presSeconds++);
        });
      }
    });
  }

  void _resetPresTimer() {
    _presTimer?.cancel();
    setState(() {
      _presRunning = false;
      _presSeconds = 0;
    });
  }

  List<CircleAction> _presetButtons(String profile) {
    switch (profile) {
      case 'code':
        return [
          CircleAction('Save', Icons.save_rounded, () => _sendKey('s', ['ctrl'])),
          CircleAction('Palette', Icons.terminal_rounded, () => _sendKey('p', ['ctrl', 'shift'])),
          CircleAction('Search', Icons.search_rounded, () => _sendKey('f', ['ctrl', 'shift'])),
          CircleAction('Terminal', Icons.code_rounded, () => _sendKey('j', ['ctrl'])),
          CircleAction('Format', Icons.auto_fix_high_rounded, () => _sendKey('i', ['ctrl', 'shift'])),
          CircleAction('Undo', Icons.undo_rounded, () => _sendKey('z', ['ctrl'])),
          CircleAction('Close tab', Icons.close_rounded, () => _sendKey('w', ['ctrl'])),
          CircleAction('Fullscreen', Icons.fullscreen_rounded, () => s.api.desktopAction('fullscreen')),
        ];
      case 'browser':
        return [
          CircleAction('New tab', Icons.add_rounded, () => _sendKey('t', ['ctrl'])),
          CircleAction('Close tab', Icons.close_rounded, () => _sendKey('w', ['ctrl'])),
          CircleAction('Tab back', Icons.chevron_left_rounded, () => _sendKey('tab', ['ctrl', 'shift'])),
          CircleAction('Tab next', Icons.chevron_right_rounded, () => _sendKey('tab', ['ctrl'])),
          CircleAction('Reload', Icons.refresh_rounded, () => _sendKey('r', ['ctrl'])),
          CircleAction('Back', Icons.arrow_back_rounded, () => _sendKey('left', ['alt'])),
          CircleAction('Forward', Icons.arrow_forward_rounded, () => _sendKey('right', ['alt'])),
          CircleAction('Fullscreen', Icons.fullscreen_rounded, () => _sendKey('f11')),
        ];
      case 'presentation':
        return [
          CircleAction('Back', Icons.arrow_back_rounded, () => _sendKey('left')),
          CircleAction('Next', Icons.arrow_forward_rounded, () => _sendKey('right')),
          CircleAction('Start', Icons.slideshow_rounded, () => _sendKey('f5')),
          CircleAction('End', Icons.stop_rounded, () => _sendKey('esc')),
          CircleAction('Mirror', Icons.cast_connected_rounded, () => _sendKey('p', ['super', 'shift'])),
          CircleAction('Black', Icons.brightness_2_rounded, () => _sendKey('b')),
          CircleAction('First', Icons.first_page_rounded, () => _sendKey('home')),
          CircleAction('Fullscreen', Icons.fullscreen_rounded, () => _sendKey('f11')),
        ];
      case 'terminal':
        return [
          CircleAction('Cancel', Icons.block_rounded, () => _sendKey('c', ['ctrl'])),
          CircleAction('Clear', Icons.cleaning_services_rounded, () => _sendKey('l', ['ctrl'])),
          CircleAction('Copy', Icons.copy_rounded, () => _sendKey('c', ['ctrl', 'shift'])),
          CircleAction('Paste', Icons.content_paste_rounded, () => _sendKey('v', ['ctrl', 'shift'])),
          CircleAction('New tab', Icons.add_rounded, () => _sendKey('t', ['ctrl', 'shift'])),
          CircleAction('Tab back', Icons.chevron_left_rounded, () => _sendKey('left', ['ctrl', 'shift'])),
          CircleAction('Tab next', Icons.chevron_right_rounded, () => _sendKey('right', ['ctrl', 'shift'])),
          CircleAction('Fullscreen', Icons.fullscreen_rounded, () => s.api.desktopAction('fullscreen')),
        ];
      default:
        return [
          CircleAction('Play', Icons.play_arrow_rounded, () => s.controlMedia(action: 'play_pause')),
          CircleAction('Previous', Icons.skip_previous_rounded, () => s.controlMedia(action: 'prev')),
          CircleAction('Next', Icons.skip_next_rounded, () => s.controlMedia(action: 'next')),
          CircleAction('Mute', Icons.volume_off_rounded, () => s.controlMedia(action: 'mute')),
          CircleAction('Mirror', Icons.cast_connected_rounded, () => _sendKey('p', ['super', 'shift'])),
          CircleAction('Fullscreen', Icons.fullscreen_rounded, () => s.api.desktopAction('fullscreen')),
          CircleAction('Close', Icons.close_rounded, () => s.api.desktopAction('close_window')),
          CircleAction('Lock', Icons.lock_rounded, () => s.api.desktopAction('lock_screen')),
        ];
    }
  }

  void _runCustomMacro(Map<String, dynamic> m) {
    tick();
    final kind = (m['kind'] ?? 'keys').toString();
    if (kind == 'text') {
      final t = (m['text'] ?? '').toString();
      if (t.isNotEmpty) s.api.sendKeyboard(text: t, enter: false);
    } else if (kind == 'desktop') {
      final act = (m['action'] ?? '').toString();
      if (act.isNotEmpty) s.api.desktopAction(act);
    } else {
      final key = (m['key'] ?? '').toString();
      final mods = (m['mods'] is List) ? (m['mods'] as List).map((e) => e.toString()).toList() : const <String>[];
      if (key.isNotEmpty) s.api.sendKeyboard(key: key, mods: mods);
    }
  }

  Future<void> _deleteMacro(Map<String, dynamic> m) async {
    final label = (m['label'] ?? 'Macro').toString();
    if (await confirm(context, title: 'Delete "$label"?', action: 'Delete')) await s.deleteMacro((m['id'] ?? '').toString());
  }

  static const _profiles = {
    'auto': 'Auto',
    'code': 'Code',
    'browser': 'Browser',
    'presentation': 'Slides',
    'terminal': 'Terminal',
    'media': 'Media',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final active = _selectedProfile == 'auto' ? _detectProfile() : _selectedProfile;
        final window = s.activeWindowClass;
        final title = _selectedProfile != 'auto'
            ? 'Macros for ${_profiles[active]!.toLowerCase()}'
            : window.isEmpty
                ? 'Macros'
                : 'Macros for ${window.split('.').last}';
        final own = s.macros.where((m) {
          final p = (m['profile'] ?? 'all').toString();
          return p == 'all' || p == active;
        });

        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Heading(title, trailing: [
            IconAction(Icons.add_rounded, tip: 'Add a macro', onTap: () => showSheet<void>(context, (_) => _AddMacroSheet(state: s, profile: _selectedProfile == 'auto' ? 'all' : active))),
            _ProfilePill(label: _profiles[_selectedProfile]!, profiles: _profiles, onSelected: (v) => setState(() => _selectedProfile = v)),
          ]),
          if (active == 'presentation') ...[_timer(), const Gap(12)],
          Circles([
            ..._presetButtons(active),
            for (final m in own)
              CircleAction((m['label'] ?? 'Macro').toString(), m['kind'] == 'text' ? Icons.text_fields_rounded : Icons.bolt_rounded, () => _runCustomMacro(m), onLongPress: () => _deleteMacro(m)),
          ], size: 50),
          if (own.isNotEmpty) const Hint('Hold one of your own macros to delete it.'),
        ]);
      },
    );
  }

  Widget _timer() => Group([
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Text(formatDuration(_presSeconds),
                  style: flex(24, w: 600, color: context.c.onSurface).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            if (_presSeconds > 0) IconAction(Icons.restart_alt_rounded, tip: 'Reset the timer', onTap: _resetPresTimer),
            const Gap(4),
            Pill(_presRunning ? 'Pause' : 'Start timer', height: 40, onTap: _togglePresTimer),
          ]),
        ),
      ]);
}

class _ProfilePill extends StatelessWidget {
  final String label;
  final Map<String, String> profiles;
  final ValueChanged<String> onSelected;

  const _ProfilePill({required this.label, required this.profiles, required this.onSelected});

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        tooltip: 'Choose the macros',
        borderRadius: BorderRadius.circular(17),
        onSelected: onSelected,
        itemBuilder: (_) => [for (final p in profiles.entries) menuItem(context, p.key, p.value)],
        child: Container(
          height: 34,
          padding: const EdgeInsets.only(left: 10, right: 14),
          decoration: BoxDecoration(color: Raised.control(context), borderRadius: BorderRadius.circular(17)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.expand_more_rounded, size: 20, color: context.c.onSurface),
            const Gap(6),
            Txt(label, 14, w: 550, color: context.c.onSurface),
          ]),
        ),
      );
}

class _AddMacroSheet extends StatefulWidget {
  final AppState state;
  final String profile;
  const _AddMacroSheet({required this.state, required this.profile});

  @override
  State<_AddMacroSheet> createState() => _AddMacroSheetState();
}

class _AddMacroSheetState extends State<_AddMacroSheet> {
  final _label = TextEditingController();
  final _content = TextEditingController();
  bool _isText = false;

  @override
  void dispose() {
    _label.dispose();
    _content.dispose();
    super.dispose();
  }

  void _save() {
    final label = _label.text.trim(), raw = _content.text.trim();
    if (label.isEmpty || raw.isEmpty) return;
    if (_isText) {
      widget.state.saveMacro({'label': label, 'profile': widget.profile, 'kind': 'text', 'text': raw});
    } else {
      final parts = raw.toLowerCase().split('+').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
      if (parts.isEmpty) return;
      final key = parts.removeLast();
      widget.state.saveMacro({'label': label, 'profile': widget.profile, 'kind': 'keys', 'key': key, 'mods': parts});
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SheetBody(title: 'New macro', children: [
        Field(controller: _label, hint: 'Name, e.g. Build', maxLength: 28, action: TextInputAction.next),
        const Gap(8),
        Segments(const [(null, 'Press keys'), (null, 'Type text')], selected: _isText ? 1 : 0, onTap: (i) => setState(() => _isText = i == 1)),
        const Gap(8),
        Field(controller: _content, hint: _isText ? 'Text to type' : 'ctrl+shift+b or f5', maxLength: 120, onSubmitted: (_) => _save()),
        const Gap(16),
        Pill.main('Save', height: 54, size: 16, onTap: _save),
      ]);
}
