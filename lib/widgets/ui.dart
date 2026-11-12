import 'package:flutter/material.dart';

import '../theme/hypr_theme.dart';

/// Content block with an optional small heading and trailing actions.
class Section extends StatelessWidget {
  final String? title;
  final List<Widget> actions;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const Section({super.key, this.title, this.actions = const [], required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(color: HyprTheme.bgSurface, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null || actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title ?? '', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                  ),
                  ...actions,
                ],
              ),
            ),
          child,
        ],
      ),
    );
  }
}

/// Small rounded key/shortcut button.
class KeyChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool mono;

  const KeyChip(this.label, {super.key, required this.onTap, this.mono = true});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: HyprTheme.bgElevated,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Text(label, style: TextStyle(fontSize: 13, fontFamily: mono ? 'monospace' : null, color: HyprTheme.textPrimary)),
        ),
      ),
    );
  }
}

class Hint extends StatelessWidget {
  final String text;
  const Hint(this.text, {super.key});

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(text, style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)));
}

class SmallIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;

  const SmallIconButton(this.icon, {super.key, this.onPressed, this.tooltip, this.color});

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 20, color: color ?? HyprTheme.textSecondary),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        onPressed: onPressed,
      );
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

String formatBytes(num n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}
