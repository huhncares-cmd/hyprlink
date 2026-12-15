import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/media_player.dart';
import '../../widgets/macro_pad.dart';
import '../../widgets/ui.dart';
import '../../widgets/vault_gate.dart';

/// Trackpad, keyboard, media and laptop controls.
class ControlTab extends StatefulWidget {
  final AppState state;
  const ControlTab({super.key, required this.state});

  @override
  State<ControlTab> createState() => _ControlTabState();
}

class _ControlTabState extends State<ControlTab> {
  double _speed = 1.8;
  bool _touching = false;
  bool _sendEnter = true;
  bool _flushing = false;
  double _dx = 0, _dy = 0, _scroll = 0, _scrollX = 0;
  final Map<int, Offset> _pointers = {};
  bool _twoFingerActive = false;
  int _lastTwoFingerMs = 0;
  int _scrollStripPointers = 0;
  double? _volumeDrag;
  int _brightness = -1;
  final _text = TextEditingController();

  AppState get s => widget.state;

  bool get _recentTwoFinger =>
      _twoFingerActive || (DateTime.now().millisecondsSinceEpoch - _lastTwoFingerMs) < 220;

  @override
  void initState() {
    super.initState();
    if (s.moduleEnabled('media')) {
      s.api.fetchBrightness().then((v) {
        if (mounted) setState(() => _brightness = v);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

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
    HapticFeedback.lightImpact();
    s.api.sendMouse(button: button, action: action);
  }

  void _key(String key, [List<String> mods = const []]) {
    HapticFeedback.selectionClick();
    s.api.sendKeyboard(key: key, mods: mods);
  }

  void _type() {
    if (_text.text.isEmpty) return;
    s.api.sendKeyboard(text: _text.text, enter: _sendEnter);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    Widget mouseButton(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: Material(
            color: HyprTheme.bgElevated,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: SizedBox(
                height: 48,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 18, color: HyprTheme.accent),
                  const SizedBox(width: 8),
                  Text(label, style: TextStyle(fontSize: 13.5, height: 1.0, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                ]),
              ),
            ),
          ),
        );

    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final lockedModules = <String>[
          if (s.moduleVaultLocked('trackpad')) 'Trackpad',
          if (s.moduleVaultLocked('keyboard')) 'Keyboard',
          if (s.moduleVaultLocked('macropad')) 'Macros',
          if (s.moduleVaultLocked('workspaces')) 'Workspaces',
          if (s.moduleVaultLocked('media')) 'Media',
        ];
        final cards = <Widget>[
          if (lockedModules.isNotEmpty)
            VaultGate(
              state: s,
              purpose: s.strictLocked
                  ? 'Strict Vault is enabled on desktop — unlock to use all controls.'
                  : 'Vault protection is enabled on desktop for: ${lockedModules.join(', ')}.',
              child: const SizedBox.shrink(),
            ),
          if (s.moduleEnabled('trackpad') && !s.moduleVaultLocked('trackpad'))
            Section(
              icon: Icons.touch_app_rounded,
              title: 'Trackpad',
              subtitle: 'Tap · 2-finger scroll · Long-press for right-click',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _trackpad(),
                const SizedBox(height: 10),
                Row(children: [
                  mouseButton(Icons.mouse_rounded, 'Left', () => _click('left')),
                  const SizedBox(width: 8),
                  mouseButton(Icons.radio_button_checked_rounded, 'Middle', () => _click('middle')),
                  const SizedBox(width: 8),
                  mouseButton(Icons.ads_click_rounded, 'Right', () => _click('right')),
                ]),
                const SizedBox(height: 4),
                LabeledSlider(
                  icon: Icons.speed_rounded,
                  value: _speed,
                  min: 0.5,
                  max: 3.5,
                  valueLabel: '${_speed.toStringAsFixed(1)}×',
                  onChanged: (v) => setState(() => _speed = v),
                ),
              ]),
            ),
          if (s.moduleEnabled('keyboard') && !s.moduleVaultLocked('keyboard'))
            Section(
              icon: Icons.keyboard_rounded,
              tint: HyprTheme.accentCyan,
              title: 'Keyboard',
              actions: [
                OptionChip(label: 'Enter', icon: Icons.keyboard_return_rounded, selected: _sendEnter, onChanged: (v) => setState(() => _sendEnter = v)),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _text,
                    decoration: InputDecoration(
                      hintText: 'Send text to desktop',
                      prefixIcon: Icon(Icons.text_fields_rounded, size: 20, color: HyprTheme.textMuted),
                      suffixIcon: SmallIconButton(Icons.send_rounded, color: HyprTheme.accent, onPressed: _type),
                    ),
                    onSubmitted: (_) => _type(),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    KeyChip('Esc', onTap: () => _key('esc')),
                    KeyChip('Tab', icon: Icons.keyboard_tab_rounded, onTap: () => _key('tab')),
                    KeyChip('', icon: Icons.backspace_outlined, onTap: () => _key('backspace')),
                    KeyChip('', icon: Icons.keyboard_return_rounded, onTap: () => _key('enter')),
                    KeyChip('', icon: Icons.space_bar_rounded, onTap: () => _key('space')),
                    KeyChip('Super', icon: Icons.grid_view_rounded, mono: false, onTap: () => _key('super')),
                    KeyChip('', icon: Icons.keyboard_arrow_left_rounded, onTap: () => _key('left')),
                    KeyChip('', icon: Icons.keyboard_arrow_down_rounded, onTap: () => _key('down')),
                    KeyChip('', icon: Icons.keyboard_arrow_up_rounded, onTap: () => _key('up')),
                    KeyChip('', icon: Icons.keyboard_arrow_right_rounded, onTap: () => _key('right')),
                    KeyChip('F11', onTap: () => _key('f11')),
                    KeyChip('Ctrl+C', icon: Icons.copy_rounded, mono: false, onTap: () => _key('c', ['ctrl'])),
                    KeyChip('Ctrl+V', icon: Icons.paste_rounded, mono: false, onTap: () => _key('v', ['ctrl'])),
                    KeyChip('Ctrl+Z', icon: Icons.undo_rounded, mono: false, onTap: () => _key('z', ['ctrl'])),
                    KeyChip('Alt+Tab', icon: Icons.swap_horiz_rounded, mono: false, onTap: () => _key('tab', ['alt'])),
                  ]),
                ],
              ),
            ),
          if (s.moduleEnabled('macropad') && !s.moduleVaultLocked('macropad')) MacroPadSection(state: s),
          if (s.moduleEnabled('workspaces') && !s.moduleVaultLocked('workspaces'))
            Section(
              icon: Icons.space_dashboard_rounded,
              tint: HyprTheme.warning,
              title: 'Workspaces',
              child: Row(children: [
                for (var ws = 1; ws <= 5; ws++) ...[
                  if (ws > 1) const SizedBox(width: 8),
                  Expanded(
                    child: Material(
                      color: HyprTheme.bgElevated,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          s.api.desktopAction('workspace_$ws');
                        },
                        child: SizedBox(
                          height: 46,
                          child: Center(
                            child: Text('$ws', style: TextStyle(fontSize: 16, height: 1.0, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
          if (s.moduleEnabled('media') && !s.moduleVaultLocked('media')) _mediaSection(),
        ];

        return ListView.separated(
          physics: _touching ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, i) => cards[i],
        );
      },
    );
  }

  Widget _trackpad() {
    void touch(bool v) {
      if (_touching != v) setState(() => _touching = v);
    }

    return Container(
      height: 280,
      decoration: BoxDecoration(color: HyprTheme.bgElevated.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              _pointers[e.pointer] = e.localPosition;
              if (_pointers.length >= 2) {
                _twoFingerActive = true;
                _lastTwoFingerMs = DateTime.now().millisecondsSinceEpoch;
              }
              touch(true);
            },
            onPointerUp: (e) {
              _pointers.remove(e.pointer);
              if (_pointers.isEmpty) {
                if (_twoFingerActive) _lastTwoFingerMs = DateTime.now().millisecondsSinceEpoch;
                _twoFingerActive = false;
                touch(false);
              }
            },
            onPointerCancel: (e) {
              _pointers.remove(e.pointer);
              if (_pointers.isEmpty) {
                if (_twoFingerActive) _lastTwoFingerMs = DateTime.now().millisecondsSinceEpoch;
                _twoFingerActive = false;
                touch(false);
              }
            },
            onPointerMove: (e) {
              final prev = _pointers[e.pointer];
              _pointers[e.pointer] = e.localPosition;
              final delta = prev != null ? e.localPosition - prev : e.delta;
              if (_pointers.length >= 2 || _twoFingerActive) {
                _lastTwoFingerMs = DateTime.now().millisecondsSinceEpoch;
                // Two-finger smooth scroll (vertical + horizontal) averaged across pointers
                final div = _pointers.length.clamp(1, 4);
                _scroll += (-delta.dy * 0.55) / div;
                _scrollX += (delta.dx * 0.55) / div;
                _flush();
              } else {
                _dx += delta.dx * _speed * 1.9;
                _dy += delta.dy * _speed * 1.9;
                _flush();
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!_recentTwoFinger) _click('left');
              },
              onDoubleTap: () {
                if (!_recentTwoFinger) _click('left', 'double_click');
              },
              onLongPress: () {
                if (!_recentTwoFinger) _click('right');
              },
              child: Center(
                child: Icon(Icons.pan_tool_alt_outlined, size: 34, color: HyprTheme.textMuted.withValues(alpha: 0.35)),
              ),
            ),
          ),
        ),
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) {
            _scrollStripPointers++;
            touch(true);
          },
          onPointerUp: (_) {
            _scrollStripPointers = (_scrollStripPointers - 1).clamp(0, 16);
            if (_scrollStripPointers == 0) touch(false);
          },
          onPointerCancel: (_) {
            _scrollStripPointers = (_scrollStripPointers - 1).clamp(0, 16);
            if (_scrollStripPointers == 0) touch(false);
          },
          onPointerMove: (e) {
            _scroll += -e.delta.dy * 0.45;
            _flush();
          },
          child: Container(
            width: 44,
            color: HyprTheme.accent.withValues(alpha: 0.12),
            child: Icon(Icons.unfold_more_rounded, size: 20, color: HyprTheme.accent),
          ),
        ),
      ]),
    );
  }

  Widget _mediaSection() {
    final m = s.media;
    final title = (m['title'] ?? '').toString();
    final artist = (m['artist'] ?? '').toString();
    final muted = m['muted'] == true;
    final volume = (_volumeDrag ?? ((m['volume'] as num?)?.toDouble() ?? 0)).clamp(0.0, 150.0);

    return Section(
      icon: Icons.laptop_rounded,
      tint: HyprTheme.success,
      title: 'Desktop',
      subtitle: 'Volume, brightness & playback',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabeledSlider(
            icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            iconColor: muted ? HyprTheme.danger : HyprTheme.accent,
            onIconTap: () => s.controlMedia(action: 'mute'),
            value: volume,
            max: 150,
            valueLabel: '${volume.round()}%',
            onChanged: (v) => setState(() => _volumeDrag = v),
            onChangeEnd: (v) {
              setState(() => _volumeDrag = null);
              s.controlMedia(volume: v.round());
            },
          ),
          if (_brightness >= 0)
            LabeledSlider(
              icon: Icons.brightness_6_rounded,
              iconColor: HyprTheme.warning,
              value: _brightness.toDouble(),
              min: 1,
              max: 100,
              valueLabel: '$_brightness%',
              onChanged: (v) => setState(() => _brightness = v.round()),
              onChangeEnd: (v) => s.api.setBrightness(v.round()),
            ),
          const SizedBox(height: 8),
          Material(
            color: HyprTheme.bgElevated,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => MediaPlayerSheet.show(context, s),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(children: [
                  MediaArt(state: s, size: 46, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title.isEmpty ? 'Nothing playing' : title,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                      Text(artist.isNotEmpty ? artist : 'Open player',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.3, color: HyprTheme.textMuted)),
                    ]),
                  ),
                  Icon(Icons.chevron_right_rounded, color: HyprTheme.textMuted),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
