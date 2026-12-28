import 'package:flutter/material.dart';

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

/// The keys a phone keyboard lacks, laid out like the right end of a real one.
class KeyGrid extends StatelessWidget {
  final HyprApiClient api;
  const KeyGrid({super.key, required this.api});

  static const _rows = [
    [
      _Key('Escape', 'esc', label: 'Esc'),
      _Key('Tab', 'tab', label: 'Tab'),
      _Key('F11', 'f11', label: 'F11'),
      _Key('Super', 'super', label: 'Super'),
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
                onTap: () => api.sendKeyboard(key: k.key, mods: k.mods),
                child: Press(
                  color: switch (k.look) { _Look.plain => Raised.control(context), _Look.arrow => c.secondaryContainer, _Look.enter => c.primary },
                  radius: BorderRadius.circular(k.look == _Look.enter ? 23 : 16),
                  onTap: () {
                    tick();
                    api.sendKeyboard(key: k.key, mods: k.mods);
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
