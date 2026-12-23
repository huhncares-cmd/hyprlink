import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/terminal_panel.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  // The seed comes from the wallpaper, so it can be anything.
  const seeds = {
    'default': HyprPalette.defaultSeed,
    'almost white': Color(0xFFE8F0FF),
    'almost black': Color(0xFF14101E),
    'yellow': Color(0xFFFFE100),
    'green': Color(0xFF00FF6A),
    'red': Color(0xFFD00000),
    'grey': Color(0xFF808080),
  };

  for (final MapEntry(key: name, value: seed) in seeds.entries) {
    for (final dark in const [true, false]) {
      test('text stays readable (seed $name, ${dark ? 'dark' : 'light'})', () {
        final c = HyprPalette(seed: seed, isDark: dark).scheme;
        for (final (what, ink, paper) in [
          ('text on the page', c.onSurface, c.surface),
          ('text on keys', c.onSurface, c.surfaceContainerHighest),
          ('small text on keys', c.onSurfaceVariant, c.surfaceContainerHighest),
          ('main button', c.onPrimary, c.primary),
          ('button', c.onSecondaryContainer, c.secondaryContainer),
          ('clipboard card', c.onPrimaryContainer, c.primaryContainer),
          ('offline pill', c.onErrorContainer, c.errorContainer),
        ]) {
          expect(_contrast(ink, paper), greaterThanOrEqualTo(4.5), reason: what);
        }

        final t = hyprTerminalTheme(c);
        for (final ink in [t.foreground, t.red, t.green, t.yellow, t.blue, t.magenta, t.cyan, t.white]) {
          expect(_contrast(ink, t.background), greaterThanOrEqualTo(4.5), reason: 'terminal $ink');
        }
      });
    }
  }

  group('the palette of the PC', () {
    test('uses the seed', () {
      final p = HyprPalette.fromJson(const {'seed': '#3366CC', 'accent': '#FF0000', 'isDark': false});
      expect(p, const HyprPalette(seed: Color(0xFF3366CC), isDark: false));
    });

    test('of a desktop before 3.0 falls back to its accent and background', () {
      final p = HyprPalette.fromJson(const {'accent': '#7AA2F7', 'bgBase': '#F4F4FA'});
      expect(p, const HyprPalette(seed: Color(0xFF7AA2F7), isDark: false));
    });

    test('survives a restart of the app', () {
      const p = HyprPalette(seed: Color(0xFF0366CC), isDark: false);
      expect(HyprPalette.fromJson(p.toJson()), p);
    });

    test('ignores what is not a colour', () {
      expect(HyprPalette.fromJson(const {'seed': 'javascript:1', 'accent': 12}), const HyprPalette());
    });
  });
}
