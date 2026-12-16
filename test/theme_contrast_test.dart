import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/theme/hypr_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Color _labelColor(WidgetTester tester, String label) {
  final text = tester.widget<RichText>(find.descendant(of: find.text(label), matching: find.byType(RichText)).first);
  return text.text.style!.color!;
}

void main() {
  const palettes = {
    'default': HyprPalette(),
    // Wallpaper-derived palettes can bring a very light or a very dark accent.
    'light accent': HyprPalette(accent: Color(0xFFE8F0FF)),
    'dark accent': HyprPalette(accent: Color(0xFF2A1A5E)),
  };

  for (final entry in palettes.entries) {
    testWidgets('selected and unselected ChoiceChip labels are readable (${entry.key})', (tester) async {
      final theme = HyprTheme.buildTheme(entry.value);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(children: [
            ChoiceChip(label: const Text('Browser'), selected: true, onSelected: (_) {}),
            ChoiceChip(label: const Text('Terminal'), selected: false, onSelected: (_) {}),
          ]),
        ),
      ));

      final chipColor = theme.chipTheme.color!;
      final selectedBg = chipColor.resolve({WidgetState.selected})!;
      final unselectedBg = chipColor.resolve(<WidgetState>{})!;

      expect(_contrast(_labelColor(tester, 'Browser'), selectedBg), greaterThanOrEqualTo(4.5));
      expect(_contrast(_labelColor(tester, 'Terminal'), unselectedBg), greaterThanOrEqualTo(4.5));
    });
  }
}
