import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/hypr_theme.dart';

/// One line (or [lines]) of text in the app font. Without [color] it takes the colour around it.
class Txt extends StatelessWidget {
  final String text;
  final double size;
  final double w;
  final double round;
  final double h;
  final Color? color;
  final int lines;
  final TextAlign? align;

  const Txt(this.text, this.size, {super.key, this.w = 400, this.round = 0, this.h = 1.25, this.color, this.lines = 1, this.align});

  @override
  Widget build(BuildContext context) =>
      Text(text, maxLines: lines, overflow: TextOverflow.ellipsis, textAlign: align, style: flex(size, w: w, round: round, h: h, color: color));
}

class Gap extends StatelessWidget {
  final double size;
  const Gap(this.size, {super.key});

  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size);
}

/// Marks everything that lies on a pulled-up sheet: it needs one step lighter surfaces.
class Raised extends InheritedWidget {
  const Raised({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Raised>() != null;

  /// Surface of keys, fields and segments.
  static Color control(BuildContext context) => of(context) ? context.c.surfaceContainerHighest : context.c.surfaceContainerHigh;

  /// Surface of grouped rows.
  static Color row(BuildContext context) => of(context) ? context.c.surfaceContainerHighest : context.c.surfaceContainer;

  @override
  bool updateShouldNotify(Raised oldWidget) => false;
}

/// Filled, rounded and tappable. The corners tighten while a finger is on it.
class Press extends StatefulWidget {
  final Color color;
  final BorderRadius radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  const Press({super.key, required this.color, required this.radius, this.onTap, this.onLongPress, required this.child});

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;

  static Radius _tight(Radius r) => Radius.circular(r.x > 14 ? 14 : r.x);

  @override
  Widget build(BuildContext context) {
    final r = widget.radius;
    final goal = _down ? BorderRadius.only(topLeft: _tight(r.topLeft), topRight: _tight(r.topRight), bottomLeft: _tight(r.bottomLeft), bottomRight: _tight(r.bottomRight)) : r;
    return TweenAnimationBuilder<BorderRadius?>(
      tween: BorderRadiusTween(end: goal),
      duration: Duration(milliseconds: _down ? 90 : 220),
      curve: Curves.easeOut,
      builder: (context, radius, child) => Material(color: widget.color, borderRadius: radius, clipBehavior: Clip.antiAlias, child: child),
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onHighlightChanged: (v) => setState(() => _down = v),
        child: widget.child,
      ),
    );
  }
}

/// Button with a label. [Pill.main] is the one action that matters on the page.
class Pill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double height;
  final double size;
  final bool busy;
  final Color? bg;
  final Color? fg;
  final EdgeInsetsGeometry padding;
  final bool _main;

  const Pill(this.label, {super.key, this.icon, this.onTap, this.onLongPress, this.height = 48, this.size = 15, this.busy = false, this.bg, this.fg, this.padding = const EdgeInsets.symmetric(horizontal: 18)})
      : _main = false;

  const Pill.main(this.label, {super.key, this.icon, this.onTap, this.onLongPress, this.height = 48, this.size = 15, this.busy = false, this.padding = const EdgeInsets.symmetric(horizontal: 18)})
      : _main = true,
        bg = null,
        fg = null;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ink = fg ?? (_main ? c.onPrimary : c.onSecondaryContainer);
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null && !busy ? 0.5 : 1,
        child: Press(
          color: bg ?? (_main ? c.primary : c.secondaryContainer),
          radius: BorderRadius.circular(height / 2),
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: padding,
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                if (busy) ...[
                  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink)),
                  const Gap(10),
                ] else if (icon != null) ...[
                  Icon(icon, size: 20, color: ink),
                  const Gap(8),
                ],
                Flexible(child: Txt(label, size, w: 550, color: ink)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round (or slightly wide) button that only shows an icon; [tip] names it for everyone else.
class RoundButton extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double size;
  final double? width;
  final double iconSize;
  final Color? bg;
  final Color? fg;
  final bool busy;

  const RoundButton(this.icon, {super.key, required this.tip, this.onTap, this.onLongPress, this.size = 48, this.width, this.iconSize = 24, this.bg, this.fg, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final ink = fg ?? context.c.onSecondaryContainer;
    return Tooltip(
      message: tip,
      excludeFromSemantics: true,
      triggerMode: onLongPress == null ? TooltipTriggerMode.longPress : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: tip,
        child: Press(
          color: bg ?? context.c.secondaryContainer,
          radius: BorderRadius.circular(size / 2),
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox(
            width: width ?? size,
            height: size,
            child: busy
                ? Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink)))
                : Icon(icon, size: iconSize, color: ink),
          ),
        ),
      ),
    );
  }
}

/// Bare icon for headings and rows.
class IconAction extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final Color? color;

  const IconAction(this.icon, {super.key, required this.tip, this.onTap, this.color});

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 24),
        color: color ?? context.c.onSurfaceVariant,
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
      );
}

class CircleAction {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const CircleAction(this.label, this.icon, this.onTap, {this.onLongPress});
}

/// Round buttons with their name below, four in a row like in the share menu.
class Circles extends StatelessWidget {
  final List<CircleAction> items;
  final double size;

  const Circles(this.items, {super.key, this.size = 56});

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (var row = 0; row < items.length; row += 4) ...[
        if (row > 0) const Gap(12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = row; i < row + 4; i++)
            Expanded(
              child: i >= items.length
                  ? const SizedBox()
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: items[i].onTap,
                      child: Column(children: [
                        RoundButton(items[i].icon, tip: items[i].label, size: size, width: size + 14, onTap: items[i].onTap, onLongPress: items[i].onLongPress),
                        const Gap(6),
                        ExcludeSemantics(child: Txt(items[i].label, 13, w: 450, color: context.c.onSurfaceVariant)),
                      ]),
                    ),
            ),
        ]),
      ],
    ]);
  }
}

/// Buttons that belong together. The chosen one is filled and also shaped differently.
class Segments extends StatelessWidget {
  final List<(IconData?, String?)> items;
  final List<String>? tips;
  final int selected;
  final ValueChanged<int> onTap;
  final double height;
  final double size;
  final double inner;
  final List<int>? flex;
  final Color? bg;
  final Color? fg;

  const Segments(this.items, {super.key, this.tips, this.selected = -1, required this.onTap, this.height = 48, this.size = 15, this.inner = 10, this.flex, this.bg, this.fg});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final full = Radius.circular(height > 68 ? 34 : height / 2), small = Radius.circular(inner);
    return Row(children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) const Gap(3),
        Expanded(
          flex: flex?[i] ?? 1,
          child: Semantics(
            button: true,
            selected: i == selected,
            label: tips?[i],
            child: Press(
              color: i == selected ? c.primary : bg ?? Raised.control(context),
              radius: i == selected ? BorderRadius.all(full) : BorderRadius.horizontal(left: i == 0 ? full : small, right: i == items.length - 1 ? full : small),
              onTap: () => onTap(i),
              child: SizedBox(
                height: height,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (items[i].$1 != null)
                    Icon(items[i].$1, size: items[i].$2 != null && size < 14 ? 18 : 21, color: i == selected ? c.onPrimary : fg ?? c.onSurface),
                  if (items[i].$1 != null && items[i].$2 != null) const Gap(5),
                  if (items[i].$2 != null)
                    Flexible(child: Txt(items[i].$2!, size, w: i == selected ? 600 : 500, color: i == selected ? c.onPrimary : fg ?? c.onSurface)),
                ]),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}

/// Rows that belong together: big corners outside, small ones between them.
class Group extends StatelessWidget {
  final List<Widget> children;
  final Color? color;

  const Group(this.children, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    const outer = Radius.circular(26), inner = Radius.circular(6);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const Gap(3),
        Material(
          color: color ?? Raised.row(context),
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.vertical(top: i == 0 ? outer : inner, bottom: i == children.length - 1 ? outer : inner),
          child: children[i],
        ),
      ],
    ]);
  }
}

class GroupRow extends StatelessWidget {
  final String title;
  final String? sub;
  final IconData? icon;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool chevron;
  final bool danger;
  final bool selected;
  final bool code;
  final int subLines;
  final double minHeight;

  const GroupRow(this.title, {super.key, this.sub, this.icon, this.leading, this.trailing, this.onTap, this.onLongPress, this.chevron = false, this.danger = false, this.selected = false, this.code = false, this.subLines = 1, this.minHeight = 60});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final lead = leading ?? (icon == null ? null : Icon(icon, color: danger ? c.error : selected ? c.onSecondaryContainer : c.primary));
    final ink = danger ? c.error : selected ? c.onSecondaryContainer : c.onSurface;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Ink(
        color: selected ? c.secondaryContainer : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(18, 9, trailing == null ? 18 : 10, 9),
            child: Row(children: [
              if (lead != null) ...[lead, const Gap(16)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  code ? Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(14.5, color: ink)) : Txt(title, 16, w: 450, color: ink),
                  if (sub != null && sub!.isNotEmpty) Txt(sub!, 13.5, lines: subLines, color: selected ? c.onSecondaryContainer : c.onSurfaceVariant),
                ]),
              ),
              if (trailing != null) ...[const Gap(8), trailing!],
              if (chevron) ...[const Gap(8), const Icon(Icons.chevron_right_rounded)],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Row with a switch; the whole row is the target.
class ToggleRow extends StatelessWidget {
  final String title;
  final String? sub;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;

  const ToggleRow(this.title, {super.key, this.sub, this.icon, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: GroupRow(title, sub: sub, subLines: 4, icon: icon, onTap: () => onChanged(!value), trailing: Switch(value: value, onChanged: onChanged)),
      );
}

/// Title above a group.
class Heading extends StatelessWidget {
  final String text;
  final List<Widget> trailing;
  final VoidCallback? onTap;

  const Heading(this.text, {super.key, this.trailing = const [], this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = Txt(text, 15, w: 600, color: context.c.onSurface);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 0, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34),
        child: Row(children: [
          Expanded(
            child: onTap == null
                ? label
                : Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: label), const Gap(4), const Icon(Icons.expand_more_rounded, size: 20)]),
                      ),
                    ),
                  ),
          ),
          ...trailing,
        ]),
      ),
    );
  }
}

/// Android's thick slider: the icon sits in the filled part, the value in the empty one.
class LevelSlider extends StatelessWidget {
  final IconData icon;
  final String name;
  final double value;
  final double min;
  final double max;

  /// Small line in the track where the normal range ends.
  final double? mark;
  final String Function(double value) text;
  final bool quiet;
  final VoidCallback? onIconTap;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  const LevelSlider({super.key, required this.icon, required this.name, required this.value, this.min = 0, this.max = 100, this.mark, required this.text, this.quiet = false, this.onIconTap, required this.onChanged, this.onChangeEnd});

  static const _height = 52.0, _iconZone = 52.0;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final on = quiet ? c.secondary : c.primary, onInk = quiet ? c.onSecondary : c.onPrimary;
    final share = ((value - min) / (max - min)).clamp(0.0, 1.0);
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxWidth - 16;
      final filled = room * share;
      final iconInside = filled >= 46;
      double at(double x) => (min + (x / box.maxWidth).clamp(0.0, 1.0) * (max - min)).clamp(min, max);
      double next(double by) => (value + by * (max - min)).clamp(min, max);
      void set(double to) {
        onChanged(to);
        onChangeEnd?.call(to);
      }

      final markAt = mark == null ? null : room * (mark! - min) / (max - min) - filled;

      return Semantics(
        slider: true,
        label: name,
        value: text(value),
        increasedValue: text(next(0.05)),
        decreasedValue: text(next(-0.05)),
        onIncrease: () => set(next(0.05)),
        onDecrease: () => set(next(-0.05)),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (onIconTap != null && d.localPosition.dx < _iconZone) return onIconTap!();
            set(at(d.localPosition.dx));
          },
          onHorizontalDragUpdate: (d) => onChanged(at(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onChangeEnd?.call(value),
          child: ExcludeSemantics(
            child: SizedBox(
              height: _height + 8,
              child: Row(children: [
                Container(
                  width: filled,
                  height: _height,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.only(left: iconInside ? 15 : 0),
                  decoration: BoxDecoration(color: on, borderRadius: const BorderRadius.horizontal(left: Radius.circular(_height * .34), right: Radius.circular(5))),
                  child: iconInside ? Icon(icon, size: 23, color: onInk) : null,
                ),
                const Gap(6),
                Container(width: 4, decoration: BoxDecoration(color: on, borderRadius: BorderRadius.circular(2))),
                const Gap(6),
                Expanded(
                  child: Container(
                    height: _height,
                    decoration: BoxDecoration(color: Raised.control(context), borderRadius: const BorderRadius.horizontal(right: Radius.circular(_height * .34), left: Radius.circular(5))),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(alignment: Alignment.center, children: [
                      if (!iconInside) Positioned(left: 10, child: Icon(icon, size: 23, color: c.onSurfaceVariant)),
                      if (markAt != null && markAt > 12 && share < 0.86)
                        Positioned(left: markAt, child: Container(width: 3, height: 14, decoration: BoxDecoration(color: c.outline, borderRadius: BorderRadius.circular(2)))),
                      if (share < 0.86) Positioned(right: 16, child: Txt(text(value), 14.5, w: 550, color: c.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

/// Text field in the shape of a pill.
class Field extends StatelessWidget {
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final IconData? icon;
  final List<Widget> trailing;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final int maxLines;
  final int? maxLength;
  final bool autofocus;
  final TextInputType? keyboardType;
  final TextInputAction? action;
  final Color? bg;
  final double minHeight;

  const Field({super.key, this.controller, this.focusNode, required this.hint, this.icon, this.trailing = const [], this.onSubmitted, this.onChanged, this.maxLines = 1, this.maxLength, this.autofocus = false, this.keyboardType, this.action, this.bg, this.minHeight = 54});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: EdgeInsets.only(left: icon == null ? 20 : 16, right: trailing.isEmpty ? 20 : 6),
      decoration: BoxDecoration(color: bg ?? Raised.control(context), borderRadius: BorderRadius.circular(27)),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 22), const Gap(12)],
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            minLines: 1,
            maxLines: maxLines,
            maxLength: maxLength,
            keyboardType: keyboardType,
            textInputAction: action,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            style: flex(16, color: c.onSurface, h: 1.35),
            decoration: InputDecoration(
              isCollapsed: true,
              counterText: '',
              border: InputBorder.none,
              hintText: hint,
              hintStyle: flex(16, color: c.onSurfaceVariant, h: 1.35),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        ...trailing,
      ]),
    );
  }
}

/// Short message on a coloured card, e.g. an error under a form.
class Notice extends StatelessWidget {
  final String text;
  final IconData icon;
  final bool error;

  const Notice(this.text, {super.key, this.icon = Icons.error_outline_rounded, this.error = true});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ink = error ? c.onErrorContainer : c.onTertiaryContainer;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 18, 12),
      decoration: BoxDecoration(color: error ? c.errorContainer : c.tertiaryContainer, borderRadius: BorderRadius.circular(22)),
      child: Row(children: [
        Icon(icon, size: 22, color: ink),
        const Gap(12),
        Expanded(child: Text(text, style: flex(14, w: 450, h: 1.35, color: ink))),
      ]),
    );
  }
}

class Hint extends StatelessWidget {
  final String text;
  const Hint(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Text(text, style: flex(14, h: 1.4, color: context.c.onSurfaceVariant)),
      );
}

/// Big page title with whatever belongs to its right.
class PageTop extends StatelessWidget {
  final String title;
  final VoidCallback? onBack;
  final List<Widget> trailing;

  const PageTop(this.title, {super.key, this.onBack, this.trailing = const []});

  @override
  Widget build(BuildContext context) => SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(onBack == null ? 22 : 12, 12, 16, 12),
          child: Row(children: [
            if (onBack != null) ...[
              RoundButton(Icons.arrow_back_rounded, tip: tr('Back'), size: 44, onTap: onBack, bg: context.c.surfaceContainerHigh, fg: context.c.onSurface),
              const Gap(14),
            ],
            Expanded(child: Semantics(header: true, child: Txt(title, onBack == null ? 32 : 28, w: 600, round: 100, color: context.c.onSurface))),
            ...trailing,
          ]),
        ),
      );
}

/// Full-size card with one message and what to do about it (PC away, locked, nothing enabled).
class BigCard extends StatelessWidget {
  final String title;
  final String text;
  final List<Widget> children;

  const BigCard({super.key, required this.title, required this.text, this.children = const []});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(color: context.c.surfaceContainerHigh, borderRadius: BorderRadius.circular(32)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Txt(title, 26, w: 600, round: 100, lines: 3, color: context.c.onSurface),
          const Gap(10),
          Text(text, style: flex(16, h: 1.4, color: context.c.onSurfaceVariant)),
          if (children.isNotEmpty) const Gap(24),
          ...children,
        ]),
      );
}

/// Bottom navigation: icon and name are always visible, the current page has the filled pill.
class HyprNavBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelected;
  final List<(IconData, IconData, String)> items;

  const HyprNavBar({super.key, required this.selected, required this.onSelected, required this.items});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ColoredBox(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 76,
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == selected,
                  child: InkResponse(
                    onTap: () => onSelected(i),
                    radius: 40,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      SizedBox(
                        height: 32,
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            width: i == selected ? 60 : 36,
                            height: 32,
                            decoration: BoxDecoration(color: i == selected ? c.primary : c.primary.withValues(alpha: 0), borderRadius: BorderRadius.circular(16)),
                            child: Icon(i == selected ? items[i].$2 : items[i].$1, size: 23, color: i == selected ? c.onPrimary : c.onSurfaceVariant),
                          ),
                        ),
                      ),
                      const Gap(4),
                      Txt(items[i].$3, 12.5, w: i == selected ? 650 : 500, color: i == selected ? c.onSurface : c.onSurfaceVariant),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Little bar that says "you can pull here".
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.only(top: 11, bottom: 13),
          width: 36,
          height: 4,
          decoration: BoxDecoration(color: context.c.outline, borderRadius: BorderRadius.circular(2)),
        ),
      );
}

/// Opens [builder] on a sheet from below.
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: context.c.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (ctx) => Raised(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [const SheetHandle(), Flexible(child: builder(ctx))]),
        ),
      ),
    );

/// Title and content of a sheet; long content scrolls.
class SheetBody extends StatelessWidget {
  final String title;
  final String? sub;
  final List<Widget> trailing;
  final List<Widget> children;

  const SheetBody({super.key, required this.title, this.sub, this.trailing = const [], required this.children});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + MediaQuery.viewPaddingOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 0, 14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Txt(title, 24, w: 600, round: 100, lines: 2, color: context.c.onSurface),
                  if (sub != null && sub!.isNotEmpty) Txt(sub!, 14, lines: 2, color: context.c.onSurfaceVariant),
                ]),
              ),
              ...trailing,
            ]),
          ),
          ...children,
        ]),
      );
}

/// Asks before something that cannot be undone. Returns true for [action].
Future<bool> confirm(BuildContext context, {required String title, String? text, Widget? content, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: content ?? (text == null ? null : Text(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    ) ==
    true;

PopupMenuItem<T> menuItem<T>(BuildContext context, T value, String label, {IconData? icon, bool danger = false}) {
  final ink = danger ? context.c.error : context.c.onSurface;
  return PopupMenuItem<T>(
    value: value,
    child: Row(children: [
      if (icon != null) ...[Icon(icon, size: 22, color: danger ? ink : context.c.onSurfaceVariant), const Gap(14)],
      Flexible(child: Txt(label, 15.5, w: 450, color: ink)),
    ]),
  );
}

void toast(BuildContext context, String text, {String? action, VoidCallback? onAction}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      duration: Duration(seconds: action == null ? 2 : 6),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction ?? () {}),
    ));
}

void tick() => HapticFeedback.selectionClick();

String formatBytes(num n) {
  if (n < 1024) return '$n B';
  var v = n / 1024;
  for (final unit in const ['KB', 'MB', 'GB']) {
    if (v < 1024 || unit == 'GB') return '${decimal(v, v < 10 ? 1 : 0)} $unit';
    v /= 1024;
  }
  return '';
}

String formatDuration(num seconds) {
  final s = seconds.round().clamp(0, 359999);
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  return '${h > 0 ? '$h:' : ''}$mm:${sec.toString().padLeft(2, '0')}';
}
