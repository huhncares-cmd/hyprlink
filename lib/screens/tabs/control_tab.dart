import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/key_grid.dart';
import '../../widgets/macro_pad.dart';
import '../../widgets/media_player.dart';
import '../../widgets/pc_pill.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Trackpad over the whole page; keyboard, macros, workspaces and sound lie on a sheet to pull up.
class ControlTab extends StatefulWidget {
  final AppState state;
  final bool active;
  const ControlTab({super.key, required this.state, this.active = true});

  @override
  State<ControlTab> createState() => _ControlTabState();
}

class _ControlTabState extends State<ControlTab> with SingleTickerProviderStateMixin {
  /// 0 = only the four shortcuts are visible, 1 = pulled up.
  late final AnimationController _sheet;
  final _list = ScrollController();
  final _sections = {for (final id in const ['keyboard', 'macropad', 'workspaces', 'media']) id: GlobalKey()};
  double _speed = 1.8;
  bool _sendEnter = true;
  int _brightness = -1;
  final _text = TextEditingController();

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    _sheet = AnimationController(vsync: this, duration: const Duration(milliseconds: 280))..addStatusListener((_) => setState(() {}));
    if (s.moduleEnabled('media')) {
      s.api.fetchBrightness().then((v) {
        if (mounted) setState(() => _brightness = v);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _sheet.dispose();
    _list.dispose();
    _text.dispose();
    super.dispose();
  }

  bool _usable(String id) => s.moduleEnabled(id) && !s.moduleVaultLocked(id);

  void _type() {
    if (_text.text.isEmpty) return;
    s.api.sendKeyboard(text: _text.text, enter: _sendEnter);
    _text.clear();
  }

  void _settle({double velocity = 0}) {
    final up = velocity.abs() > 350 ? velocity < 0 : _sheet.value > 0.5;
    if (!up) FocusManager.instance.primaryFocus?.unfocus();
    _sheet.animateTo(up ? 1 : 0, curve: Curves.easeOutCubic);
  }

  Future<void> _openAt(String id) async {
    tick();
    final target = _sections[id]?.currentContext;
    if (target != null) await Scrollable.ensureVisible(target);
    await _sheet.animateTo(1, curve: Curves.easeOutCubic);
  }

  List<CircleAction> get _shortcuts {
    final all = [
      if (_usable('keyboard')) CircleAction('Keyboard', Icons.keyboard_rounded, () => _openAt('keyboard')),
      if (_usable('macropad')) CircleAction('Macros', Icons.apps_rounded, () => _openAt('macropad')),
      if (_usable('workspaces')) CircleAction('Spaces', Icons.view_carousel_rounded, () => _openAt('workspaces')),
      if (_usable('media')) CircleAction('Sound', Icons.volume_up_rounded, () => _openAt('media')),
      if (_locked.isNotEmpty) CircleAction('Unlock', Icons.fingerprint_rounded, () => _openAt('')),
    ];
    return all.isEmpty ? [CircleAction('Speed', Icons.speed_rounded, () => _openAt(''))] : all.take(4).toList();
  }

  static const _names = {'trackpad': 'trackpad', 'keyboard': 'keyboard', 'macropad': 'macros', 'workspaces': 'workspaces', 'media': 'sound'};

  List<String> get _locked => [for (final m in _names.entries) if (s.moduleVaultLocked(m.key)) m.value];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final pad = _usable('trackpad');
        return PopScope(
          canPop: !(widget.active && pad && _sheet.value > 0.5),
          onPopInvokedWithResult: (popped, _) {
            if (!popped && widget.active && _sheet.value > 0.5) _settle(velocity: 1000);
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageTop('Control', trailing: [PcPill(state: s)]),
            Expanded(
              child: pad
                  ? LayoutBuilder(builder: (context, box) => _padAndSheet(box.maxHeight))
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: _content()),
            ),
          ]),
        );
      },
    );
  }

  Widget _padAndSheet(double height) {
    const closed = 128.0;
    // With the phone keyboard open there is little room: the sheet then takes all of it.
    final open = height < 430 ? height : height - (118 + 3 + 52 + 12);
    final range = math.max(open - closed, 1.0);
    return AnimatedBuilder(
      animation: _sheet,
      builder: (context, content) {
        final t = _sheet.value;
        final sheet = lerpDouble(closed, open, t)!;
        final buttons = lerpDouble(66, 52, t)!;
        final showPad = height - sheet > buttons + 40;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: !showPad
                ? const SizedBox()
                : Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, lerpDouble(14, 12, t)!),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(child: Trackpad(state: s, speed: _speed)),
                      const Gap(3),
                      MouseButtons(state: s, height: buttons),
                    ]),
                  ),
          ),
          SizedBox(
            height: math.min(sheet, height),
            child: Material(
              color: context.c.surfaceContainer,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
              child: Stack(children: [
                Positioned(
                  top: 28,
                  left: 0,
                  right: 0,
                  height: math.max(open - 28, 0),
                  child: IgnorePointer(
                    ignoring: t < 0.5,
                    child: ExcludeSemantics(excluding: t < 0.5, child: Opacity(opacity: ((t - 0.1) / 0.5).clamp(0.0, 1.0), child: content)),
                  ),
                ),
                if (t < 0.5)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragUpdate: (d) => _sheet.value -= d.delta.dy / range,
                      onVerticalDragEnd: (d) => _settle(velocity: d.primaryVelocity ?? 0),
                      child: Opacity(
                        opacity: (1 - t * 2.5).clamp(0.0, 1.0),
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          maxHeight: double.infinity,
                          child: Padding(padding: const EdgeInsets.fromLTRB(16, 28, 16, 0), child: Raised(child: Circles(_shortcuts))),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 28,
                  child: Semantics(
                    button: true,
                    label: t > 0.5 ? 'Close the sheet' : 'Show all controls',
                    child: GestureDetector(
                      key: const Key('sheet-handle'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _settle(velocity: t > 0.5 ? 1000 : -1000),
                      onVerticalDragUpdate: (d) => _sheet.value -= d.delta.dy / range,
                      onVerticalDragEnd: (d) => _settle(velocity: d.primaryVelocity ?? 0),
                      child: const SheetHandle(),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ]);
      },
      child: Raised(
        // Pulling down at the top of the list pulls the sheet itself down.
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis != Axis.vertical) return false;
            if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
              _sheet.value += n.overscroll / range;
            } else if (n is ScrollEndNotification && _sheet.value > 0 && _sheet.value < 1 && !_sheet.isAnimating) {
              _settle(velocity: n.dragDetails?.primaryVelocity ?? 0);
            }
            return false;
          },
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
            child: SingleChildScrollView(
              controller: _list,
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _content()),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content() {
    final locked = _locked;
    final host = s.api.hostname.isEmpty ? 'the PC' : s.api.hostname;
    return [
      if (locked.isNotEmpty) ...[
        VaultGate(state: s, purpose: s.strictLocked ? 'Everything on this PC needs your fingerprint.' : 'Your PC asks for your fingerprint first: ${locked.join(', ')}.', child: const SizedBox.shrink()),
        const Gap(8),
      ],
      if (_usable('keyboard')) ...[
        SizedBox(key: _sections['keyboard']),
        Field(
          controller: _text,
          hint: 'Type on $host',
          action: TextInputAction.send,
          onSubmitted: (_) => _type(),
          trailing: [RoundButton(Icons.send_rounded, tip: 'Send', size: 42, iconSize: 20, bg: context.c.primary, fg: context.c.onPrimary, onTap: _type)],
        ),
        const Gap(8),
        KeyGrid(api: s.api),
      ],
      if (_usable('macropad')) MacroPadSection(key: _sections['macropad'], state: s),
      if (_usable('workspaces')) ...[
        Heading('Workspace', key: _sections['workspaces']),
        Segments(
          [for (var i = 1; i <= 5; i++) (null, '$i')],
          tips: [for (var i = 1; i <= 5; i++) 'Workspace $i'],
          selected: s.activeWorkspace - 1,
          onTap: (i) {
            tick();
            s.goToWorkspace(i + 1);
          },
        ),
      ],
      if (_usable('media')) ...[
        Heading('Sound and screen', key: _sections['media']),
        VolumeSlider(state: s),
        if (_brightness >= 0) ...[
          const Gap(8),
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
        const Gap(12),
        PlayerRow(state: s),
      ],
      if (_usable('trackpad')) ...[
        const Heading('Pointer speed'),
        LevelSlider(icon: Icons.speed_rounded, name: 'Pointer speed', quiet: true, value: _speed, min: 0.5, max: 3.5, text: (v) => '${v.toStringAsFixed(1)}x', onChanged: (v) => setState(() => _speed = v)),
        const Hint('On the trackpad: tap to click, hold for a right click, move two fingers to scroll.'),
      ],
      if (_usable('keyboard')) ...[
        const Gap(12),
        Group([ToggleRow('Press Enter after sending text', value: _sendEnter, onChanged: (v) => setState(() => _sendEnter = v))]),
      ],
    ];
  }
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
