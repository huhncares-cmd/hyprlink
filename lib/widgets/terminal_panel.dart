import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/native.dart';
import '../services/remote_terminal.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Colours of the terminal: background and text from the palette, the 16 colours fixed.
TerminalTheme hyprTerminalTheme(ColorScheme c) {
  final dark = c.brightness == Brightness.dark;
  Color pick(int onDark, int onLight) => Color(dark ? onDark : onLight);
  return TerminalTheme(
    cursor: c.primary,
    selection: c.primary.withValues(alpha: 0.35),
    foreground: c.onSurface,
    background: c.surfaceContainerLowest,
    black: pick(0xFF15161E, 0xFF343B58),
    red: pick(0xFFF7768E, 0xFFC4304B),
    green: pick(0xFF9ECE6A, 0xFF4C6B1F),
    yellow: pick(0xFFE0AF68, 0xFF865A10),
    blue: pick(0xFF7AA2F7, 0xFF2C5BC7),
    magenta: pick(0xFFBB9AF7, 0xFF7A42C4),
    cyan: pick(0xFF7DCFFF, 0xFF0B6B87),
    white: pick(0xFFA9B1D6, 0xFF5A6080),
    brightBlack: pick(0xFF6A7096, 0xFF6C7290),
    brightRed: pick(0xFFFF899D, 0xFFB3203C),
    brightGreen: pick(0xFFB9F27C, 0xFF3E5B14),
    brightYellow: pick(0xFFFFC777, 0xFF744B06),
    brightBlue: pick(0xFF8DB0FF, 0xFF1F4BB0),
    brightMagenta: pick(0xFFC7A9FF, 0xFF6A33B0),
    brightCyan: pick(0xFFA4DAFF, 0xFF075A73),
    brightWhite: pick(0xFFC0CAF5, 0xFF2B3046),
    searchHitBackground: c.tertiaryContainer,
    searchHitBackgroundCurrent: c.tertiary,
    searchHitForeground: c.onTertiaryContainer,
  );
}

/// The terminal itself: tap to type (soft keyboard without autocorrect), pinch-free font size
/// from [AppState.terminalFontSize].
class HyprTerminalView extends StatelessWidget {
  final AppState state;
  final bool autofocus;
  const HyprTerminalView({super.key, required this.state, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      child: TerminalView(
        state.terminal.terminal,
        theme: hyprTerminalTheme(context.c),
        textStyle: TerminalStyle(fontFamily: HyprTheme.monoFont, fontSize: state.terminalFontSize, height: 1.15),
        padding: const EdgeInsets.all(16),
        autofocus: autofocus,
        keyboardType: TextInputType.visiblePassword, // no suggestions / autocorrect on Android keyboards
        deleteDetection: true,
        cursorType: TerminalCursorType.block,
      ),
    );
  }
}

/// Keys a phone keyboard lacks. Six fit side by side, the others follow when scrolling.
class TerminalKeyBar extends StatelessWidget {
  final RemoteTerminal term;
  const TerminalKeyBar({super.key, required this.term});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = term.terminal;

    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth > 560 ? 64.0 : (box.maxWidth - 12 - 5 * 6) / 6;
      Widget k(String label, VoidCallback send, {IconData? icon, bool strong = false, String? name}) => Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Semantics(
              button: true,
              label: name ?? label,
              excludeSemantics: true,
              onTap: send,
              child: Press(
                color: strong ? c.secondaryContainer : c.surfaceContainerHighest,
                radius: BorderRadius.circular(16),
                onTap: () {
                  tick();
                  send();
                },
                child: SizedBox(
                  width: width,
                  height: 48,
                  child: Center(
                    child: icon != null
                        ? Icon(icon, size: 22, color: strong ? c.onSecondaryContainer : c.onSurface)
                        : Txt(label, 15, w: 550, color: strong ? c.onSecondaryContainer : c.onSurface),
                  ),
                ),
              ),
            ),
          );
      Widget key(String label, TerminalKey code, {IconData? icon, String? name}) => k(label, () => t.keyInput(code), icon: icon, name: name);
      Widget ctrl(String letter) => k('^$letter', () => t.charInput(letter.toLowerCase().codeUnitAt(0), ctrl: true), strong: true, name: tr('Control {key}', {'key': letter}));

      return SizedBox(
        height: 48,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          key('Esc', TerminalKey.escape, name: tr('Escape')),
          key('Tab', TerminalKey.tab),
          for (final l in const ['C', 'D', 'Z', 'L', 'R']) ctrl(l),
          key('', TerminalKey.arrowLeft, icon: Icons.keyboard_arrow_left_rounded, name: tr('Left')),
          key('', TerminalKey.arrowUp, icon: Icons.keyboard_arrow_up_rounded, name: tr('Up')),
          key('', TerminalKey.arrowDown, icon: Icons.keyboard_arrow_down_rounded, name: tr('Down')),
          key('', TerminalKey.arrowRight, icon: Icons.keyboard_arrow_right_rounded, name: tr('Right')),
          key('Home', TerminalKey.home),
          key('End', TerminalKey.end),
          key('PgUp', TerminalKey.pageUp, name: tr('Page up')),
          key('PgDn', TerminalKey.pageDown, name: tr('Page down')),
          for (final sign in const ['|', '~', '/', '-', '&', '>', '\$']) k(sign, () => t.textInput(sign)),
        ]),
      );
    });
  }
}

/// Says what is wrong with the shell; nothing at all while it simply works.
class TerminalStatus extends StatelessWidget {
  final RemoteTerminal term;
  const TerminalStatus({super.key, required this.term});

  @override
  Widget build(BuildContext context) {
    if (term.connected && !term.exited) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Notice(term.status, icon: term.connecting ? Icons.sync_rounded : Icons.link_off_rounded, error: !term.connecting && !term.exited),
    );
  }
}

/// The terminal as a page of the PC tab, with the navigation still visible.
class TerminalPage extends StatefulWidget {
  final AppState state;
  final VoidCallback onBack;
  const TerminalPage({super.key, required this.state, required this.onBack});

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    Native.pushSecureOverlay();
  }

  @override
  void dispose() {
    Native.popSecureOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s.terminal,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageTop('Terminal', onBack: widget.onBack, trailing: [
            IconAction(Icons.restart_alt_rounded, tip: tr('New session'), onTap: s.terminal.restart),
            IconAction(Icons.fullscreen_rounded, tip: tr('Fullscreen'), onTap: () => TerminalScreen.open(context, s)),
            if (s.vaultOpen) IconAction(Icons.lock_open_rounded, tip: tr('Lock'), onTap: s.lockVault),
          ]),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: TerminalStatus(term: s.terminal)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ClipRRect(borderRadius: BorderRadius.circular(28), child: HyprTerminalView(state: s)),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(12, 10, 0, 10), child: TerminalKeyBar(term: s.terminal)),
        ]),
      );
}

/// The same shell over the whole screen, also sideways.
class TerminalScreen extends StatefulWidget {
  final AppState state;
  const TerminalScreen({super.key, required this.state});

  static Future<void> open(BuildContext context, AppState state) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => TerminalScreen(state: state)));

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  AppState get s => widget.state;
  bool _landscape = false;
  bool _popped = false;

  void _onAppStateChanged() {
    if (!mounted || _popped) return;
    if (s.moduleVaultLocked('terminal') || !s.moduleEnabled('terminal')) {
      _popped = true;
      s.terminal.disconnect(clearScreen: true);
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  void initState() {
    super.initState();
    Native.pushSecureOverlay();
    s.addListener(_onAppStateChanged);
    s.terminal.connect();
  }

  @override
  void dispose() {
    s.removeListener(_onAppStateChanged);
    Native.popSecureOverlay();
    SystemChrome.setPreferredOrientations(const []);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  /// Sideways there are about 130 columns: wide output (htop, logs) fits without wrapping.
  void _toggleLandscape() {
    setState(() => _landscape = !_landscape);
    SystemChrome.setPreferredOrientations(
        _landscape ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(_landscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  void _zoom(double delta) => setState(() => s.terminalFontSize = (s.terminalFontSize + delta).clamp(7.0, 20.0));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.c.surfaceContainerLowest,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(children: [
              IconAction(Icons.fullscreen_exit_rounded, tip: tr('Exit fullscreen'), onTap: () => Navigator.of(context).pop()),
              const Spacer(),
              IconAction(Icons.text_decrease_rounded, tip: tr('Smaller text'), onTap: () => _zoom(-1)),
              IconAction(Icons.text_increase_rounded, tip: tr('Larger text'), onTap: () => _zoom(1)),
              IconAction(_landscape ? Icons.stay_current_portrait_rounded : Icons.stay_current_landscape_rounded, tip: _landscape ? tr('Portrait') : tr('Landscape'), onTap: _toggleLandscape),
              IconAction(Icons.restart_alt_rounded, tip: tr('New session'), onTap: s.terminal.restart),
            ]),
          ),
          ListenableBuilder(
            listenable: s.terminal,
            builder: (context, _) => Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: TerminalStatus(term: s.terminal)),
          ),
          Expanded(child: HyprTerminalView(state: s, autofocus: true)),
          Padding(padding: const EdgeInsets.fromLTRB(12, 4, 0, 8), child: TerminalKeyBar(term: s.terminal)),
        ]),
      ),
    );
  }
}
