import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';

/// Fullscreen low-latency MJPEG live view of the desktop: landscape, immersive,
/// pinch-to-zoom, tap = left click, double-tap = double click, long-press = right click,
/// optional PipeWire desktop audio streaming, and on-screen keyboard.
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
  StreamSubscription<Uint8List>? _streamSub;
  Uint8List? _frame;
  double _aspect = 16 / 9;
  String _output = 'focused';
  bool _hdMode = false;
  bool _audioOn = false;
  bool _running = true;
  bool _controls = true;
  bool _failed = false;
  double _fps = 0;
  int _streamEpoch = 0;
  Timer? _hideTimer;
  Timer? _tapTimer;
  Offset? _tapIndicator;
  Offset? _lastTapLocal;
  Size? _lastTapSize;
  double _scrollY = 0;
  bool _scrollFlushing = false;

  Future<void> _flushScroll() async {
    if (_scrollFlushing || !_running || !mounted) return;
    _scrollFlushing = true;
    try {
      while (_running && mounted && _scrollY.abs() >= 0.8) {
        final sc = _scrollY;
        _scrollY = 0;
        await widget.state.api.sendMouse(scrollY: sc);
      }
    } finally {
      _scrollFlushing = false;
    }
  }

  void _onAppStateChanged() {
    if (!mounted || !_running) return;
    if (widget.state.moduleVaultLocked('screen') || !widget.state.moduleEnabled('screen')) {
      _running = false;
      _streamEpoch++;
      _streamSub?.cancel();
      if (_audioOn) {
        Native.stopDesktopAudio();
        _audioOn = false;
      }
      setState(() => _frame = null);
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  void initState() {
    super.initState();
    Native.pushSecureOverlay();
    widget.state.addListener(_onAppStateChanged);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    _startStream();
    _scheduleHide();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onAppStateChanged);
    Native.popSecureOverlay();
    _running = false;
    _streamEpoch++;
    _streamSub?.cancel();
    _hideTimer?.cancel();
    _tapTimer?.cancel();
    if (_audioOn) Native.stopDesktopAudio();
    _zoom.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  void _startStream() {
    _streamSub?.cancel();
    _streamSub = null;
    final epoch = ++_streamEpoch;
    _runMjpegLoop(epoch);
  }

  /// Streams MJPEG frames continuously over a single persistent HTTPS connection,
  /// reconnecting automatically if Wi-Fi drops or the monitor selection changes.
  Future<void> _runMjpegLoop(int epoch) async {
    final watch = Stopwatch()..start();
    var lastFrameMs = 0;
    while (_running && mounted && epoch == _streamEpoch) {
      var receivedAny = false;
      final done = Completer<void>();
      final stream = widget.state.api.screenStream(
        output: _output == 'all' ? null : _output,
        quality: _hdMode ? 70 : 50,
        scale: _hdMode ? 1.0 : 0.75,
        fps: _hdMode ? 12 : 16,
      );

      _streamSub = stream.listen(
        (bytes) {
          if (!_running || !mounted || epoch != _streamEpoch) return;
          receivedAny = true;
          final now = watch.elapsedMilliseconds;
          final dt = lastFrameMs == 0 ? 100 : (now - lastFrameMs).clamp(15, 5000);
          lastFrameMs = now;
          setState(() {
            _failed = false;
            _frame = bytes;
            _aspect = _jpegAspect(bytes) ?? _aspect;
            final instFps = 1000 / dt;
            _fps = _fps == 0 ? instFps : _fps * 0.75 + instFps * 0.25;
          });
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );

      await done.future;
      if (!_running || !mounted || epoch != _streamEpoch) return;

      // Fallback single frame if stream endpoint returned nothing (e.g. older bridge or transient glitch)
      if (!receivedAny) {
        final single = await widget.state.api.screenshot(
          output: _output == 'all' ? null : _output,
          quality: _hdMode ? 65 : 50,
        );
        if (!_running || !mounted || epoch != _streamEpoch) return;
        setState(() {
          _failed = single == null;
          if (single != null) {
            _frame = single;
            _aspect = _jpegAspect(single) ?? _aspect;
          }
        });
        await Future<void>.delayed(Duration(milliseconds: single == null ? 1200 : 350));
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  Future<void> _toggleAudio() async {
    HapticFeedback.selectionClick();
    _scheduleHide();
    if (_audioOn) {
      await Native.stopDesktopAudio();
      if (mounted) setState(() => _audioOn = false);
      return;
    }
    final api = widget.state.api;
    final ok = await Native.startDesktopAudio(
      baseUrl: api.baseUrl,
      token: api.token,
      certPin: api.session.certPin,
      shellToken: api.shellToken,
    );
    if (!mounted) return;
    setState(() => _audioOn = ok);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start desktop audio (is the vault unlocked?)')),
      );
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

  void _showTapDot(Offset local) {
    _tapTimer?.cancel();
    setState(() => _tapIndicator = local);
    _tapTimer = Timer(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _tapIndicator = null);
    });
  }

  void _click(Offset pos, Size size, String button, {String action = 'click'}) {
    HapticFeedback.lightImpact();
    _showTapDot(pos);
    widget.state.api.sendMouse(
      normX: (pos.dx / size.width).clamp(0.0, 1.0),
      normY: (pos.dy / size.height).clamp(0.0, 1.0),
      button: button,
      action: action,
      output: _output == 'all' ? null : _output,
    );
  }

  void _selectOutput(String output) {
    setState(() {
      _output = output;
      _zoom.value = Matrix4.identity();
    });
    _startStream();
    _scheduleHide();
  }

  void _toggleQuality() {
    HapticFeedback.selectionClick();
    setState(() => _hdMode = !_hdMode);
    _startStream();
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
            decoration: const InputDecoration(hintText: 'Send text to desktop'),
            onSubmitted: (t) {
              api.sendKeyboard(text: t, enter: true);
              ctrl.clear();
            },
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in const [
              ('Send', ''),
              ('⏎', 'enter'),
              ('⌫', 'backspace'),
              ('Esc', 'esc'),
              ('Tab', 'tab'),
              ('Super', 'super'),
              ('▲', 'up'),
              ('▼', 'down'),
            ])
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
                  ? Text(_failed ? 'No frame — check connection' : 'Connecting live stream…',
                      style: const TextStyle(color: Colors.white54))
                  : AspectRatio(
                      aspectRatio: _aspect,
                      child: LayoutBuilder(
                        builder: (context, box) => GestureDetector(
                          onTapDown: (d) {
                            _lastTapLocal = d.localPosition;
                            _lastTapSize = box.biggest;
                          },
                          onTapUp: (d) => _click(d.localPosition, box.biggest, 'left'),
                          onDoubleTap: () {
                            if (_lastTapLocal != null && _lastTapSize != null) {
                              _click(_lastTapLocal!, _lastTapSize!, 'left', action: 'double');
                            }
                          },
                          onLongPressStart: (d) => _click(d.localPosition, box.biggest, 'right'),
                          child: Stack(fit: StackFit.expand, children: [
                            Image.memory(
                              _frame!,
                              fit: BoxFit.fill,
                              gaplessPlayback: true,
                              filterQuality: _hdMode ? FilterQuality.medium : FilterQuality.low,
                            ),
                            if (_tapIndicator != null)
                              Positioned(
                                left: _tapIndicator!.dx - 14,
                                top: _tapIndicator!.dy - 14,
                                child: IgnorePointer(
                                  child: Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: HyprTheme.accent, width: 2),
                                      color: HyprTheme.accent.withValues(alpha: 0.22),
                                    ),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        // Right-edge scroll strip: smooth vertical scrolling without interfering with pinch-to-zoom.
        if (_controls)
          Positioned(
            right: 6,
            top: 64,
            bottom: 24,
            width: 38,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _scheduleHide(),
              onPointerMove: (e) {
                _scheduleHide();
                _scrollY += -e.delta.dy * 0.55;
                _flushScroll();
              },
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.38),
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.unfold_more_rounded, size: 20, color: Colors.white.withValues(alpha: 0.72)),
                  ],
                ),
              ),
            ),
          ),
        // Small handle to bring the controls back without clicking on the desktop.
        if (!_controls)
          Positioned(
            top: 8,
            right: 8,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_audioOn) ...[
                _RoundButton(icon: Icons.headphones_rounded, active: true, onTap: _toggleAudio),
                const SizedBox(width: 6),
              ],
              _RoundButton(icon: Icons.more_horiz_rounded, onTap: _toggleControls),
            ]),
          ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 200),
          top: _controls ? 8 : -72,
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
                          label: Text(o == 'focused' ? 'Active' : o == 'all' ? 'All' : o),
                          selected: _output == o,
                          onSelected: (_) => _selectOutput(o),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ]),
                ),
              ),
              Material(
                color: _hdMode ? HyprTheme.accent.withValues(alpha: 0.85) : Colors.black54,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _toggleQuality,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text(
                      _hdMode ? 'HD' : 'Fast',
                      style: TextStyle(
                        color: _hdMode ? Colors.black : Colors.white70,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text('${_fps.toStringAsFixed(1)} fps', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
              const SizedBox(width: 8),
              _RoundButton(
                icon: _audioOn ? Icons.headphones_rounded : Icons.headset_off_rounded,
                active: _audioOn,
                onTap: _toggleAudio,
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
  final bool active;
  const _RoundButton({required this.icon, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) => Material(
        color: active ? HyprTheme.accent : Colors.black54,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: active ? Colors.black : Colors.white, size: 22),
          ),
        ),
      );
}
