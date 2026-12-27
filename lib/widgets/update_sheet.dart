import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_update.dart';
import '../theme/hypr_theme.dart';
import 'markdown_message_view.dart';
import 'ui.dart';

/// What is new in the version on GitHub, and the one button that gets it.
class UpdateSheet extends StatelessWidget {
  const UpdateSheet({super.key});

  static Future<void> show(BuildContext context) => showSheet<void>(context, (_) => const UpdateSheet());

  @override
  Widget build(BuildContext context) {
    final u = AppUpdate.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final info = u.found;
        if (info == null) return SheetBody(title: tr('HyprLink is up to date'), children: []);
        return SheetBody(
          title: tr('Version {version}', {'version': info.version}),
          sub: tr('From GitHub, {size}', {'size': formatBytes(info.size)}),
          children: [
            if (info.notes.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: MarkdownMessageView(text: info.notes)),
            Hint(switch (u.step) {
              UpdateStep.confirming => tr('Android will ask you to confirm. HyprLink closes during the update, so open it again afterwards.'),
              _ => tr('This version comes directly from the project and skips the checks of a store like F-Droid. Android only installs it if the signature matches.'),
            }),
            if (u.error.isNotEmpty) ...[Notice(u.error), const Gap(10)],
            if (u.step == UpdateStep.downloading) ...[
              Semantics(
                label: tr('Download'),
                value: percent(u.percent),
                child: LinearProgressIndicator(value: u.percent / 100, minHeight: 12, borderRadius: BorderRadius.circular(6), backgroundColor: Raised.control(context), color: context.c.primary),
              ),
              const Gap(12),
              Pill(tr('Cancel ({percent})', {'percent': percent(u.percent)}), height: 56, size: 16, onTap: u.cancel),
            ] else
              Pill.main(u.step == UpdateStep.confirming ? tr('Install') : tr('Download and install'), height: 56, size: 16, onTap: u.install),
          ],
        );
      },
    );
  }
}
