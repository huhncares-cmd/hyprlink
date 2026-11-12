import 'package:flutter/material.dart';

import '../theme/hypr_theme.dart';

/// Rounded square with a tinted background and a centred icon (section headers, tiles).
class IconBadge extends StatelessWidget {
  final IconData icon;
  final Color? tint;
  final double size;

  const IconBadge(this.icon, {super.key, this.tint, this.size = 32});

  @override
  Widget build(BuildContext context) {
    final c = tint ?? HyprTheme.accent;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(icon, size: size * 0.55, color: c),
    );
  }
}

/// Content card with an optional header (icon badge, title, subtitle, trailing actions).
class Section extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final IconData? icon;
  final Color? tint;
  final List<Widget> actions;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const Section({
    super.key,
    this.title,
    this.subtitle,
    this.icon,
    this.tint,
    this.actions = const [],
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: HyprTheme.bgSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: HyprTheme.borderSubtle.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null || actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (icon != null) ...[IconBadge(icon!, tint: tint), const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title ?? '', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary, height: 1.2)),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: HyprTheme.textMuted, height: 1.2)),
                          ),
                      ],
                    ),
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

/// Small rounded key/shortcut button with optional leading icon; content is centred.
class KeyChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool mono;
  final IconData? icon;

  const KeyChip(this.label, {super.key, required this.onTap, this.mono = true, this.icon});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: HyprTheme.bgElevated,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 38,
          constraints: const BoxConstraints(minWidth: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) Icon(icon, size: label.isEmpty ? 19 : 16, color: label.isEmpty ? HyprTheme.textPrimary : HyprTheme.accent),
            if (icon != null && label.isNotEmpty) const SizedBox(width: 6),
            if (label.isNotEmpty)
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.0, fontFamily: mono ? 'monospace' : null, color: HyprTheme.textPrimary)),
          ]),
        ),
      ),
    );
  }
}

/// On/off option that makes its state obvious: accent fill, border and check mark when on.
class OptionChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final ValueChanged<bool> onChanged;

  const OptionChip({super.key, required this.label, required this.icon, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? HyprTheme.accent : HyprTheme.textMuted;
    return Material(
      color: selected ? HyprTheme.accent.withValues(alpha: 0.18) : Colors.transparent,
      shape: StadiumBorder(side: BorderSide(color: selected ? HyprTheme.accent.withValues(alpha: 0.7) : HyprTheme.borderFocus)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => onChanged(!selected),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(selected ? Icons.check_circle_rounded : icon, size: 16, color: fg),
            const SizedBox(width: 6),
            Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false, style: TextStyle(fontSize: 12.5, height: 1.0, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: fg)),
          ]),
        ),
      ),
    );
  }
}

/// Tile with an icon above a label (quick actions); content centred both ways.
class ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? tint;

  const ActionTile({super.key, required this.icon, required this.label, required this.onTap, this.tint});

  @override
  Widget build(BuildContext context) {
    final c = tint ?? HyprTheme.accent;
    return Material(
      color: HyprTheme.bgElevated,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          height: 76,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 22, color: c),
            const SizedBox(height: 8),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, height: 1.0, color: HyprTheme.textSecondary)),
          ]),
        ),
      ),
    );
  }
}

/// Grid of [ActionTile]s with a fixed number of columns.
class ActionGrid extends StatelessWidget {
  final List<ActionTile> tiles;
  final int columns;

  const ActionGrid({super.key, required this.tiles, this.columns = 4});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += columns) {
      final row = tiles.sublist(i, (i + columns).clamp(0, tiles.length));
      rows.add(Row(children: [
        for (var j = 0; j < columns; j++) ...[
          if (j > 0) const SizedBox(width: 8),
          Expanded(child: j < row.length ? row[j] : const SizedBox()),
        ],
      ]));
      if (i + columns < tiles.length) rows.add(const SizedBox(height: 8));
    }
    return Column(children: rows);
  }
}

/// Icon + slider + value, all vertically centred on one line.
class LabeledSlider extends StatelessWidget {
  final IconData icon;
  final double value;
  final double min;
  final double max;
  final String valueLabel;
  final Color? iconColor;
  final VoidCallback? onIconTap;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  const LabeledSlider({
    super.key,
    required this.icon,
    required this.value,
    this.min = 0,
    this.max = 100,
    required this.valueLabel,
    this.iconColor,
    this.onIconTap,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(
          width: 40,
          height: 40,
          child: IconButton(
            padding: EdgeInsets.zero,
            onPressed: onIconTap,
            icon: Icon(icon, size: 20, color: iconColor ?? HyprTheme.textSecondary),
          ),
        ),
        Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged, onChangeEnd: onChangeEnd)),
        SizedBox(
          width: 44,
          child: Text(valueLabel,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12.5, color: HyprTheme.textSecondary, fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      ]),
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
  Widget build(BuildContext context) => SizedBox(
        width: 40,
        height: 40,
        child: IconButton(
          padding: EdgeInsets.zero,
          icon: Icon(icon, size: 20, color: color ?? HyprTheme.textSecondary),
          tooltip: tooltip,
          onPressed: onPressed,
        ),
      );
}

/// Bottom navigation without animations: every destination always shows icon and label,
/// the selected one gets an accent pill behind its icon.
class HyprNavBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelected;
  final List<(IconData, IconData, String)> items;

  const HyprNavBar({super.key, required this.selected, required this.onSelected, required this.items});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: HyprTheme.bgSurface,
        border: Border(top: BorderSide(color: HyprTheme.borderSubtle.withValues(alpha: 0.7))),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 68,
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => onSelected(i),
                  splashFactory: NoSplash.splashFactory,
                  highlightColor: Colors.transparent,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Container(
                      width: 56,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: i == selected ? HyprTheme.accent.withValues(alpha: 0.2) : Colors.transparent,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(i == selected ? items[i].$2 : items[i].$1, size: 22, color: i == selected ? HyprTheme.accent : HyprTheme.textMuted),
                    ),
                    const SizedBox(height: 4),
                    Text(items[i].$3,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.0,
                          fontWeight: i == selected ? FontWeight.w600 : FontWeight.w500,
                          color: i == selected ? HyprTheme.textPrimary : HyprTheme.textMuted,
                        )),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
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

String formatDuration(num seconds) {
  final s = seconds.round().clamp(0, 359999);
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  return '${h > 0 ? '$h:' : ''}$mm:${sec.toString().padLeft(2, '0')}';
}
