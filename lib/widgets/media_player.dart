import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/desktop_media.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Cover art of the PC's current track, or a note on a plain tile.
class MediaArt extends StatelessWidget {
  final AppState state;
  final double size;
  final double radius;

  const MediaArt({super.key, required this.state, required this.size, this.radius = 16});

  @override
  Widget build(BuildContext context) {
    final art = state.mediaArt;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: art != null
            ? Image.memory(art, fit: BoxFit.cover, gaplessPlayback: true)
            : ColoredBox(color: context.c.secondaryContainer, child: Icon(Icons.music_note_rounded, size: size * 0.45, color: context.c.onSecondaryContainer)),
      ),
    );
  }
}

/// Cover, title and the two buttons one needs most; tapping it opens [MediaPlayerSheet].
class PlayerRow extends StatelessWidget {
  final AppState state;
  const PlayerRow({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final m = state.media;
    final title = (m['title'] ?? '').toString(), artist = (m['artist'] ?? '').toString();
    final playing = m['playing'] == true;
    return Press(
      color: Raised.control(context),
      radius: BorderRadius.circular(24),
      onTap: () => MediaPlayerSheet.show(context, state),
      child: SizedBox(
        height: 64,
        child: Row(children: [
          const Gap(8),
          MediaArt(state: state, size: 48),
          const Gap(12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Txt(title.isEmpty ? 'Nothing is playing' : title, 14.5, w: 550, color: c.onSurface),
              if (artist.isNotEmpty) Txt(artist, 13, color: c.onSurfaceVariant),
            ]),
          ),
          const Gap(8),
          if (title.isNotEmpty) ...[
            RoundButton(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, tip: playing ? 'Pause' : 'Play', size: 44, width: 52, iconSize: 26, bg: c.primary, fg: c.onPrimary, onTap: () => state.controlMedia(action: 'play_pause')),
            IconAction(Icons.skip_next_rounded, tip: 'Next', onTap: () => state.controlMedia(action: 'next')),
            const Gap(4),
          ],
        ]),
      ),
    );
  }
}

/// Rebuilds once per second while something plays, so the position moves between polls.
class _Ticker extends StatefulWidget {
  final AppState state;
  final WidgetBuilder builder;
  const _Ticker({required this.state, required this.builder});

  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.state.media['playing'] == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Volume of the PC; a tap on the speaker mutes.
class VolumeSlider extends StatefulWidget {
  final AppState state;
  const VolumeSlider({super.key, required this.state});

  @override
  State<VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<VolumeSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final m = widget.state.media;
    final muted = m['muted'] == true;
    final volume = (_drag ?? (m['volume'] as num?)?.toDouble() ?? 0).clamp(0.0, 150.0);
    return LevelSlider(
      icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      name: 'Volume',
      quiet: muted,
      onIconTap: () => widget.state.controlMedia(action: 'mute'),
      value: volume,
      max: 150,
      mark: 100,
      text: (v) => muted ? 'Muted' : '${v.round()}%',
      onChanged: (v) => setState(() => _drag = v),
      onChangeEnd: (v) async {
        await widget.state.controlMedia(volume: v.round());
        if (mounted) setState(() => _drag = null);
      },
    );
  }
}

/// Full player: cover, title, position, buttons, volume and the notification switch.
class MediaPlayerSheet extends StatefulWidget {
  final AppState state;
  const MediaPlayerSheet({super.key, required this.state});

  static bool _open = false;

  static Future<void> show(BuildContext context, AppState state) async {
    if (_open) return;
    _open = true;
    try {
      await showSheet<void>(context, (_) => MediaPlayerSheet(state: state));
    } finally {
      _open = false;
    }
  }

  @override
  State<MediaPlayerSheet> createState() => _MediaPlayerSheetState();
}

class _MediaPlayerSheetState extends State<MediaPlayerSheet> {
  double? _seekDrag;
  bool _notify = true;

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    DesktopMediaNotification.isEnabled().then((v) {
      if (mounted) setState(() => _notify = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final m = s.media;
        final playing = m['playing'] == true;
        final title = (m['title'] ?? '').toString();
        final artist = (m['artist'] ?? '').toString();
        final player = (m['player'] ?? '').toString();
        final width = MediaQuery.sizeOf(context).width;

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 6, 16, 20 + MediaQuery.viewPaddingOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            MediaArt(state: s, size: (width - 110).clamp(160.0, 320.0), radius: 32),
            const Gap(20),
            Text(title.isEmpty ? 'Nothing is playing' : title,
                textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: flex(24, w: 600, round: 100, color: c.onSurface)),
            if (artist.isNotEmpty) ...[const Gap(2), Txt(artist, 16, color: c.onSurfaceVariant)],
            if (player.isNotEmpty) ...[const Gap(2), Txt('Plays in $player on the PC', 13.5, color: c.onSurfaceVariant)],
            const Gap(12),
            _Ticker(state: s, builder: (_) => _seekBar(m)),
            const Gap(10),
            Row(children: [
              Expanded(flex: 3, child: RoundButton(Icons.skip_previous_rounded, tip: 'Previous', size: 68, width: double.infinity, iconSize: 32, onTap: () => s.controlMedia(action: 'prev'))),
              const Gap(6),
              Expanded(
                flex: 5,
                child: RoundButton(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    tip: playing ? 'Pause' : 'Play', size: 68, width: double.infinity, iconSize: 38, bg: c.primary, fg: c.onPrimary, onTap: () => s.controlMedia(action: 'play_pause')),
              ),
              const Gap(6),
              Expanded(flex: 3, child: RoundButton(Icons.skip_next_rounded, tip: 'Next', size: 68, width: double.infinity, iconSize: 32, onTap: () => s.controlMedia(action: 'next'))),
            ]),
            const Gap(16),
            VolumeSlider(state: s),
            const Gap(12),
            Group([
              ToggleRow('Show in the notifications', icon: Icons.notifications_rounded, value: _notify, onChanged: (v) {
                setState(() => _notify = v);
                DesktopMediaNotification.setEnabled(v);
              }),
            ]),
          ]),
        );
      },
    );
  }

  Widget _seekBar(Map<String, dynamic> m) {
    final len = (m['length_sec'] as num?)?.toDouble() ?? 0;
    if (len <= 0) return const SizedBox.shrink();
    final pos = (_seekDrag ?? s.mediaPosition).clamp(0.0, len);
    final style = flex(13.5, w: 500, color: context.c.onSurfaceVariant).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Column(children: [
      Slider(
        value: pos,
        max: len,
        semanticFormatterCallback: formatDuration,
        onChanged: (v) => setState(() => _seekDrag = v),
        onChangeEnd: (v) {
          setState(() => _seekDrag = null);
          s.controlMedia(position: v);
        },
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(children: [Text(formatDuration(pos), style: style), const Spacer(), Text(formatDuration(len), style: style)]),
      ),
    ]);
  }
}
