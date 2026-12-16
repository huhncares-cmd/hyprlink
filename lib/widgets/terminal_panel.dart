import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../services/app_state.dart';
import '../services/native.dart';
import '../services/remote_terminal.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// xterm colours derived from the desktop palette (Tokyo-Night-like ANSI colours).
TerminalTheme hyprTerminalTheme() => TerminalTheme(
      cursor: HyprTheme.accent,
      selection: HyprTheme.accent.withValues(alpha: 0.35),
      foreground: HyprTheme.textPrimary,
      background: HyprTheme.bgBase,
      black: const Color(0xFF15161E),
      red: const Color(0xFFF7768E),
      green: const Color(0xFF9ECE6A),
      yellow: const Color(0xFFE0AF68),
      blue: const Color(0xFF7AA2F7),
      magenta: const Color(0xFFBB9AF7),
      cyan: const Color(0xFF7DCFFF),
      white: const Color(0xFFA9B1D6),
      brightBlack: const Color(0xFF414868),
      brightRed: const Color(0xFFFF899D),
      brightGreen: const Color(0xFFB9F27C),
      brightYellow: const Color(0xFFFFC777),
      brightBlue: const Color(0xFF8DB0FF),
      brightMagenta: const Color(0xFFC7A9FF),
      brightCyan: const Color(0xFFA4DAFF),
      brightWhite: const Color(0xFFC0CAF5),
      searchHitBackground: const Color(0xFFE0AF68),
      searchHitBackgroundCurrent: const Color(0xFF9ECE6A),
      searchHitForeground: const Color(0xFF15161E),
    );

/// The terminal itself: tap to type (soft keyboard without autocorrect), pinch-free font size
/// from [AppState.terminalFontSize].
class HyprTerminalView extends StatelessWidget {
  final AppState state;
  final bool autofocus;
  const HyprTerminalView({super.key, required this.state, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return TerminalView(
      state.terminal.terminal,
      theme: hyprTerminalTheme(),
      textStyle: TerminalStyle(fontFamily: 'JetBrainsMonoNF', fontSize: state.terminalFontSize, height: 1.15),
      padding: const EdgeInsets.all(8),
      autofocus: autofocus,
      keyboardType: TextInputType.visiblePassword, // no suggestions / autocorrect on Android keyboards
      deleteDetection: true,
      cursorType: TerminalCursorType.block,
    );
  }
}

/// Keys a phone keyboard lacks: Esc, Tab, Ctrl combos, arrows, paging and a few symbols.
class TerminalKeyBar extends StatelessWidget {
  final RemoteTerminal term;
  const TerminalKeyBar({super.key, required this.term});

  @override
  Widget build(BuildContext context) {
    final t = term.terminal;
    void key(TerminalKey k) {
      HapticFeedback.selectionClick();
      t.keyInput(k);
    }

    void ctrl(String c) {
      HapticFeedback.selectionClick();
      t.charInput(c.codeUnitAt(0), ctrl: true);
    }

    void text(String s) {
      HapticFeedback.selectionClick();
      t.textInput(s);
    }

    Widget k(String label, VoidCallback onTap, {IconData? icon, bool accent = false}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Material(
            color: accent ? HyprTheme.accent.withValues(alpha: 0.16) : HyprTheme.bgElevated,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Container(
                height: 38,
                constraints: const BoxConstraints(minWidth: 42),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                child: icon != null
                    ? Icon(icon, size: 18, color: HyprTheme.textPrimary)
                    : Text(label,
                        style: TextStyle(
                          fontFamily: 'JetBrainsMonoNF',
                          fontSize: 13,
                          height: 1.0,
                          fontWeight: FontWeight.w700,
                          color: accent ? HyprTheme.accent : HyprTheme.textPrimary,
                        )),
              ),
            ),
          ),
        );

    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [
          k('Esc', () => key(TerminalKey.escape)),
          k('Tab', () => key(TerminalKey.tab)),
          k('^C', () => ctrl('c'), accent: true),
          k('^D', () => ctrl('d'), accent: true),
          k('^Z', () => ctrl('z'), accent: true),
          k('^L', () => ctrl('l'), accent: true),
          k('^R', () => ctrl('r'), accent: true),
          k('', () => key(TerminalKey.arrowLeft), icon: Icons.keyboard_arrow_left_rounded),
          k('', () => key(TerminalKey.arrowUp), icon: Icons.keyboard_arrow_up_rounded),
          k('', () => key(TerminalKey.arrowDown), icon: Icons.keyboard_arrow_down_rounded),
          k('', () => key(TerminalKey.arrowRight), icon: Icons.keyboard_arrow_right_rounded),
          k('Home', () => key(TerminalKey.home)),
          k('End', () => key(TerminalKey.end)),
          k('PgUp', () => key(TerminalKey.pageUp)),
          k('PgDn', () => key(TerminalKey.pageDown)),
          for (final c in const ['|', '~', '/', '-', '&', '>', '\$'])
            k(c, () => text(c)),
        ],
      ),
    );
  }
}

/// Small status dot + text, e.g. "Connected · live".
class TerminalStatus extends StatelessWidget {
  final RemoteTerminal term;
  const TerminalStatus({super.key, required this.term});

  @override
  Widget build(BuildContext context) {
    final color = term.exited
        ? HyprTheme.textMuted
        : term.connected
            ? HyprTheme.success
            : term.connecting
                ? HyprTheme.warning
                : HyprTheme.danger;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Text(term.status, style: TextStyle(fontSize: 12, height: 1.0, color: HyprTheme.textMuted)),
    ]);
  }
}

/// Fullscreen terminal sharing the same session as the PC tab.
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

  /// Landscape gives ~130 columns: wide output (fastfetch, htop, logs) fits without wrapping.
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
      backgroundColor: HyprTheme.bgBase,
      appBar: AppBar(
        backgroundColor: HyprTheme.bgSurface,
        titleSpacing: 0,
        title: ListenableBuilder(
          listenable: s.terminal,
          builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Terminal', style: TextStyle(fontSize: 16, height: 1.2, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
            const SizedBox(height: 2),
            TerminalStatus(term: s.terminal),
          ]),
        ),
        actions: [
          SmallIconButton(_landscape ? Icons.stay_current_portrait_rounded : Icons.stay_current_landscape_rounded,
              tooltip: _landscape ? 'Portrait' : 'Landscape', color: HyprTheme.accent, onPressed: _toggleLandscape),
          SmallIconButton(Icons.text_decrease_rounded, tooltip: 'Smaller font', onPressed: () => _zoom(-1)),
          SmallIconButton(Icons.text_increase_rounded, tooltip: 'Larger font', onPressed: () => _zoom(1)),
          SmallIconButton(Icons.restart_alt_rounded, tooltip: 'Restart', onPressed: s.terminal.restart),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(child: HyprTerminalView(state: s, autofocus: true)),
          Container(
            color: HyprTheme.bgSurface,
            padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
            child: TerminalKeyBar(term: s.terminal),
          ),
        ]),
      ),
    );
  }
}
