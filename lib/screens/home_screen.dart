import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/app_state.dart';
import '../services/app_update.dart';
import '../services/desktop_media.dart';
import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../services/session_store.dart';
import '../services/transfers.dart';
import '../widgets/compat_sheet.dart';
import '../widgets/media_player.dart';
import '../widgets/pc_pill.dart';
import '../widgets/pc_sheet.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/share_sheet.dart';
import '../widgets/transfer_bar.dart';
import '../widgets/ui.dart';
import '../widgets/update_sheet.dart';
import 'login_screen.dart';
import 'tabs/assistant_tab.dart';
import 'tabs/control_tab.dart';
import 'tabs/files_tab.dart';
import 'tabs/pc_tab.dart';

class HomeScreen extends StatefulWidget {
  final HyprApiClient api;
  final VoidCallback onLogout;

  /// Goes on with another paired PC.
  final void Function(HyprApiClient next)? onSwitchPc;

  /// Shown once at the start.
  final String notice;

  const HomeScreen({super.key, required this.api, required this.onLogout, this.onSwitchPc, this.notice = ''});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final AppState _state = AppState(
    widget.api,
    onSessionLost: _sessionLost,
    onEndpointChanged: _syncMediaService,
  );
  final _pcTab = GlobalKey<PcTabState>();
  StreamSubscription<String>? _messages;
  StreamSubscription<SavedFile>? _savedFiles;
  int _tab = 0;
  PcPage _pcPage = PcPage.overview;
  bool _wasBackgrounded = false;
  bool _compatShown = false;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state.addListener(_showCompatProblem);
    _state.start();
    _messages = _state.messages.listen((m) {
      if (mounted) toast(context, m);
    });
    _savedFiles = _state.savedFiles.listen((f) {
      if (mounted) toast(context, tr('Saved: {path}', {'path': f.path}), action: tr('Open'), onAction: f.open);
    });
    _syncMediaService(widget.api.baseUrl, widget.api.session.allKnownUrls);
    Native.files.setMethodCallHandler((call) async {
      if (call.method == 'onSharedIntent') {
        _showShared();
      } else if (call.method == 'onPhoneClipboardChanged' && call.arguments is String) {
        _state.onPhoneClipboardChanged(call.arguments as String);
      } else if (call.method == 'onPhoneClipboardMedia' && call.arguments is Map) {
        _state.onPhoneClipboardMedia(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.notice.isNotEmpty && mounted) toast(context, widget.notice);
      _showShared();
    });
    DesktopMediaNotification.listenForOpen(_openPlayer, onPush: _state.onPushWaiting).then((coldStart) {
      if (coldStart) WidgetsBinding.instance.addPostFrameCallback((_) => _openPlayer());
    });
    _lookForUpdate();
  }

  /// What another app shared, also before the phone was paired.
  Future<void> _showShared() async {
    final shared = await Native.takeShared();
    if (shared != null && mounted) ShareToDesktopSheet.showFromPayload(context, _state, shared);
  }

  /// Once at every start, for as long as app and PC do not fit together.
  void _showCompatProblem() {
    if (_compatShown || !_state.compatProblem.exists) return;
    _compatShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) CompatSheet.show(context, _state);
    });
  }

  Future<void> _lookForUpdate() async {
    final info = await AppUpdate.instance.autoCheck();
    if (info != null && mounted) toast(context, tr('HyprLink {version} is available', {'version': info.version}), action: tr('View'), onAction: () => UpdateSheet.show(context));
  }

  void _syncMediaService(String baseUrl, List<String> knownUrls) {
    if (_left) return;
    DesktopMediaNotification.start(
      baseUrl: baseUrl,
      token: widget.api.token,
      pin: widget.api.session.certPin,
      host: widget.api.hostname,
      knownUrls: knownUrls,
      slot: widget.api.session.slot,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
      _state.onAppPaused();
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      _state.onAppResumed();
      _lookForUpdate();
    }
  }

  void _openPlayer() {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    MediaPlayerSheet.show(context, _state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Native.files.setMethodCallHandler(null);
    DesktopMediaNotification.clearOpenListener();
    _messages?.cancel();
    _savedFiles?.cancel();
    _state.dispose();
    super.dispose();
  }

  /// Nothing of this PC stays open, on the screen or in the background.
  Future<void> _leave() async {
    _left = true;
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    _state.terminal.disconnect(clearScreen: true);
    await Native.stopDesktopAudio();
    await Native.clearSecureWindow();
    await DesktopMediaNotification.syncVaultToken('');
    await DesktopMediaNotification.stop(forgetToken: true);
    await Native.setAllowLocalOnlyNotifications(false); // the next PC says what it wants
    await Native.clearCaches();
  }

  Future<void> _sessionLost() async {
    if (!mounted) return;
    await _leave();
    await DeviceKey.clear(widget.api.session.slot);
    await widget.api.logout(skipRemote: true);
    if (mounted) widget.onLogout();
  }

  Future<void> _logout({bool everywhere = false}) async {
    await _leave();
    await widget.api.logout(everywhere: everywhere);
    await DeviceKey.clear(widget.api.session.slot);
    if (mounted) widget.onLogout();
  }

  /// This PC stays paired, but its Vault is closed.
  Future<void> _switchTo(HyprApiClient next) async {
    if (_state.vaultOpen) {
      try {
        await widget.api.lockVault().timeout(const Duration(seconds: 2));
      } catch (_) {
        // It closes by itself after a while.
      }
    }
    widget.api.shellToken = '';
    await _leave();
    if (mounted) widget.onSwitchPc?.call(next);
  }

  Future<void> _addPc() async {
    final next = HyprApiClient(StoredSession(slot: await SessionStore.freeSlot()), saves: false);
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (page) => LoginScreen(api: next, onAuthenticated: () => _switchTo(next), onCancel: () => Navigator.pop(page)),
    ));
  }

  void _runInShell(String command) {
    if (!_state.showPcTab || !_state.moduleEnabled('terminal')) {
      toast(context, tr('The terminal is turned off on the PC'));
      return;
    }
    var pcIdx = 0;
    if (_state.showControlTab) pcIdx++;
    if (_state.showFilesTab) pcIdx++;
    setState(() => _tab = pcIdx);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pcTab.currentState?.run(command));
  }

  void _openSettings() => SettingsSheet.show(context, state: _state);

  void _openPc() => showSheet<void>(
        context,
        (_) => PcSheet(
          state: _state,
          onPlayer: _state.moduleEnabled('media') ? _openPlayer : null,
          onLogout: _logout,
          onLogoutEverywhere: () => _logout(everywhere: true),
          onSwitch: (pc) => _switchTo(HyprApiClient(pc, saves: false)),
          onAdd: _addPc,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final s = _state;
        final names = [
          if (s.showControlTab) 'Control',
          if (s.showFilesTab) 'Files',
          if (s.showPcTab) 'PC',
          if (s.aiEnabled) 'Assistant',
        ];
        final tab = names.isEmpty ? 0 : _tab.clamp(0, names.length - 1);
        final current = names.isEmpty ? 'HyprLink' : names[tab];
        final away = s.unreachable;
        bool active(String name) => !away && current == name;
        final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
        // Control has the player on its sheet, and the terminal needs the space.
        final player = active('PC') && _pcPage != PcPage.terminal && !typing && s.hasMedia && s.moduleEnabled('media');

        return HomeScope(
          openPc: _openPc,
          openSettings: _openSettings,
          child: Scaffold(
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: names.isEmpty
                    ? _message('HyprLink', title: tr('No features enabled'), text: tr('All features are turned off. Turn on what you need in the HyprLink settings on your PC.'))
                    : Stack(children: [
                        Offstage(
                          offstage: away,
                          child: IndexedStack(index: tab, sizing: StackFit.expand, children: [
                            for (final name in names)
                              switch (name) {
                                'Control' => ControlTab(key: const ValueKey('Control'), state: s, active: active(name)),
                                'Files' => _column(FilesTab(key: const ValueKey('Files'), state: s, active: active(name))),
                                'PC' => _column(PcTab(key: _pcTab, state: s, active: active(name), onPage: (p) => setState(() => _pcPage = p))),
                                _ => _column(AssistantTab(key: const ValueKey('Assistant'), state: s, onRunInShell: _runInShell)),
                              },
                          ]),
                        ),
                        if (away) Positioned.fill(child: _awayPage(current)),
                      ]),
              ),
              if (!typing) TransferBar(state: s),
              if (s.compatProblem.exists && !typing)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: GestureDetector(onTap: () => CompatSheet.show(context, s), child: Notice(s.compatProblem.text, icon: Icons.system_update_rounded, error: false)),
                ),
              if (player) Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4), child: PlayerRow(state: s)),
            ]),
            bottomNavigationBar: names.length < 2 || typing
                ? null
                : HyprNavBar(
                    selected: tab,
                    onSelected: (i) {
                      if (i == tab && current == 'PC') _pcTab.currentState?.openPage(PcPage.overview);
                      setState(() => _tab = i);
                    },
                    items: [
                      for (final name in names)
                        switch (name) {
                          'Control' => (Icons.touch_app_outlined, Icons.touch_app_rounded, tr(name)),
                          'Files' => (Icons.folder_outlined, Icons.folder_rounded, tr(name)),
                          'PC' => (Icons.desktop_windows_outlined, Icons.desktop_windows_rounded, tr(name)),
                          _ => (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded, tr(name)),
                        },
                    ],
                  ),
          ),
        );
      },
    );
  }

  /// On tablets lists would get too wide to read; the trackpad may use the whole screen.
  static Widget _column(Widget page) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: page));

  Widget _awayPage(String page) {
    final host = widget.api.hostname.isEmpty ? tr('Your PC') : widget.api.hostname;
    final other = _state.connectionDetail == AppState.otherDevice;
    return _message(
      page,
      title: tr("{host} isn't responding", {'host': host}),
      text: other
          ? tr('Another device is now using its old address. Still looking for {host}.', {'host': host})
          : tr('Make sure the PC is awake and on the same network. HyprLink keeps trying to connect.'),
      children: [
        Row(children: [
          Expanded(
            child: Pill.main(_state.isOffline ? tr('Try again') : tr('Searching…'), height: 54, size: 16, busy: !_state.isOffline, onTap: _state.isOffline ? () => _state.reconnect(deepScan: true, userInitiated: true) : null),
          ),
          const Gap(8),
          Expanded(child: Pill(tr('Choose PC'), height: 54, size: 16, onTap: _openPc)),
        ]),
      ],
    );
  }

  Widget _message(String page, {required String title, required String text, List<Widget> children = const []}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageTop(tr(page), trailing: topActions(_state)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight, maxWidth: box.maxWidth), child: BigCard(title: title, text: text, children: children)),
              ),
            ),
          ),
        ),
      ]);
}
