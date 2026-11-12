import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_state.dart';
import '../../services/desktop_media.dart';
import '../../theme/hypr_theme.dart';
import '../../widgets/ui.dart';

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
  double _dx = 0, _dy = 0, _scroll = 0;
  double? _volumeDrag;
  int _brightness = -1;
  bool _notify = true;
  final _text = TextEditingController();

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    s.api.fetchBrightness().then((v) {
      if (mounted) setState(() => _brightness = v);
    });
    DesktopMediaNotification.isEnabled().then((v) {
      if (mounted) setState(() => _notify = v);
    });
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
      while (_dx.abs() >= 0.8 || _dy.abs() >= 0.8 || _scroll.abs() >= 0.8) {
        final dx = _dx, dy = _dy, sc = _scroll;
        _dx = _dy = _scroll = 0;
        await s.api.sendMouse(dx: dx, dy: dy, scrollY: sc);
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
    return ListView(
      physics: _touching ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _trackpad(),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(flex: 4, child: OutlinedButton(onPressed: () => _click('left'), child: const Text('Links'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: OutlinedButton(onPressed: () => _click('middle'), child: const Text('Mitte'))),
          const SizedBox(width: 8),
          Expanded(flex: 4, child: OutlinedButton(onPressed: () => _click('right'), child: const Text('Rechts'))),
        ]),
        Row(children: [
          Text('Tempo', style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
          Expanded(
            child: Slider(value: _speed, min: 0.5, max: 3.5, onChanged: (v) => setState(() => _speed = v)),
          ),
        ]),
        const SizedBox(height: 6),
        Section(
          title: 'Tastatur',
          actions: [
            Text('Enter', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
            Switch(value: _sendEnter, onChanged: (v) => setState(() => _sendEnter = v)),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _text,
                decoration: InputDecoration(
                  hintText: 'Text an den Desktop senden',
                  suffixIcon: SmallIconButton(Icons.send_rounded, onPressed: _type),
                ),
                onSubmitted: (_) => _type(),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final k in const [('Esc', 'esc'), ('Tab', 'tab'), ('⌫', 'backspace'), ('Enter', 'enter'), ('Space', 'space'), ('Super', 'super'), ('←', 'left'), ('↓', 'down'), ('↑', 'up'), ('→', 'right'), ('F11', 'f11')])
                  KeyChip(k.$1, onTap: () => _key(k.$2)),
                KeyChip('Strg+C', onTap: () => _key('c', ['ctrl'])),
                KeyChip('Strg+V', onTap: () => _key('v', ['ctrl'])),
                KeyChip('Strg+Z', onTap: () => _key('z', ['ctrl'])),
                KeyChip('Alt+Tab', onTap: () => _key('tab', ['alt'])),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Text('Workspace', style: TextStyle(fontSize: 13, color: HyprTheme.textMuted)),
                const SizedBox(width: 10),
                for (var ws = 1; ws <= 5; ws++)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: KeyChip('$ws', onTap: () => s.api.desktopAction('workspace_$ws')),
                  ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(listenable: s, builder: (context, _) => _mediaSection()),
      ],
    );
  }

  Widget _trackpad() {
    void touch(bool v) {
      if (_touching != v) setState(() => _touching = v);
    }

    return Container(
      height: 300,
      decoration: BoxDecoration(color: HyprTheme.bgSurface, borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Row(children: [
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => touch(true),
            onPointerUp: (_) => touch(false),
            onPointerCancel: (_) => touch(false),
            onPointerMove: (e) {
              _dx += e.delta.dx * _speed * 1.9;
              _dy += e.delta.dy * _speed * 1.9;
              _flush();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _click('left'),
              onDoubleTap: () => _click('left', 'double_click'),
              onLongPress: () => _click('right'),
              child: Center(
                child: Text('Tippen · Doppeltippen · Halten', style: TextStyle(fontSize: 12, color: HyprTheme.textMuted.withValues(alpha: 0.6))),
              ),
            ),
          ),
        ),
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => touch(true),
          onPointerUp: (_) => touch(false),
          onPointerCancel: (_) => touch(false),
          onPointerMove: (e) {
            _scroll += -e.delta.dy * 0.45;
            _flush();
          },
          child: Container(
            width: 44,
            color: HyprTheme.bgElevated.withValues(alpha: 0.6),
            child: Icon(Icons.unfold_more_rounded, size: 18, color: HyprTheme.textMuted),
          ),
        ),
      ]),
    );
  }

  Widget _mediaSection() {
    final m = s.media;
    final playing = m['playing'] == true;
    final title = (m['title'] ?? '').toString();
    final artist = (m['artist'] ?? '').toString();
    final muted = m['muted'] == true;
    final volume = (_volumeDrag ?? ((m['volume'] as num?)?.toDouble() ?? 0)).clamp(0.0, 150.0);

    return Section(
      title: 'Laptop',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title.isEmpty ? 'Keine Wiedergabe' : title,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: HyprTheme.textPrimary)),
                if (artist.isNotEmpty)
                  Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted)),
              ]),
            ),
            SmallIconButton(Icons.skip_previous_rounded, onPressed: () => s.controlMedia(action: 'prev')),
            IconButton.filledTonal(
              onPressed: () => s.controlMedia(action: 'play_pause'),
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            SmallIconButton(Icons.skip_next_rounded, onPressed: () => s.controlMedia(action: 'next')),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            SmallIconButton(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                color: muted ? HyprTheme.danger : null, onPressed: () => s.controlMedia(action: 'mute')),
            Expanded(
              child: Slider(
                value: volume,
                max: 150,
                onChanged: (v) => setState(() => _volumeDrag = v),
                onChangeEnd: (v) {
                  setState(() => _volumeDrag = null);
                  s.controlMedia(volume: v.round());
                },
              ),
            ),
            SizedBox(width: 40, child: Text('${volume.round()}%', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted))),
          ]),
          if (_brightness >= 0)
            Row(children: [
              const SmallIconButton(Icons.brightness_6_rounded),
              Expanded(
                child: Slider(
                  value: _brightness.toDouble().clamp(1, 100),
                  min: 1,
                  max: 100,
                  onChanged: (v) => setState(() => _brightness = v.round()),
                  onChangeEnd: (v) => s.api.setBrightness(v.round()),
                ),
              ),
              SizedBox(width: 40, child: Text('$_brightness%', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: HyprTheme.textMuted))),
            ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('Wiedergabe als Benachrichtigung', style: TextStyle(fontSize: 13, color: HyprTheme.textSecondary)),
            value: _notify,
            onChanged: (v) {
              setState(() => _notify = v);
              DesktopMediaNotification.setEnabled(v);
            },
          ),
        ],
      ),
    );
  }
}
