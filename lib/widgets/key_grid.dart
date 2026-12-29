import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../services/hypr_api_client.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

enum _Look { plain, arrow, enter }

class _Key {
  final String name;
  final String label;
  final IconData? icon;
  final String key;
  final List<String> mods;
  final _Look look;
  const _Key(this.name, this.key, {this.label = '', this.icon, this.mods = const [], this.look = _Look.plain});
}

/// Text field and the keys a phone keyboard lacks. Ctrl, Shift, Alt and Super stay on for the next key,
/// which is one of the keys below or a letter from the phone keyboard.
class KeyboardPad extends StatefulWidget {
  final HyprApiClient api;
  final bool autofocus;

  /// Sends the typed text. It is called before the field is emptied.
  final ValueChanged<String> onSend;
  const KeyboardPad({super.key, required this.api, required this.onSend, this.autofocus = false});

  @override
  State<KeyboardPad> createState() => _KeyboardPadState();
}

class _KeyboardPadState extends State<KeyboardPad> {
  static const _mods = [
    _Key('Control key', 'ctrl', label: 'Ctrl'),
    _Key('Shift', 'shift', label: 'Shift'),
    _Key('Alt', 'alt', label: 'Alt'),
    _Key('Super', 'super', label: 'Super'),
  ];

  final _text = TextEditingController();
  final _focus = FocusNode();
  final Set<String> _held = {};
  String _before = ''; // the text without the letter that belongs to a shortcut

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _press(String key, [List<String> mods = const []]) {
    widget.api.sendKeyboard(key: key, mods: [for (final m in _mods) if (_held.contains(m.key) || mods.contains(m.key)) m.key]);
    if (_held.isNotEmpty) setState(_held.clear);
  }

  void _toggle(String mod) {
    tick();
    if (_held.length == 1 && _held.contains(mod)) {
      // Super alone opens the launcher on most desktops: tap it twice.
      return mod == 'super' ? _press('super') : setState(_held.clear);
    }
    setState(() => _held.contains(mod) ? _held.remove(mod) : _held.add(mod));
    _before = _text.text;
    if (_focus.hasFocus) {
      // The phone keyboard may have been closed with "back" while the field kept the focus.
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } else {
      _focus.requestFocus();
    }
  }

  void _changed(String now) {
    final typed = _held.isEmpty ? '' : insertedText(_before, now);
    if (typed.isEmpty) {
      _before = now;
      return;
    }
    _text.value = TextEditingValue(text: _before, selection: TextSelection.collapsed(offset: _before.length));
    // Phone keyboards start with a capital letter. Shift has a key of its own here.
    _press(typed == ' ' ? 'space' : typed.toLowerCase());
  }

  void _send() {
    if (_held.isNotEmpty) return _press('enter');
    if (_text.text.isEmpty) return;
    widget.onSend(_text.text);
    _text.clear();
  }

  String get _hint {
    if (_held.isNotEmpty) return '${[for (final m in _mods) if (_held.contains(m.key)) tr(m.label)].join(' + ')} + …';
    final host = widget.api.hostname;
    return host.isEmpty ? tr('Type on the PC') : tr('Type on {host}', {'host': host});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Field(
        controller: _text,
        focusNode: _focus,
        hint: _hint,
        autofocus: widget.autofocus,
        action: TextInputAction.send,
        onChanged: _changed,
        onSubmitted: (_) => _send(),
        trailing: [RoundButton(Icons.send_rounded, tip: tr('Send'), size: 42, iconSize: 20, bg: c.primary, fg: c.onPrimary, onTap: _send)],
      ),
      const Gap(8),
      Row(children: [
        for (final m in _mods) ...[
          if (m != _mods.first) const Gap(6),
          Expanded(
            child: Semantics(
              button: true,
              toggled: _held.contains(m.key),
              label: tr(m.name),
              excludeSemantics: true,
              onTap: () => _toggle(m.key),
              child: Press(
                color: _held.contains(m.key) ? c.primary : Raised.control(context),
                radius: BorderRadius.circular(_held.contains(m.key) ? 21 : 16),
                onTap: () => _toggle(m.key),
                child: SizedBox(
                  height: 42,
                  child: Center(child: Txt(tr(m.label), 14.5, w: 550, color: _held.contains(m.key) ? c.onPrimary : c.onSurface)),
                ),
              ),
            ),
          ),
        ],
      ]),
      const Gap(6),
      _KeyGrid(onKey: (k) => _press(k.key, k.mods)),
    ]);
  }
}

/// The last character that `now` has more than `before`; empty if something was only deleted.
@visibleForTesting
String insertedText(String before, String now) {
  final a = before.characters.toList(), b = now.characters.toList();
  if (b.length <= a.length) return '';
  var start = 0;
  while (start < a.length && a[start] == b[start]) {
    start++;
  }
  return b[start + b.length - a.length - 1];
}

/// Laid out like the right end of a real keyboard.
class _KeyGrid extends StatelessWidget {
  final ValueChanged<_Key> onKey;
  const _KeyGrid({required this.onKey});

  static const _rows = [
    [
      _Key('Escape', 'esc', label: 'Esc'),
      _Key('Tab', 'tab', label: 'Tab'),
      _Key('F11', 'f11', label: 'F11'),
      _Key('Delete key', 'delete', label: 'Del'),
      _Key('Backspace', 'backspace', icon: Icons.backspace_outlined),
    ],
    [
      _Key('Control C', 'c', label: 'Ctrl C', mods: ['ctrl']),
      _Key('Control V', 'v', label: 'Ctrl V', mods: ['ctrl']),
      _Key('Control Z', 'z', label: 'Ctrl Z', mods: ['ctrl']),
      _Key('Up', 'up', icon: Icons.keyboard_arrow_up_rounded, look: _Look.arrow),
      _Key('Enter', 'enter', icon: Icons.keyboard_return_rounded, look: _Look.enter),
    ],
    [
      _Key('Alt Tab', 'tab', label: 'Alt Tab', mods: ['alt']),
      _Key('Space', 'space', icon: Icons.space_bar_rounded),
      _Key('Left', 'left', icon: Icons.keyboard_arrow_left_rounded, look: _Look.arrow),
      _Key('Down', 'down', icon: Icons.keyboard_arrow_down_rounded, look: _Look.arrow),
      _Key('Right', 'right', icon: Icons.keyboard_arrow_right_rounded, look: _Look.arrow),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final row in _rows) ...[
        if (row != _rows.first) const Gap(6),
        Row(children: [
          for (final k in row) ...[
            if (k != row.first) const Gap(6),
            Expanded(
              child: Semantics(
                button: true,
                label: tr(k.name),
                excludeSemantics: true,
                onTap: () => onKey(k),
                child: Press(
                  color: switch (k.look) { _Look.plain => Raised.control(context), _Look.arrow => c.secondaryContainer, _Look.enter => c.primary },
                  radius: BorderRadius.circular(k.look == _Look.enter ? 23 : 16),
                  onTap: () {
                    tick();
                    onKey(k);
                  },
                  child: SizedBox(
                    height: 46,
                    child: Center(
                      child: k.icon != null
                          ? Icon(k.icon, size: 22, color: switch (k.look) { _Look.plain => c.onSurface, _Look.arrow => c.onSecondaryContainer, _Look.enter => c.onPrimary })
                          : Txt(tr(k.label), 14.5, w: 550, color: c.onSurface),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ]),
      ],
    ]);
  }
}
