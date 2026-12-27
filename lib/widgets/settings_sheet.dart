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
  bool _onMobile = true;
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
    final onMobile = await DesktopMediaNotification.isSyncOnMobile();
    final notif = await Native.notificationMirrorStatus();
    if (!mounted) return;
    setState(() {
      _background = background;
      _onMobile = onMobile;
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
          sub: _allowScreenshots ? 'Everything can be captured, also the terminal' : 'Terminal, live view and locked parts stay hidden',
          icon: Icons.screenshot_rounded,
          value: _allowScreenshots,
          onChanged: (v) {
            setState(() => _allowScreenshots = v);
            Native.setAllowScreenshots(v);
          },
        ),
      ]),
      const Gap(16),
      Group([GroupRow('About HyprLink', sub: 'Version, keys and licences', icon: Icons.info_rounded, chevron: true, onTap: () => AboutSheet.show(context, api: widget.api))]),
    ]);
  }

  List<Widget> _control(AppState s) {
    final pad = s.moduleEnabled('trackpad'), keyboard = s.moduleEnabled('keyboard');
    return [
      if (pad || keyboard) Heading(pad && keyboard ? 'Trackpad and keyboard' : pad ? 'Trackpad' : 'Keyboard'),
      if (pad) ...[
        LevelSlider(
          icon: Icons.speed_rounded,
          name: 'Pointer speed',
          value: s.pointerSpeed,
          min: AppState.minPointerSpeed,
          max: AppState.maxPointerSpeed,
          text: (v) => 'Pointer ${v.toStringAsFixed(1)}x',
          onChanged: s.setPointerSpeed,
          onChangeEnd: (v) => s.setPointerSpeed(v, save: true),
        ),
        const Hint('Tap to click, hold for a right click, move two fingers to scroll.'),
      ],
      if (keyboard) Group([ToggleRow('Press Enter after sending text', icon: Icons.keyboard_return_rounded, value: s.sendEnter, onChanged: s.setSendEnter)]),
    ];
  }

  List<Widget> _sync(AppState s) {
    final text = s.autoClipboardSync, media = s.autoClipboardMediaSync;
    return [
      const Heading('In sync with the PC'),
      Group([
        ToggleRow(
          'Run in the background',
          key: const Key('settings-background'),
          sub: 'Shows the player of the PC in the notifications',
          icon: Icons.sync_rounded,
          value: _background,
          onChanged: (v) {
            setState(() => _background = v);
            DesktopMediaNotification.setEnabled(v);
          },
        ),
        if (_background)
          ToggleRow(
            'Stay in sync on the road',
            sub: _onMobile ? 'On mobile data too, while a VPN is on' : 'Only in Wi-Fi, even with a VPN',
            icon: Icons.vpn_lock_rounded,
            value: _onMobile,
            onChanged: (v) {
              setState(() => _onMobile = v);
              DesktopMediaNotification.setSyncOnMobile(v);
            },
          ),
        if (s.moduleEnabled('clipboard')) ...[
          ToggleRow(
            'Sync the clipboard',
            key: const Key('settings-clipboard'),
            sub: text ? (media ? 'Text and images' : 'Only text') : (media ? 'Only images' : 'Only with the buttons under Files'),
            icon: Icons.content_paste_rounded,
            value: text || media,
            onChanged: (on) {
              s.setAutoClipboardSync(on);
              if (!on) s.setAutoClipboardMediaSync(false);
            },
          ),
          if (text || media) ToggleRow('Images and files too', icon: Icons.image_rounded, value: media, onChanged: s.setAutoClipboardMediaSync),
        ],
        if (s.moduleEnabled('notifications'))
          if (_notifPerm)
            ToggleRow('Show notifications on the PC', sub: 'Including codes for signing in', icon: Icons.notifications_rounded, value: _notifEnabled, onChanged: (v) {
              setState(() => _notifEnabled = v);
              Native.setNotificationMirror(v);
            })
          else
            const GroupRow('Show notifications on the PC', sub: 'Android first has to allow it', icon: Icons.notifications_rounded, chevron: true, onTap: Native.openNotificationSettings),
      ]),
    ];
  }

  Widget _updates() {
    final u = _update;
    final busy = u.step == UpdateStep.checking || u.step == UpdateStep.downloading;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Heading('Updates'),
      Group([
        if (!u.official)
          const GroupRow('Updates from GitHub', sub: 'Not possible, this build is signed with another key', subLines: 2, icon: Icons.system_update_rounded)
        else ...[
          ToggleRow(
            'Updates from GitHub',
            key: const Key('settings-updates'),
            sub: u.enabled
                ? 'Straight from the project'
                : u.store.isEmpty
                    ? 'Off'
                    : 'Off, updates come from ${u.store}',
            icon: Icons.system_update_rounded,
            value: u.enabled,
            onChanged: _setUpdates,
          ),
          if (u.enabled) ...[
            ToggleRow(
              'Check automatically',
              key: const Key('settings-updates-auto'),
              sub: u.auto ? 'Once a day, when you open the app' : 'Only when you tap below',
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
