import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/app_update.dart';
import '../services/desktop_media.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import 'about_sheet.dart';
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
        title: 'Get updates from GitHub?',
        text: 'HyprLink came from ${_update.store}. Updates from GitHub skip the checks ${_update.store} makes before it offers a version.\n\n'
            'Both have the same signature, so ${_update.store} can still update the app later.',
        action: 'Turn on',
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
    return SheetBody(title: 'Settings', children: [
      if (s != null) ListenableBuilder(listenable: s, builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [..._control(s), ..._sync(s)])),
      ListenableBuilder(listenable: _update, builder: (context, _) => _update.known ? _updates() : const SizedBox.shrink()),
      const Heading('Privacy'),
      Group([
        ToggleRow(
          'Allow screenshots',
          key: const Key('settings-allow-screenshots'),
          sub: _allowScreenshots ? 'Also of private pages like the terminal' : 'Private pages like the terminal cannot be captured',
          icon: Icons.screenshot_rounded,
          value: _allowScreenshots,
          onChanged: (v) {
            setState(() => _allowScreenshots = v);
            Native.setAllowScreenshots(v);
          },
        ),
      ]),
      const Gap(16),
      Group([GroupRow('About HyprLink', sub: 'Version and licences', icon: Icons.info_rounded, chevron: true, onTap: () => AboutSheet.show(context, api: widget.api))]),
    ]);
  }

  List<Widget> _control(AppState s) => [
        if (s.moduleEnabled('trackpad')) ...[
          const Heading('Pointer speed'),
          LevelSlider(
            icon: Icons.speed_rounded,
            name: 'Pointer speed',
            value: s.pointerSpeed,
            min: AppState.minPointerSpeed,
            max: AppState.maxPointerSpeed,
            text: (v) => '${v.toStringAsFixed(1)}x',
            onChanged: s.setPointerSpeed,
            onChangeEnd: (v) => s.setPointerSpeed(v, save: true),
          ),
          const Hint('On the trackpad: tap to click, hold to right-click, use two fingers to scroll.'),
        ],
        if (s.moduleEnabled('keyboard')) ...[
          const Heading('Keyboard'),
          Group([ToggleRow('Press Enter after typing', sub: 'Text you send to the PC is submitted right away', icon: Icons.keyboard_return_rounded, value: s.sendEnter, onChanged: s.setSendEnter)]),
        ],
      ];

  List<Widget> _sync(AppState s) => [
        const Heading('Connection'),
        Group([
          ToggleRow(
            'Stay connected',
            key: const Key('settings-background'),
            sub: 'With the app closed, you still get the music controls and what you copy on the PC',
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
              'Always run',
              key: const Key('settings-always'),
              sub: _alwaysRun ? 'Also outside of Wi-Fi, uses more battery' : 'Only runs in Wi-Fi, saves battery',
              icon: Icons.all_inclusive_rounded,
              value: _alwaysRun,
              onChanged: (v) {
                setState(() => _alwaysRun = v);
                DesktopMediaNotification.setAlwaysRun(v);
              },
            ),
        ]),
        if (s.moduleEnabled('clipboard')) ...[
          const Heading('Copy and paste between phone and PC'),
          Group([
            ToggleRow('Text', key: const Key('settings-copy-text'), sub: 'Copy on the PC, paste here. The other way, copy here and open HyprLink.', icon: Icons.content_paste_rounded, value: s.autoClipboardSync, onChanged: s.setAutoClipboardSync),
            ToggleRow('Pictures and files', key: const Key('settings-copy-files'), sub: 'For example, copy a photo on the PC and paste it into a chat', icon: Icons.image_rounded, value: s.autoClipboardMediaSync, onChanged: s.setAutoClipboardMediaSync),
          ]),
        ],
        if (s.moduleEnabled('notifications')) ...[
          const Heading('Phone notifications'),
          Group([
            if (_notifPerm)
              ToggleRow('Show them on the PC', sub: 'Read and answer messages there. Includes sign-in codes.', icon: Icons.notifications_rounded, value: _notifEnabled, onChanged: (v) {
                setState(() => _notifEnabled = v);
                Native.setNotificationMirror(v);
              })
            else
              const GroupRow('Show them on the PC', sub: 'Tap here and allow it in the Android settings', subLines: 2, icon: Icons.notifications_rounded, chevron: true, onTap: Native.openNotificationSettings),
          ]),
        ],
      ];

  Widget _updates() {
    final u = _update;
    final busy = u.step == UpdateStep.checking || u.step == UpdateStep.downloading;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Heading('Updates'),
      Group([
        if (!u.official)
          const GroupRow('Get updates in the app', sub: 'Only works in the official app. Somebody built this one themselves.', subLines: 3, icon: Icons.system_update_rounded)
        else ...[
          ToggleRow(
            'Get updates in the app',
            key: const Key('settings-updates'),
            sub: u.enabled
                ? 'Downloaded from GitHub, where HyprLink is made'
                : u.store.isEmpty
                    ? 'Off, you install new versions yourself'
                    : 'Off, updates come from ${u.store}',
            icon: Icons.system_update_rounded,
            value: u.enabled,
            onChanged: _setUpdates,
          ),
          if (u.enabled) ...[
            ToggleRow(
              'Check automatically',
              key: const Key('settings-updates-auto'),
              sub: u.auto ? 'Once a day, when you open the app' : 'Off, only when you tap the row below',
              icon: Icons.event_repeat_rounded,
              value: u.auto,
              onChanged: u.setAuto,
            ),
            GroupRow(
              u.found != null
                  ? 'Version ${u.found!.version} is out'
                  : u.step == UpdateStep.checking
                      ? 'Asking GitHub'
                      : 'Check for updates',
              sub: u.step == UpdateStep.downloading
                  ? '${u.percent} % loaded'
                  : u.found != null
                      ? 'See what is new and install it'
                      : u.upToDate
                          ? 'You have the newest version'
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
