import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/app_update.dart';
import '../services/desktop_media.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import 'about_sheet.dart';
import 'notification_apps_sheet.dart';
import 'ui.dart';
import 'update_sheet.dart';

/// Every setting of the app, in one place. Before pairing ([state] is null) only what needs no PC.
class SettingsSheet extends StatefulWidget {
  final AppState? state;
  final HyprApiClient? api;

  const SettingsSheet({super.key, this.state, this.api});

  static Future<void> show(BuildContext context, {AppState? state, HyprApiClient? api}) =>
      showSheet<void>(context, (_) => SettingsSheet(state: state, api: api ?? state?.api));

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> with WidgetsBindingObserver {
  final _update = AppUpdate.instance;
  bool _background = false;
  bool _alwaysRun = false;
  bool _notifPerm = false;
  bool _notifEnabled = false;
  bool _hasLanguages = false;
  bool _allowScreenshots = Native.allowScreenshots;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _update.load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's settings, where the user may have allowed the notifications.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final languages = await Native.hasLanguageSettings();
    if (mounted) setState(() => _hasLanguages = languages);
    if (widget.state == null) return;
    final background = await DesktopMediaNotification.isEnabled();
    final alwaysRun = await DesktopMediaNotification.isAlwaysRun();
    final notif = await Native.notificationMirrorStatus();
    if (!mounted) return;
    setState(() {
      _background = background;
      _alwaysRun = alwaysRun;
      _notifPerm = notif.permission;
      _notifEnabled = notif.enabled;
    });
  }

  Future<void> _setUpdates(bool on) async {
    if (on && _update.store.isNotEmpty) {
      final yes = await confirm(
        context,
        title: tr('Get updates from GitHub?'),
        text: tr(
          'HyprLink was installed from {store}. Updates from GitHub skip the checks that {store} makes before it offers a version.\n\n'
          'Both have the same signature, so {store} can still update the app later.',
          {'store': _update.store},
        ),
        action: tr('Turn on'),
      );
      if (!yes) return;
    }
    await _update.setEnabled(on);
  }

  Future<void> _checkForUpdates() async {
    if (_update.found == null) await _update.check();
    if (mounted && _update.found != null) await UpdateSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return SheetBody(title: tr('Settings'), children: [
      if (s != null) ListenableBuilder(listenable: s, builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [..._control(s), ..._sync(s)])),
      ListenableBuilder(listenable: _update, builder: (context, _) => _update.known ? _updates() : const SizedBox.shrink()),
      Heading(tr('Privacy')),
      Group([
        ToggleRow(
          tr('Allow screenshots'),
          key: const Key('settings-allow-screenshots'),
          sub: _allowScreenshots ? tr('Also on private pages like the terminal') : tr('Blocked on private pages like the terminal'),
          icon: Icons.screenshot_rounded,
          value: _allowScreenshots,
          onChanged: (v) {
            setState(() => _allowScreenshots = v);
            Native.setAllowScreenshots(v);
          },
        ),
      ]),
      const Gap(16),
      Group([
        if (_hasLanguages) GroupRow(tr('Language'), key: const Key('settings-language'), sub: tr('English'), icon: Icons.language_rounded, chevron: true, onTap: Native.openLanguageSettings),
        GroupRow(tr('About HyprLink'), sub: tr('Version and licences'), icon: Icons.info_rounded, chevron: true, onTap: () => AboutSheet.show(context, api: widget.api)),
      ]),
    ]);
  }

  List<Widget> _control(AppState s) => [
        if (s.moduleEnabled('trackpad')) ...[
          Heading(tr('Pointer speed')),
          LevelSlider(
            icon: Icons.speed_rounded,
            name: tr('Pointer speed'),
            value: s.pointerSpeed,
            min: AppState.minPointerSpeed,
            max: AppState.maxPointerSpeed,
            text: (v) => '${decimal(v, 1)}x',
            onChanged: s.setPointerSpeed,
            onChangeEnd: (v) => s.setPointerSpeed(v, save: true),
          ),
          Hint(tr('On the trackpad, tap to click, hold to right-click and scroll with two fingers.')),
        ],
        if (s.moduleEnabled('keyboard')) ...[
          Heading(tr('Keyboard')),
          Group([ToggleRow(tr('Press Enter after sending'), sub: tr('Submits your text on the PC right away'), icon: Icons.keyboard_return_rounded, value: s.sendEnter, onChanged: s.setSendEnter)]),
        ],
      ];

  List<Widget> _sync(AppState s) => [
        Heading(tr('Connection')),
        Group([
          ToggleRow(
            tr('Stay connected'),
            key: const Key('settings-background'),
            sub: tr('Keeps media controls and the shared clipboard working when the app is closed'),
            icon: Icons.sync_rounded,
            value: _background,
            onChanged: (v) {
              setState(() => _background = v);
              DesktopMediaNotification.setEnabled(v);
            },
          ),
          // Notifications go to the PC by the same rule, also without the service.
          if (_background || (_notifPerm && _notifEnabled))
            ToggleRow(
              tr('Always run'),
              key: const Key('settings-always'),
              sub: _alwaysRun ? tr('Also on mobile data. Uses more battery.') : tr('Only on Wi-Fi. Saves battery.'),
              icon: Icons.all_inclusive_rounded,
              value: _alwaysRun,
              onChanged: (v) {
                setState(() => _alwaysRun = v);
                DesktopMediaNotification.setAlwaysRun(v);
              },
            ),
        ]),
        if (s.moduleEnabled('clipboard')) ...[
          Heading(tr('Shared clipboard')),
          Group([
            ToggleRow(tr('Text'), key: const Key('settings-copy-text'), sub: tr('Copy on the PC, paste here. For the other direction, open HyprLink after copying.'), icon: Icons.content_paste_rounded, value: s.autoClipboardSync, onChanged: s.setAutoClipboardSync),
            ToggleRow(tr('Images and files'), key: const Key('settings-copy-files'), sub: tr('For example, copy a photo on the PC and paste it into a chat'), icon: Icons.image_rounded, value: s.autoClipboardMediaSync, onChanged: s.setAutoClipboardMediaSync),
          ]),
        ],
        if (s.moduleEnabled('notifications')) ...[
          Heading(tr('Phone notifications')),
          Group([
            if (_notifPerm)
              ToggleRow(tr('Show on the PC'), sub: tr('Read and reply to messages there. Includes sign-in codes.'), icon: Icons.notifications_rounded, value: _notifEnabled, onChanged: (v) {
                setState(() => _notifEnabled = v);
                Native.setNotificationMirror(v);
              })
            else
              GroupRow(tr('Show on the PC'), sub: tr('Tap to allow access in the Android settings'), subLines: 2, icon: Icons.notifications_rounded, chevron: true, onTap: Native.openNotificationSettings),
            if (_notifPerm && _notifEnabled)
              GroupRow(tr('Apps'), key: const Key('settings-notification-apps'), sub: tr('Choose which ones the PC gets to see'), subLines: 2, icon: Icons.apps_rounded, chevron: true, onTap: () => NotificationAppsSheet.show(context)),
          ]),
        ],
      ];

  Widget _updates() {
    final u = _update;
    final busy = u.step == UpdateStep.checking || u.step == UpdateStep.downloading;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Heading(tr('Updates')),
      Group([
        if (!u.official)
          GroupRow(tr('In-app updates'), sub: tr('Only available in the official app'), subLines: 3, icon: Icons.system_update_rounded)
        else ...[
          ToggleRow(
            tr('In-app updates'),
            key: const Key('settings-updates'),
            sub: u.enabled
                ? tr('Downloads new versions from GitHub')
                : u.store.isEmpty
                    ? tr('Off. Install updates manually.')
                    : tr('Off. Updates come from {store}.', {'store': u.store}),
            icon: Icons.system_update_rounded,
            value: u.enabled,
            onChanged: _setUpdates,
          ),
          if (u.enabled) ...[
            ToggleRow(
              tr('Check automatically'),
              key: const Key('settings-updates-auto'),
              sub: u.auto ? tr('Once a day when you open the app') : tr('Off. Check manually below.'),
              icon: Icons.event_repeat_rounded,
              value: u.auto,
              onChanged: u.setAuto,
            ),
            GroupRow(
              u.found != null
                  ? tr('Version {version} is available', {'version': u.found!.version})
                  : u.step == UpdateStep.checking
                      ? tr('Checking for updates…')
                      : tr('Check for updates'),
              sub: u.step == UpdateStep.downloading
                  ? tr('{percent} downloaded', {'percent': percent(u.percent)})
                  : u.found != null
                      ? tr("See what's new and install it")
                      : u.upToDate
                          ? tr('HyprLink is up to date')
                          : null,
              icon: Icons.refresh_rounded,
              chevron: u.found != null,
              trailing: busy ? const Padding(padding: EdgeInsets.all(6), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))) : null,
              onTap: u.step == UpdateStep.checking ? null : _checkForUpdates,
            ),
          ],
        ],
      ]),
      if (u.error.isNotEmpty) ...[const Gap(8), Notice(u.error)],
    ]);
  }
}
