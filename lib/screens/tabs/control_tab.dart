import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/native.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/key_grid.dart';
import '../../widgets/macro_pad.dart';
import '../../widgets/media_player.dart';
import '../../widgets/pc_pill.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Trackpad over the whole page. The bar below it never moves: a tap opens keyboard, macros,
/// workspaces or sound above it, a tap on another one switches, a second tap closes it again.
class ControlTab extends StatefulWidget {
  final AppState state;
  final bool active;
  const ControlTab({super.key, required this.state, this.active = true});

  @override
  State<ControlTab> createState() => _ControlTabState();
}

typedef _Panel = ({String id, String label, IconData icon});

class _ControlTabState extends State<ControlTab> with SingleTickerProviderStateMixin {
  static const _panels = <_Panel>[
    (id: 'keyboard', label: 'Keyboard', icon: Icons.keyboard_rounded),
    (id: 'macropad', label: 'Macros', icon: Icons.apps_rounded),
    (id: 'workspaces', label: 'Spaces', icon: Icons.view_carousel_rounded),
    (id: 'media', label: 'Sound', icon: Icons.volume_up_rounded),
  ];

  /// All panels are equally high, so nothing jumps when switching.
  static const _panelHeight = 240.0, _barHeight = 60.0 + 14 + 14;

  /// Smallest trackpad with its buttons that is still useful next to a panel.
  static const _padMin = 185.0;

  static const _speedKey = 'pointer_speed', _enterKey = 'send_enter';

  late final AnimationController _reveal;
  String _panel = 'keyboard';
  bool _open = false;
  double _speed = 1.8;
  bool _sendEnter = true;
  int _brightness = -1;
  final _text = TextEditingController();

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))..addStatusListener((_) => setState(() {}));
    Native.secureGet(_speedKey).then((v) {
      final speed = double.tryParse(v ?? '');
      if (mounted && speed != null) setState(() => _speed = speed.clamp(0.5, 3.5));
    });
    Native.secureGet(_enterKey).then((v) {
      if (mounted && v == '0') setState(() => _sendEnter = false);
    });
    if (s.moduleEnabled('media')) {
      s.api.fetchBrightness().then((v) {
        if (mounted) setState(() => _brightness = v);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _text.dispose();
    super.dispose();
  }

  void _type() {
    if (_text.text.isEmpty) return;
    s.api.sendKeyboard(text: _text.text, enter: _sendEnter);
    _text.clear();
  }

  void _close() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _open = false);
    _reveal.reverse();
  }

  void _select(String id, {required String current, required bool open, required bool canClose}) {
    tick();
    if (canClose && open && id == current) return _close();
    if (_panel != id) FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _panel = id;
      _open = true;
    });
    _reveal.forward();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final pad = s.moduleEnabled('trackpad');
        final panels = [for (final p in _panels) if (s.moduleEnabled(p.id)) p];
        // The desktop can switch parts off while their panel is open.
        final current = math.max(panels.indexWhere((p) => p.id == _panel), 0);
        final open = panels.isNotEmpty && (!pad || _open);
        return PopScope(
          canPop: !(widget.active && pad && open),
          onPopInvokedWithResult: (popped, _) {
            if (!popped && widget.active && open) _close();
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageTop('Control', trailing: [
              if (pad || s.moduleEnabled('keyboard')) ...[
                RoundButton(Icons.tune_rounded, tip: 'Trackpad and keyboard settings', size: 42, iconSize: 21, bg: context.c.surfaceContainerHigh, fg: context.c.onSurface, onTap: _openSettings),
                const Gap(8),
              ],
              PcPill(state: s),
            ]),
            Expanded(child: LayoutBuilder(builder: (context, box) => _layout(box.maxHeight, pad: pad, panels: panels, current: current, open: open))),
          ]),
        );
      },
    );
  }

  Widget _layout(double height, {required bool pad, required List<_Panel> panels, required int current, required bool open}) {
    final bar = panels.isEmpty || (panels.length == 1 && !pad) ? 0.0 : _barHeight;
    final room = math.max(height - bar, 0.0);
    // With the phone keyboard open there is little room: the panel then takes all of it.
    final full = !pad || room - _padMin < 170 ? room : math.min(_panelHeight, room - _padMin);
    return AnimatedBuilder(
      animation: _reveal,
      builder: (context, content) {
        final t = pad ? Curves.easeOutCubic.transform(_reveal.value) : 1.0;
        final panel = panels.isEmpty ? 0.0 : full * t;
        final above = room - panel;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: above, child: pad && above > 100 ? _top(lerpDouble(66, 52, t)!) : null),
          if (panels.isNotEmpty)
            Expanded(
              child: Material(
                color: context.c.surfaceContainer,
                clipBehavior: Clip.antiAlias,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                child: Raised(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(
                      height: panel,
                      child: Offstage(
                        offstage: t == 0,
                        child: OverflowBox(alignment: Alignment.topCenter, minHeight: full, maxHeight: full, child: content),
                      ),
                    ),
                    if (bar > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: _PanelBar(panels, open: open ? current : -1, locked: s.moduleVaultLocked, canClose: pad, onTap: (i) => _select(panels[i].id, current: panels[current].id, open: open, canClose: pad)),
                      ),
                  ]),
                ),
              ),
            ),
        ]);
      },
      // Every panel stays alive, so a running timer or half-typed text survives switching.
      child: panels.isEmpty ? null : IndexedStack(index: current, sizing: StackFit.expand, children: [for (final p in panels) _panelPage(p)]),
    );
  }

  Widget _top(double buttons) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: s.moduleVaultLocked('trackpad')
            ? Center(child: SingleChildScrollView(child: _gate('trackpad')))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: Trackpad(state: s, speed: _speed)),
                const Gap(3),
                MouseButtons(state: s, height: buttons),
              ]),
      );

  Widget _gate(String name) => VaultGate(
        state: s,
        purpose: s.strictLocked ? 'Everything on this PC needs your fingerprint.' : 'Your PC asks for your fingerprint before you can use this: $name.',
        child: const SizedBox.shrink(),
      );

  Widget _panelPage(_Panel p) {
    if (s.moduleVaultLocked(p.id)) return SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: _gate(p.label.toLowerCase()));
    if (p.id == 'workspaces') return Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: _workspaces());
    return SingleChildScrollView(
      // The heading of the macros brings its own space.
      padding: EdgeInsets.fromLTRB(16, p.id == 'macropad' ? 4 : 16, 16, 0),
      child: switch (p.id) {
        'keyboard' => _keyboard(),
        'macropad' => MacroPadSection(state: s),
        _ => _sound(),
      },
    );
  }

  Widget _keyboard() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Field(
          controller: _text,
          hint: 'Type on ${s.api.hostname.isEmpty ? 'the PC' : s.api.hostname}',
          action: TextInputAction.send,
          onSubmitted: (_) => _type(),
          trailing: [RoundButton(Icons.send_rounded, tip: 'Send', size: 42, iconSize: 20, bg: context.c.primary, fg: context.c.onPrimary, onTap: _type)],
        ),
        const Gap(8),
        KeyGrid(api: s.api),
      ]);

  Widget _workspaces() => LayoutBuilder(
        builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final first in const [1, 6]) ...[
            if (first > 1) const Gap(6),
            Segments(
              [for (var i = first; i < first + 5; i++) (null, '$i')],
              tips: [for (var i = first; i < first + 5; i++) 'Workspace $i'],
              selected: s.activeWorkspace - first,
              height: math.max((box.maxHeight - 6) / 2, 40),
              size: 20,
              inner: 14,
              onTap: (i) {
                tick();
                s.goToWorkspace(first + i);
              },
            ),
          ],
        ]),
      );

  Widget _sound() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        VolumeSlider(state: s),
        if (_brightness >= 0) ...[
          const Gap(4),
          LevelSlider(
            icon: Icons.light_mode_rounded,
            name: 'Screen brightness',
            value: _brightness.toDouble(),
            min: 1,
            text: (v) => '${v.round()}%',
            onChanged: (v) => setState(() => _brightness = v.round()),
            onChangeEnd: (v) => s.api.setBrightness(v.round()),
          ),
        ],
        const Gap(8),
        PlayerRow(state: s),
      ]);

  void _openSettings() => showSheet<void>(
        context,
        (_) => StatefulBuilder(
          builder: (context, refresh) => SheetBody(title: 'Control', children: [
            if (s.moduleEnabled('trackpad')) ...[
              const Heading('Pointer speed'),
              LevelSlider(
                icon: Icons.speed_rounded,
                name: 'Pointer speed',
                value: _speed,
                min: 0.5,
                max: 3.5,
                text: (v) => '${v.toStringAsFixed(1)}x',
                onChanged: (v) {
                  setState(() => _speed = v);
                  refresh(() {});
                },
                onChangeEnd: (v) => Native.secureSet(_speedKey, v.toStringAsFixed(2)),
              ),
              const Hint('On the trackpad: tap to click, hold for a right click, move two fingers to scroll.'),
            ],
            if (s.moduleEnabled('keyboard')) ...[
              const Gap(12),
              Group([
                ToggleRow('Press Enter after sending text', value: _sendEnter, onChanged: (v) {
                  setState(() => _sendEnter = v);
                  refresh(() {});
                  Native.secureSet(_enterKey, v ? '1' : '0');
                }),
              ]),
            ],
          ]),
        ),
      );
}

/// Chooses what lies above it. The open one is filled and shows an arrow: tap again to close.
class _PanelBar extends StatelessWidget {
  final List<_Panel> panels;
  final int open;
  final bool Function(String id) locked;
  final bool canClose;
  final ValueChanged<int> onTap;

  const _PanelBar(this.panels, {required this.open, required this.locked, required this.canClose, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    const full = Radius.circular(30), small = Radius.circular(12);
    return Row(children: [
      for (var i = 0; i < panels.length; i++) ...[
        if (i > 0) const Gap(4),
        Expanded(
          child: Semantics(
            button: true,
            selected: i == open,
            label: i == open && canClose ? 'Close ${panels[i].label}' : panels[i].label,
            excludeSemantics: true,
            onTap: () => onTap(i),
            child: _SteadyTap(
              onTap: () => onTap(i),
              child: Press(
                color: i == open ? c.primary : c.secondaryContainer,
                radius: i == open ? const BorderRadius.all(full) : BorderRadius.horizontal(left: i == 0 ? full : small, right: i == panels.length - 1 ? full : small),
                onTap: () => onTap(i),
                child: SizedBox(
                  height: 60,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(
                      i == open && canClose ? Icons.keyboard_arrow_down_rounded : locked(panels[i].id) ? Icons.lock_rounded : panels[i].icon,
                      size: 23,
                      color: i == open ? c.onPrimary : c.onSecondaryContainer,
                    ),
                    const Gap(2),
                    Txt(panels[i].label, 13, w: i == open ? 650 : 550, color: i == open ? c.onPrimary : c.onSecondaryContainer),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}

/// Flutter drops a tap as soon as the finger moves 18 px. Here it counts as long as the finger
/// is lifted on the button, as with Android's own buttons.
class _SteadyTap extends StatelessWidget {
  final VoidCallback onTap;
  final Widget child;
  const _SteadyTap({required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            () => TapGestureRecognizer(preAcceptSlopTolerance: null, postAcceptSlopTolerance: null),
            (tap) => tap.onTapUp = (d) {
              final box = context.findRenderObject();
              if (box is RenderBox && (Offset.zero & box.size).contains(d.localPosition)) onTap();
            },
          ),
        },
        child: child,
      );
}

/// Moves the pointer, clicks and scrolls. The strip on the right scrolls with one finger.
class Trackpad extends StatefulWidget {
  final AppState state;
  final double speed;
  const Trackpad({super.key, required this.state, required this.speed});

  @override
  State<Trackpad> createState() => _TrackpadState();
}

class _TrackpadState extends State<Trackpad> {
  bool _flushing = false;
  double _dx = 0, _dy = 0, _scroll = 0, _scrollX = 0;
  final Map<int, Offset> _pointers = {};
  bool _twoFingerActive = false;
  int _lastTwoFingerMs = 0;

  AppState get s => widget.state;

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  bool get _recentTwoFinger => _twoFingerActive || _now() - _lastTwoFingerMs < 220;

  // Coalesces pointer deltas so a slow request never queues up stale movement.
  Future<void> _flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (_dx.abs() >= 0.8 || _dy.abs() >= 0.8 || _scroll.abs() >= 0.8 || _scrollX.abs() >= 0.8) {
        final dx = _dx, dy = _dy, sc = _scroll, sx = _scrollX;
        _dx = _dy = _scroll = _scrollX = 0;
        await s.api.sendMouse(dx: dx, dy: dy, scrollY: sc, scrollX: sx);
      }
    } finally {
      _flushing = false;
    }
  }

  void _click(String button, [String action = 'click']) {
    if (_recentTwoFinger) return;
    HapticFeedback.lightImpact();
    s.api.sendMouse(button: button, action: action);
  }

  void _lift(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.isNotEmpty) return;
    if (_twoFingerActive) _lastTwoFingerMs = _now();
    _twoFingerActive = false;
  }

  void _move(PointerMoveEvent e) {
    final prev = _pointers[e.pointer];
    _pointers[e.pointer] = e.localPosition;
    final delta = prev != null ? e.localPosition - prev : e.delta;
    if (_pointers.length >= 2 || _twoFingerActive) {
      _lastTwoFingerMs = _now();
      // Two-finger smooth scroll (vertical and horizontal), averaged across the fingers
      final div = _pointers.length.clamp(1, 4);
      _scroll += (-delta.dy * 0.55) / div;
      _scrollX += (delta.dx * 0.55) / div;
    } else {
      _dx += delta.dx * widget.speed * 1.9;
      _dy += delta.dy * widget.speed * 1.9;
    }
    _flush();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: const BorderRadius.vertical(top: Radius.circular(32), bottom: Radius.circular(8))),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, box) {
        final strip = math.min(170.0, math.max(box.maxHeight - 26, 0.0));
        return Stack(children: [
          Positioned.fill(
            child: Semantics(
              label: 'Trackpad',
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  _pointers[e.pointer] = e.localPosition;
                  if (_pointers.length >= 2) {
                    _twoFingerActive = true;
                    _lastTwoFingerMs = _now();
                  }
                },
                onPointerUp: _lift,
                onPointerCancel: _lift,
                onPointerMove: _move,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _click('left'),
                  onDoubleTap: () => _click('left', 'double_click'),
                  onLongPress: () => _click('right'),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: (box.maxHeight - strip) / 2 - 12,
            width: 54,
            height: strip + 24,
            child: Semantics(
              label: 'Scroll',
              child: Listener(
                key: const Key('scroll-strip'),
                behavior: HitTestBehavior.opaque,
                onPointerMove: (e) {
                  _scroll += -e.delta.dy * 0.45;
                  _flush();
                },
                child: Center(
                  child: Container(
                    width: 34,
                    height: strip,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(17)),
                    child: strip < 60
                        ? null
                        : const Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Icon(Icons.keyboard_arrow_up_rounded, size: 22),
                            Icon(Icons.keyboard_arrow_down_rounded, size: 22),
                          ]),
                  ),
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}

class MouseButtons extends StatelessWidget {
  final AppState state;
  final double height;
  const MouseButtons({super.key, required this.state, required this.height});

  @override
  Widget build(BuildContext context) => Segments(
        const [(null, 'Left'), (Icons.mouse_rounded, null), (null, 'Right')],
        tips: const ['Left click', 'Middle click', 'Right click'],
        flex: const [5, 2, 5],
        height: height,
        inner: 8,
        size: 16,
        bg: context.c.secondaryContainer,
        fg: context.c.onSecondaryContainer,
        onTap: (i) {
          HapticFeedback.lightImpact();
          state.api.sendMouse(button: const ['left', 'middle', 'right'][i], action: 'click');
        },
      );
}
