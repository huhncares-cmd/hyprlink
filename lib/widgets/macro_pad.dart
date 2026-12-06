import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

class _MacroButton {
  final String label;
  final IconData icon;
  final Color? tint;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _MacroButton({
    required this.label,
    required this.icon,
    this.tint,
    required this.onTap,
    this.onLongPress,
  });
}

/// Context-aware Macro Pad that adapts automatically to the focused
/// Hyprland window (Code, Browser, Presentation, Terminal, Media) and supports custom macros.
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
    HapticFeedback.selectionClick();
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

  String _fmtDuration(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final r = (secs % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  List<_MacroButton> _presetButtons(String profile) {
    switch (profile) {
      case 'code':
        return [
          _MacroButton(label: 'Speichern', icon: Icons.save_rounded, tint: HyprTheme.success, onTap: () => _sendKey('s', ['ctrl'])),
          _MacroButton(label: 'Palette', icon: Icons.terminal_rounded, tint: HyprTheme.accent, onTap: () => _sendKey('p', ['ctrl', 'shift'])),
          _MacroButton(label: 'Suchen', icon: Icons.search_rounded, onTap: () => _sendKey('f', ['ctrl', 'shift'])),
          _MacroButton(label: 'Terminal', icon: Icons.code_rounded, onTap: () => _sendKey('j', ['ctrl'])),
          _MacroButton(label: 'Format', icon: Icons.auto_fix_high_rounded, tint: HyprTheme.accentCyan, onTap: () => _sendKey('i', ['ctrl', 'shift'])),
          _MacroButton(label: 'Rückgängig', icon: Icons.undo_rounded, onTap: () => _sendKey('z', ['ctrl'])),
          _MacroButton(label: 'Tab zu', icon: Icons.close_rounded, tint: HyprTheme.warning, onTap: () => _sendKey('w', ['ctrl'])),
          _MacroButton(label: 'Vollbild', icon: Icons.fullscreen_rounded, onTap: () => s.api.desktopAction('fullscreen')),
        ];
      case 'browser':
        return [
          _MacroButton(label: 'Neuer Tab', icon: Icons.add_box_outlined, tint: HyprTheme.accent, onTap: () => _sendKey('t', ['ctrl'])),
          _MacroButton(label: 'Tab zu', icon: Icons.close_rounded, tint: HyprTheme.warning, onTap: () => _sendKey('w', ['ctrl'])),
          _MacroButton(label: 'Tab ←', icon: Icons.chevron_left_rounded, onTap: () => _sendKey('tab', ['ctrl', 'shift'])),
          _MacroButton(label: 'Tab →', icon: Icons.chevron_right_rounded, onTap: () => _sendKey('tab', ['ctrl'])),
          _MacroButton(label: 'Neu laden', icon: Icons.refresh_rounded, tint: HyprTheme.accentCyan, onTap: () => _sendKey('r', ['ctrl'])),
          _MacroButton(label: 'Zurück', icon: Icons.arrow_back_rounded, onTap: () => _sendKey('left', ['alt'])),
          _MacroButton(label: 'Vor', icon: Icons.arrow_forward_rounded, onTap: () => _sendKey('right', ['alt'])),
          _MacroButton(label: 'Vollbild', icon: Icons.fullscreen_rounded, onTap: () => _sendKey('f11')),
        ];
      case 'presentation':
        return [
          _MacroButton(label: 'Folie ←', icon: Icons.arrow_back_rounded, tint: HyprTheme.accent, onTap: () => _sendKey('left')),
          _MacroButton(label: 'Folie →', icon: Icons.arrow_forward_rounded, tint: HyprTheme.success, onTap: () => _sendKey('right')),
          _MacroButton(label: 'Start (F5)', icon: Icons.slideshow_rounded, tint: HyprTheme.accentCyan, onTap: () => _sendKey('f5')),
          _MacroButton(label: 'Beenden', icon: Icons.stop_rounded, tint: HyprTheme.danger, onTap: () => _sendKey('esc')),
          _MacroButton(label: 'Spiegeln', icon: Icons.cast_connected_rounded, tint: HyprTheme.warning, onTap: () => _sendKey('p', ['super', 'shift'])),
          _MacroButton(label: 'Schwarz (B)', icon: Icons.brightness_2_rounded, onTap: () => _sendKey('b')),
          _MacroButton(label: 'Pos 1', icon: Icons.first_page_rounded, onTap: () => _sendKey('home')),
          _MacroButton(label: 'Vollbild', icon: Icons.fullscreen_rounded, onTap: () => _sendKey('f11')),
        ];
      case 'terminal':
        return [
          _MacroButton(label: 'Abbruch ^C', icon: Icons.cancel_outlined, tint: HyprTheme.danger, onTap: () => _sendKey('c', ['ctrl'])),
          _MacroButton(label: 'Leeren ^L', icon: Icons.cleaning_services_rounded, onTap: () => _sendKey('l', ['ctrl'])),
          _MacroButton(label: 'Kopieren', icon: Icons.copy_rounded, tint: HyprTheme.accent, onTap: () => _sendKey('c', ['ctrl', 'shift'])),
          _MacroButton(label: 'Einfügen', icon: Icons.paste_rounded, tint: HyprTheme.accentCyan, onTap: () => _sendKey('v', ['ctrl', 'shift'])),
          _MacroButton(label: 'Neuer Tab', icon: Icons.tab_rounded, onTap: () => _sendKey('t', ['ctrl', 'shift'])),
          _MacroButton(label: 'Tab ←', icon: Icons.chevron_left_rounded, onTap: () => _sendKey('left', ['ctrl', 'shift'])),
          _MacroButton(label: 'Tab →', icon: Icons.chevron_right_rounded, onTap: () => _sendKey('right', ['ctrl', 'shift'])),
          _MacroButton(label: 'Vollbild', icon: Icons.fullscreen_rounded, onTap: () => s.api.desktopAction('fullscreen')),
        ];
      default:
        return [
          _MacroButton(label: 'Play/Pause', icon: Icons.play_arrow_rounded, tint: HyprTheme.accent, onTap: () => s.controlMedia(action: 'play_pause')),
          _MacroButton(label: 'Zurück', icon: Icons.skip_previous_rounded, onTap: () => s.controlMedia(action: 'prev')),
          _MacroButton(label: 'Weiter', icon: Icons.skip_next_rounded, onTap: () => s.controlMedia(action: 'next')),
          _MacroButton(label: 'Stumm', icon: Icons.volume_off_rounded, tint: HyprTheme.warning, onTap: () => s.controlMedia(action: 'mute')),
          _MacroButton(label: 'Spiegeln', icon: Icons.cast_connected_rounded, tint: HyprTheme.accentCyan, onTap: () => _sendKey('p', ['super', 'shift'])),
          if (s.aiEnabled)
            _MacroButton(label: 'KI-Leiste', icon: Icons.auto_awesome_rounded, onTap: () => s.api.desktopAction('toggle_ai'))
          else
            _MacroButton(label: 'Vollbild', icon: Icons.fullscreen_rounded, onTap: () => s.api.desktopAction('fullscreen')),
          _MacroButton(label: 'Fenster zu', icon: Icons.close_rounded, onTap: () => s.api.desktopAction('close_window')),
          _MacroButton(label: 'Sperren', icon: Icons.lock_rounded, tint: HyprTheme.danger, onTap: () => s.api.desktopAction('lock_screen')),
        ];
    }
  }

  void _runCustomMacro(Map<String, dynamic> m) {
    HapticFeedback.selectionClick();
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

  void _showAddMacroDialog() {
    final labelCtrl = TextEditingController();
    final comboCtrl = TextEditingController();
    var kind = 'keys';
    var profile = _selectedProfile == 'auto' ? 'all' : _selectedProfile;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, MediaQuery.viewInsetsOf(ctx).bottom + 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Neues Makro anlegen', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
              const SizedBox(height: 12),
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(hintText: 'Name (z. B. Build starten)'),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                ChoiceChip(label: const Text('Tastenkürzel'), selected: kind == 'keys', onSelected: (_) => setSheet(() => kind = 'keys')),
                ChoiceChip(label: const Text('Text tippen'), selected: kind == 'text', onSelected: (_) => setSheet(() => kind = 'text')),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: comboCtrl,
                decoration: InputDecoration(
                  hintText: kind == 'keys' ? 'z. B. ctrl+shift+b oder f5' : 'Text der getippt werden soll',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  final label = labelCtrl.text.trim();
                  final raw = comboCtrl.text.trim();
                  if (label.isEmpty || raw.isEmpty) return;
                  if (kind == 'text') {
                    s.saveMacro({'label': label, 'profile': profile, 'kind': 'text', 'text': raw});
                  } else {
                    final parts = raw.toLowerCase().split('+').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
                    if (parts.isEmpty) return;
                    final key = parts.removeLast();
                    s.saveMacro({'label': label, 'profile': profile, 'kind': 'keys', 'key': key, 'mods': parts});
                  }
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Speichern'),
              ),
            ]),
          ),
        ),
      ),
    ).whenComplete(() {
      labelCtrl.dispose();
      comboCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final detected = _detectProfile();
        final activeProfile = _selectedProfile == 'auto' ? detected : _selectedProfile;
        const profileNames = {
          'auto': 'Auto',
          'code': 'Code',
          'browser': 'Browser',
          'presentation': 'Präsentation',
          'terminal': 'Terminal',
          'media': 'Medien',
        };
        final ctxLabel = s.activeWindowClass.isNotEmpty
            ? '${s.activeWindowClass} · ${profileNames[activeProfile] ?? activeProfile}'
            : (profileNames[activeProfile] ?? activeProfile);

        final custom = s.macros.where((m) {
          final p = (m['profile'] ?? 'all').toString();
          return p == 'all' || p == activeProfile;
        }).map((m) => _MacroButton(
              label: (m['label'] ?? 'Makro').toString(),
              icon: (m['kind'] == 'text') ? Icons.text_fields_rounded : Icons.bolt_rounded,
              tint: HyprTheme.accentCyan,
              onTap: () => _runCustomMacro(m),
              onLongPress: () {
                HapticFeedback.heavyImpact();
                s.deleteMacro((m['id'] ?? '').toString());
                toast(context, 'Makro „${m['label']}“ gelöscht');
              },
            ));

        final buttons = [..._presetButtons(activeProfile), ...custom];

        return Section(
          icon: Icons.grid_view_rounded,
          tint: HyprTheme.accentCyan,
          title: 'Makro-Pad',
          subtitle: ctxLabel,
          actions: [
            SmallIconButton(Icons.add_rounded, tooltip: 'Eigenes Makro', color: HyprTheme.accent, onPressed: _showAddMacroDialog),
          ],
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final entry in profileNames.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(entry.value, style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      selected: _selectedProfile == entry.key,
                      onSelected: (_) => setState(() => _selectedProfile = entry.key),
                    ),
                  ),
              ]),
            ),
            if (activeProfile == 'presentation') ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: HyprTheme.bgElevated, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(Icons.timer_outlined, size: 18, color: _presRunning ? HyprTheme.success : HyprTheme.textMuted),
                  const SizedBox(width: 8),
                  Text(
                    _fmtDuration(_presSeconds),
                    style: TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary),
                  ),
                  const Spacer(),
                  TextButton(onPressed: _togglePresTimer, child: Text(_presRunning ? 'Pause' : 'Start')),
                  TextButton(onPressed: _resetPresTimer, child: const Text('Reset')),
                ]),
              ),
            ],
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.05,
              children: [
                for (final b in buttons)
                  Material(
                    color: HyprTheme.bgElevated,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: b.onTap,
                      onLongPress: b.onLongPress,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(b.icon, size: 20, color: b.tint ?? HyprTheme.accent),
                          const SizedBox(height: 5),
                          Text(
                            b.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary),
                          ),
                        ]),
                      ),
                    ),
                  ),
              ],
            ),
          ]),
        );
      },
    );
  }
}
