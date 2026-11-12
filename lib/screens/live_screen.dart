import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../theme/hypr_theme.dart';

/// Fullscreen live view of the desktop: landscape, immersive, pinch-to-zoom,
/// tap = left click, long press = right click, optional on-screen keyboard.
/// Streams the focused monitor by default (full resolution, fast capture).
class LiveScreen extends StatefulWidget {
  final AppState state;
  final List<String> monitors;
  const LiveScreen({super.key, required this.state, this.monitors = const []});

  static Future<void> open(BuildContext context, AppState state, {List<String> monitors = const []}) =>
      Navigator.of(context).push(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LiveScreen(state: state, monitors: monitors),
      ));

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final _zoom = TransformationController();
  Uint8List? _frame;
  double _aspect = 16 / 9;
  String _output = 'focused';
  bool _running = true;
  bool _controls = true;
  bool _failed = false;
  double _fps = 0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    _loop();
    _scheduleHide();
  }

  @override
  void dispose() {
    _running = false;
    _hideTimer?.cancel();
    _zoom.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  /// Fetches frames back to back: the rate adapts to network and capture speed.
  Future<void> _loop() async {
    final watch = Stopwatch()..start();
    while (_running && mounted) {
      final started = watch.elapsedMilliseconds;
      final bytes = await widget.state.api.screenshot(output: _output == 'all' ? null : _output, quality: 55);
      if (!_running || !mounted) return;
      final took = (watch.elapsedMilliseconds - started).clamp(1, 60000);
      setState(() {
        _failed = bytes == null;
        if (bytes != null) {
          _frame = bytes;
          _aspect = _jpegAspect(bytes) ?? _aspect;
          _fps = _fps == 0 ? 1000 / took : _fps * 0.8 + (1000 / took) * 0.2;
        }
      });
      await Future.delayed(Duration(milliseconds: bytes == null ? 1500 : 60));
    }
  }

  /// Width/height from the JPEG SOF header, so taps can be mapped without decoding twice.
  static double? _jpegAspect(Uint8List b) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) return null;
      final marker = b[i + 1];
      final len = (b[i + 2] << 8) | b[i + 3];
      if (marker >= 0xC0 && marker <= 0xC3) {
        final h = (b[i + 5] << 8) | b[i + 6];
        final w = (b[i + 7] << 8) | b[i + 8];
        return h > 0 && w > 0 ? w / h : null;
      }
      i += 2 + len;
    }
    return null;
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _click(Offset pos, Size size, String button) {
    HapticFeedback.lightImpact();
    widget.state.api.sendMouse(
      normX: (pos.dx / size.width).clamp(0.0, 1.0),
      normY: (pos.dy / size.height).clamp(0.0, 1.0),
      button: button,
      output: _output == 'all' ? null : _output,
    );
  }

  void _selectOutput(String output) {
    setState(() {
      _output = output;
      _zoom.value = Matrix4.identity();
    });
    _scheduleHide();
  }

  Future<void> _keyboard() async {
    _hideTimer?.cancel();
    final ctrl = TextEditingController();
    final api = widget.state.api;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: HyprTheme.bgSurface,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Text an den Desktop senden'),
            onSubmitted: (t) {
              api.sendKeyboard(text: t, enter: true);
              ctrl.clear();
            },
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in const [('Senden', ''), ('⏎', 'enter'), ('⌫', 'backspace'), ('Esc', 'esc'), ('Tab', 'tab'), ('Super', 'super')])
              ActionChip(
                label: Text(k.$1),
                onPressed: () {
                  if (k.$2.isEmpty) {
                    api.sendKeyboard(text: ctrl.text);
                    ctrl.clear();
                  } else {
                    api.sendKeyboard(key: k.$2);
                  }
                },
              ),
          ]),
        ]),
      ),
    );
    ctrl.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  Widget build(BuildContext context) {
    final outputs = ['focused', ...widget.monitors, 'all'];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Positioned.fill(
          child: InteractiveViewer(
            transformationController: _zoom,
            minScale: 1,
            maxScale: 5,
            child: Center(
              child: _frame == null
                  ? Text(_failed ? 'Kein Bild – Verbindung prüfen' : 'Verbinde …', style: const TextStyle(color: Colors.white54))
                  : AspectRatio(
                      aspectRatio: _aspect,
                      child: LayoutBuilder(
                        builder: (context, box) => GestureDetector(
                          onTapUp: (d) => _click(d.localPosition, box.biggest, 'left'),
                          onLongPressStart: (d) => _click(d.localPosition, box.biggest, 'right'),
                          child: Image.memory(_frame!, fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        // Small handle to bring the controls back without clicking on the desktop.
        if (!_controls)
          Positioned(
            top: 8,
            right: 8,
            child: _RoundButton(icon: Icons.more_horiz_rounded, onTap: _toggleControls),
          ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 200),
          top: _controls ? 8 : -64,
          left: 8,
          right: 8,
          child: SafeArea(
            bottom: false,
            child: Row(children: [
              _RoundButton(icon: Icons.close_rounded, onTap: () => Navigator.of(context).pop()),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final o in outputs)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(o == 'focused' ? 'Aktiv' : o == 'all' ? 'Alle' : o),
                          selected: _output == o,
                          onSelected: (_) => _selectOutput(o),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ]),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text('${_fps.toStringAsFixed(1)} fps', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              const SizedBox(width: 8),
              _RoundButton(icon: Icons.keyboard_rounded, onTap: _keyboard),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _RoundButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(10), child: Icon(icon, color: Colors.white, size: 22)),
        ),
      );
}
