import 'package:flutter/material.dart';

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
        if (info == null) return const SheetBody(title: 'HyprLink is up to date', children: []);
        return SheetBody(
          title: 'Version ${info.version}',
          sub: 'From GitHub, ${formatBytes(info.size)}',
          children: [
            if (info.notes.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: MarkdownMessageView(text: info.notes)),
            Hint(switch (u.step) {
              UpdateStep.confirming => 'Android asks whether to install it. HyprLink closes for that, open it again afterwards.',
              _ => 'It comes straight from the project and skips the checks of a store like F-Droid. Android only accepts it with the same signature as this app.',
            }),
            if (u.error.isNotEmpty) ...[Notice(u.error), const Gap(10)],
            if (u.step == UpdateStep.downloading) ...[
              Semantics(
                label: 'Download',
                value: '${u.percent} %',
                child: LinearProgressIndicator(value: u.percent / 100, minHeight: 12, borderRadius: BorderRadius.circular(6), backgroundColor: Raised.control(context), color: context.c.primary),
              ),
              const Gap(12),
              Pill('Cancel, ${u.percent} % loaded', height: 56, size: 16, onTap: u.cancel),
            ] else
              Pill.main(u.step == UpdateStep.confirming ? 'Install' : 'Download and install', height: 56, size: 16, onTap: u.install),
          ],
        );
      },
    );
  }
}
