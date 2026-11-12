import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/desktop_media.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Cover art of the desktop's current track, or a tinted placeholder.
class MediaArt extends StatelessWidget {
  final AppState state;
  final double size;
  final double radius;

  const MediaArt({super.key, required this.state, required this.size, this.radius = 12});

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
            : DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [HyprTheme.accent.withValues(alpha: 0.45), HyprTheme.accentCyan.withValues(alpha: 0.2)],
                  ),
                ),
                child: Center(child: Icon(Icons.music_note_rounded, size: size * 0.42, color: HyprTheme.textPrimary)),
              ),
      ),
    );
  }
}

/// Rebuilds once per second while something plays, so progress bars move between polls.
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

/// Compact player above the navigation bar; tapping it opens [MediaPlayerSheet].
class NowPlayingBar extends StatelessWidget {
  final AppState state;
  const NowPlayingBar({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (!state.hasMedia) return const SizedBox.shrink();
        final m = state.media;
        final playing = m['playing'] == true;
        final artist = (m['artist'] ?? '').toString();
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Material(
            color: HyprTheme.bgElevated,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => MediaPlayerSheet.show(context, state),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                  height: 60,
                  child: Row(children: [
                    const SizedBox(width: 8),
                    MediaArt(state: state, size: 44, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text((m['title'] ?? '').toString(),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, height: 1.2, fontWeight: FontWeight.w600, color: HyprTheme.textPrimary)),
                        if (artist.isNotEmpty)
                          Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.2, color: HyprTheme.textMuted)),
                      ]),
                    ),
                    SmallIconButton(Icons.skip_next_rounded, onPressed: () => state.controlMedia(action: 'next')),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: HyprTheme.accent, foregroundColor: HyprTheme.bgBase, fixedSize: const Size(40, 40)),
                        padding: EdgeInsets.zero,
                        onPressed: () => state.controlMedia(action: 'play_pause'),
                        icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 22),
                      ),
                    ),
                  ]),
                ),
                _Ticker(
                  state: state,
                  builder: (_) {
                    final len = (m['length_sec'] as num?)?.toDouble() ?? 0;
                    return LinearProgressIndicator(minHeight: 2.5, value: len > 0 ? (state.mediaPosition / len).clamp(0.0, 1.0) : 0);
                  },
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Full player: cover, title, seek bar, transport controls, volume and the notification switch.
class MediaPlayerSheet extends StatefulWidget {
  final AppState state;
  const MediaPlayerSheet({super.key, required this.state});

  static bool _open = false;

  static Future<void> show(BuildContext context, AppState state) async {
    if (_open) return;
    _open = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => MediaPlayerSheet(state: state),
      );
    } finally {
      _open = false;
    }
  }

  @override
  State<MediaPlayerSheet> createState() => _MediaPlayerSheetState();
}

class _MediaPlayerSheetState extends State<MediaPlayerSheet> {
  double? _seekDrag;
  double? _volumeDrag;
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
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final m = s.media;
        final playing = m['playing'] == true;
        final title = (m['title'] ?? '').toString();
        final artist = (m['artist'] ?? '').toString();
        final player = (m['player'] ?? '').toString();
        final muted = m['muted'] == true;
        final volume = (_volumeDrag ?? ((m['volume'] as num?)?.toDouble() ?? 0)).clamp(0.0, 150.0);
        final width = MediaQuery.sizeOf(context).width;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (player.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: HyprTheme.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.laptop_rounded, size: 14, color: HyprTheme.accent),
                  const SizedBox(width: 6),
                  Text('Läuft am PC · $player', style: TextStyle(fontSize: 12, height: 1.0, color: HyprTheme.accent, fontWeight: FontWeight.w600)),
                ]),
              ),
            MediaArt(state: s, size: (width - 96).clamp(160.0, 320.0), radius: 22),
            const SizedBox(height: 22),
            Text(title.isEmpty ? 'Keine Wiedergabe' : title,
                textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
            if (artist.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(artist, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: HyprTheme.textSecondary)),
            ],
            const SizedBox(height: 12),
            _Ticker(state: s, builder: (_) => _seekBar(m)),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(iconSize: 34, onPressed: () => s.controlMedia(action: 'prev'), icon: Icon(Icons.skip_previous_rounded, color: HyprTheme.textPrimary)),
              const SizedBox(width: 18),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: HyprTheme.accent, foregroundColor: HyprTheme.bgBase, fixedSize: const Size(68, 68)),
                onPressed: () => s.controlMedia(action: 'play_pause'),
                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 36),
              ),
              const SizedBox(width: 18),
              IconButton(iconSize: 34, onPressed: () => s.controlMedia(action: 'next'), icon: Icon(Icons.skip_next_rounded, color: HyprTheme.textPrimary)),
            ]),
            const SizedBox(height: 14),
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
            const SizedBox(height: 4),
            Container(
              decoration: BoxDecoration(color: HyprTheme.bgElevated, borderRadius: BorderRadius.circular(14)),
              child: SwitchListTile(
                secondary: Icon(Icons.notifications_active_outlined, color: HyprTheme.accent),
                title: Text('Als Benachrichtigung anzeigen', style: TextStyle(fontSize: 13.5, color: HyprTheme.textPrimary)),
                value: _notify,
                onChanged: (v) {
                  setState(() => _notify = v);
                  DesktopMediaNotification.setEnabled(v);
                },
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _seekBar(Map<String, dynamic> m) {
    final len = (m['length_sec'] as num?)?.toDouble() ?? 0;
    final pos = _seekDrag ?? s.mediaPosition;
    final style = TextStyle(fontSize: 12, color: HyprTheme.textMuted, fontFeatures: const [FontFeature.tabularFigures()]);
    return Column(children: [
      Slider(
        value: len > 0 ? pos.clamp(0, len) : 0,
        max: len > 0 ? len : 1,
        onChanged: len > 0 ? (v) => setState(() => _seekDrag = v) : null,
        onChangeEnd: (v) {
          setState(() => _seekDrag = null);
          s.controlMedia(position: v);
        },
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          Text(formatDuration(pos), style: style),
          const Spacer(),
          Text(len > 0 ? formatDuration(len) : '–:––', style: style),
        ]),
      ),
    ]);
  }
}
