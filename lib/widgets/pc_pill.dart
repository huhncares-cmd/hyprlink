import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Lets every page open the sheet about the PC without knowing the home screen.
class HomeScope extends InheritedWidget {
  final VoidCallback openPc;
  const HomeScope({super.key, required this.openPc, required super.child});

  static HomeScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HomeScope>();

  @override
  bool updateShouldNotify(HomeScope oldWidget) => openPc != oldWidget.openPc;
}

/// Name of the PC in the top right corner; red and "Offline" when it does not answer.
class PcPill extends StatelessWidget {
  final AppState state;
  const PcPill({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final away = state.unreachable;
    final host = state.api.hostname.isEmpty ? 'My PC' : state.api.hostname;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
      child: Pill(
        away ? 'Offline' : host,
        icon: away ? Icons.link_off_rounded : Icons.computer_rounded,
        busy: !away && !state.isOnline,
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        bg: away ? c.errorContainer : c.surfaceContainerHigh,
        fg: away ? c.onErrorContainer : c.onSurface,
        onTap: () => HomeScope.maybeOf(context)?.openPc(),
      ),
    );
  }
}
