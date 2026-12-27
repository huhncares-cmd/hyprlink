import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import '../widgets/key_grid.dart';
import '../widgets/ui.dart';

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
      toast(context, tr('PC audio is not available'));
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
    void send() {
      if (ctrl.text.isEmpty) return;
      api.sendKeyboard(text: ctrl.text, enter: true);
      ctrl.clear();
    }

    await showSheet<void>(
      context,
      (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Field(
            controller: ctrl,
            hint: api.hostname.isEmpty ? tr('Type on the PC') : tr('Type on {host}', {'host': api.hostname}),
            autofocus: true,
            action: TextInputAction.send,
            onSubmitted: (_) => send(),
            trailing: [RoundButton(Icons.send_rounded, tip: tr('Send'), size: 42, iconSize: 20, bg: ctx.c.primary, fg: ctx.c.onPrimary, onTap: send)],
          ),
          const Gap(8),
          KeyGrid(api: api),
        ]),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  Widget build(BuildContext context) {
    // Always dark: bright bars next to the picture would only distract.
    final seed = HyprTheme.paletteNotifier.value.seed;
    return Theme(data: HyprTheme.buildTheme(HyprPalette(seed: seed)), child: Builder(builder: _screen));
  }

  Widget _screen(BuildContext context) {
    final c = context.c;
    final outputs = ['focused', ...widget.monitors, 'all'];
    final bar = c.surfaceContainerHigh.withValues(alpha: 0.92);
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
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      if (!_failed) ...[const CircularProgressIndicator(strokeWidth: 3), const Gap(16)],
                      Txt(_failed ? tr('No picture from the PC') : tr('Loading…'), 16, color: c.onSurfaceVariant),
                    ])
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
                            Image.memory(_frame!, fit: BoxFit.fill, gaplessPlayback: true, filterQuality: _hdMode ? FilterQuality.medium : FilterQuality.low),
                            if (_tapIndicator != null)
                              Positioned(
                                left: _tapIndicator!.dx - 14,
                                top: _tapIndicator!.dy - 14,
                                child: IgnorePointer(
                                  child: Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.primary, width: 2), color: c.primary.withValues(alpha: 0.22)),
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
        // Scrolls with one finger, so two fingers stay free for zooming.
        if (_controls)
          Positioned(
            right: 6,
            top: 72,
            bottom: 16,
            width: 44,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _scheduleHide(),
              onPointerMove: (e) {
                _scheduleHide();
                _scrollY += -e.delta.dy * 0.55;
                _flushScroll();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(22)),
                child: const Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Icon(Icons.keyboard_arrow_up_rounded), Icon(Icons.keyboard_arrow_down_rounded)]),
              ),
            ),
          ),
        // Brings the controls back without clicking on the PC.
        if (!_controls)
          Positioned(top: 10, right: 8, child: RoundButton(Icons.more_horiz_rounded, tip: tr('Show controls'), size: 44, bg: bar, fg: c.onSurface, onTap: _toggleControls)),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          top: _controls ? 10 : -76,
          left: 8,
          right: 8,
          child: SafeArea(
            bottom: false,
            child: Row(children: [
              RoundButton(Icons.close_rounded, tip: tr('Close'), bg: bar, fg: c.onSurface, onTap: () => Navigator.of(context).pop()),
              const Gap(8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: outputs.length * 104.0,
                    child: Segments(
                      [for (final o in outputs) (null, o == 'focused' ? tr('Active') : o == 'all' ? tr('All') : o)],
                      selected: outputs.indexOf(_output),
                      bg: bar,
                      onTap: (i) => _selectOutput(outputs[i]),
                    ),
                  ),
                ),
              ),
              const Gap(8),
              Txt('${_fps.round()} fps', 13, w: 500, color: Colors.white70),
              const Gap(10),
              Pill(_hdMode ? tr('Sharp') : tr('Smooth'), onTap: _toggleQuality, bg: _hdMode ? c.primary : bar, fg: _hdMode ? c.onPrimary : c.onSurface),
              const Gap(6),
              RoundButton(_audioOn ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                  tip: _audioOn ? tr('Stop PC audio') : tr('Play PC audio on this phone'), bg: _audioOn ? c.primary : bar, fg: _audioOn ? c.onPrimary : c.onSurface, onTap: _toggleAudio),
              const Gap(6),
              RoundButton(Icons.keyboard_rounded, tip: tr('Keyboard'), bg: bar, fg: c.onSurface, onTap: _keyboard),
            ]),
          ),
        ),
      ]),
    );
  }
}
