import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/compat.dart';
import 'settings_sheet.dart';
import 'ui.dart';

/// App and PC do not fit together: says which one to update, and how.
class CompatSheet extends StatelessWidget {
  final AppState state;
  const CompatSheet({super.key, required this.state});

  static Future<void> show(BuildContext context, AppState state) => showSheet<void>(context, (_) => CompatSheet(state: state));

  @override
  Widget build(BuildContext context) {
    final problem = state.compatProblem;
    final app = problem.tooOld == TooOld.app;
    return SheetBody(
      title: app ? tr('Update the app') : tr('Update HyprLink on your PC'),
      children: [
        Notice(problem.text, icon: Icons.system_update_rounded, error: false),
        const Gap(6),
        Hint(app
            ? tr('Get the update from where you installed the app, or look for it in the settings. Your PC stays paired.')
            : tr('On Arch Linux, update the package hyprlink-desktop and restart HyprLink on the PC. Your phone stays paired.')),
        const Gap(6),
        Row(children: [
          if (app) ...[
            Expanded(
              child: Pill.main(tr('Settings'), height: 56, size: 16, onTap: () {
                Navigator.pop(context);
                SettingsSheet.show(context, state: state);
              }),
            ),
            const Gap(8),
          ],
          Expanded(child: Pill(tr('Later'), height: 56, size: 16, onTap: () => Navigator.pop(context))),
        ]),
      ],
    );
  }
}
