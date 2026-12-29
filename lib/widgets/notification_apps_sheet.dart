import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import 'ui.dart';

/// Which apps may show their notifications on the PC. The phone does not even send the others.
class NotificationAppsSheet extends StatefulWidget {
  const NotificationAppsSheet({super.key});

  static Future<void> show(BuildContext context) => showSheet<void>(context, (_) => const NotificationAppsSheet());

  @override
  State<NotificationAppsSheet> createState() => _NotificationAppsSheetState();
}

class _NotificationAppsSheetState extends State<NotificationAppsSheet> {
  List<({String package, String name, bool blocked})>? _apps;
  final Set<String> _blocked = {};
  String _search = '';

  @override
  void initState() {
    super.initState();
    Native.notificationApps().then((apps) {
      if (!mounted) return;
      _blocked.addAll([for (final a in apps) if (a.blocked) a.package]);
      // Those that are off come first. They keep their place while the list is open.
      setState(() => _apps = [...apps.where((a) => a.blocked), ...apps.where((a) => !a.blocked)]);
    });
  }

  void _set(String package, bool on) {
    setState(() => on ? _blocked.remove(package) : _blocked.add(package));
    Native.setNotificationAppBlocked(package, !on);
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps;
    final wanted = _search.trim().toLowerCase();
    final shown = [for (final a in apps ?? const <({String package, String name, bool blocked})>[]) if (a.name.toLowerCase().contains(wanted)) a];
    return SheetBody(title: tr('Notifications on the PC'), sub: tr('Apps that are off stay on this phone.'), children: [
      Field(hint: tr('Search apps'), icon: Icons.search_rounded, onChanged: (v) => setState(() => _search = v)),
      const Gap(10),
      if (apps == null)
        const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
      else if (shown.isEmpty)
        Padding(padding: const EdgeInsets.all(18), child: Text(tr('No app has this name'), style: flex(15, color: context.c.onSurfaceVariant)))
      else
        Group([for (final a in shown) ToggleRow(a.name, key: ValueKey(a.package), value: !_blocked.contains(a.package), onChanged: (on) => _set(a.package, on))]),
    ]);
  }
}
