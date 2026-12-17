import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/desktop_media.dart';
import '../services/device_key.dart';
import '../services/hypr_api_client.dart';
import '../services/native.dart';
import '../theme/hypr_theme.dart';
import '../widgets/about_sheet.dart';
import '../widgets/connection_sheet.dart';
import '../widgets/media_player.dart';
import '../widgets/share_sheet.dart';
import '../widgets/ui.dart';
import 'tabs/assistant_tab.dart';
import 'tabs/control_tab.dart';
import 'tabs/files_tab.dart';
import 'tabs/pc_tab.dart';

class HomeScreen extends StatefulWidget {
  final HyprApiClient api;
  final VoidCallback onLogout;

  const HomeScreen({super.key, required this.api, required this.onLogout});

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
  StreamSubscription<SavedFileNotice>? _savedFiles;
  int _tab = 0;
  bool _wasBackgrounded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state.start();
    _messages = _state.messages.listen((m) {
      if (mounted) toast(context, m);
    });
    _savedFiles = _state.savedFiles.listen((f) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text('Saved: ${f.savedPath ?? f.name}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => Native.openFileOnPhone(f.name, f.bytes),
          ),
        ));
    });
    _syncMediaService(widget.api.baseUrl, widget.api.session.allKnownUrls);
    Native.files.setMethodCallHandler((call) async {
      if (call.method == 'onSharedIntent' && call.arguments is Map && mounted) {
        ShareToDesktopSheet.showFromPayload(context, widget.api, Map<dynamic, dynamic>.from(call.arguments as Map));
      } else if (call.method == 'onPhoneClipboardChanged' && call.arguments is String) {
        _state.onPhoneClipboardChanged(call.arguments as String);
      } else if (call.method == 'onPhoneClipboardMedia' && call.arguments is Map) {
        _state.onPhoneClipboardMedia(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    Native.files.invokeMethod<dynamic>('consumeSharedIntent').then((initial) {
      if (initial is Map) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ShareToDesktopSheet.showFromPayload(context, widget.api, initial);
        });
      }
    });
    DesktopMediaNotification.listenForOpen(_openPlayer).then((coldStart) {
      if (coldStart) WidgetsBinding.instance.addPostFrameCallback((_) => _openPlayer());
    });
  }

  void _syncMediaService(String baseUrl, List<String> knownUrls) {
    DesktopMediaNotification.start(
      baseUrl: baseUrl,
      token: widget.api.token,
      pin: widget.api.session.certPin,
      host: widget.api.hostname,
      knownUrls: knownUrls,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      _state.onAppResumed();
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

  Future<void> _sessionLost() async {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _state.terminal.disconnect(clearScreen: true);
    await Native.stopDesktopAudio();
    await Native.clearSecureWindow();
    await DesktopMediaNotification.syncVaultToken('');
    await DesktopMediaNotification.stop(forgetToken: true);
    await Native.clearCaches();
    await DeviceKey.clear();
    await widget.api.logout(skipRemote: true);
    if (mounted) widget.onLogout();
  }

  Future<void> _logout({bool everywhere = false}) async {
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    _state.terminal.disconnect(clearScreen: true);
    await Native.stopDesktopAudio();
    await Native.clearSecureWindow();
    await DesktopMediaNotification.syncVaultToken('');
    await DesktopMediaNotification.stop(forgetToken: true);
    await Native.clearCaches();
    await widget.api.logout(everywhere: everywhere);
    await DeviceKey.clear();
    if (mounted) widget.onLogout();
  }

  void _runInShell(String command) {
    if (!_state.showPcTab || !_state.moduleEnabled('terminal')) {
      toast(context, 'Terminal module is disabled on desktop');
      return;
    }
    var pcIdx = 0;
    if (_state.showControlTab) pcIdx++;
    if (_state.showFilesTab) pcIdx++;
    setState(() => _tab = pcIdx);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pcTab.currentState?.run(command));
  }

  Widget _buildCompatBanner() {
    final msg = _state.compatWarning;
    if (msg.isEmpty || !_state.isOnline) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: HyprTheme.warning.withValues(alpha: 0.13),
        border: Border(bottom: BorderSide(color: HyprTheme.warning.withValues(alpha: 0.35))),
      ),
      child: Row(children: [
        Icon(Icons.system_update_rounded, size: 18, color: HyprTheme.warning),
        const SizedBox(width: 10),
        Expanded(
          child: Text(msg, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: HyprTheme.textPrimary)),
        ),
      ]),
    );
  }

  Widget _buildConnectionBanner() {
    if (_state.isOnline || _state.connection == ConnectionStatus.connecting) {
      return const SizedBox.shrink();
    }
    final searching = _state.connection == ConnectionStatus.reconnecting;
    final tint = searching ? HyprTheme.warning : HyprTheme.danger;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        border: Border(bottom: BorderSide(color: tint.withValues(alpha: 0.35))),
      ),
      child: Row(children: [
        if (searching)
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: tint))
        else
          Icon(Icons.wifi_off_rounded, size: 18, color: tint),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            searching
                ? (_state.connectionDetail.isNotEmpty ? _state.connectionDetail : 'Searching for desktop on network…')
                : '${widget.api.hostname.isEmpty ? 'Desktop' : widget.api.hostname} unreachable — different Wi-Fi?',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: HyprTheme.textPrimary),
          ),
        ),
        if (!searching)
          TextButton(
            onPressed: () => _state.reconnect(deepScan: true, userInitiated: true),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: const Text('Scan', style: TextStyle(fontSize: 12)),
          ),
        TextButton(
          onPressed: () => ConnectionSheet.show(context, _state),
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: const Text('Network', style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final showControl = _state.showControlTab;
        final showFiles = _state.showFilesTab;
        final showPc = _state.showPcTab;
        final showAi = _state.aiEnabled;
        final tabs = <Widget>[
          if (showControl) ControlTab(state: _state),
          if (showFiles) FilesTab(state: _state),
          if (showPc) PcTab(key: _pcTab, state: _state),
          if (showAi) AssistantTab(state: _state, onRunInShell: _runInShell),
        ];
        final navItems = <(IconData, IconData, String)>[
          if (showControl) (Icons.touch_app_outlined, Icons.touch_app_rounded, 'Control'),
          if (showFiles) (Icons.folder_outlined, Icons.folder_rounded, 'Files'),
          if (showPc) (Icons.terminal_outlined, Icons.terminal_rounded, 'PC'),
          if (showAi) (Icons.auto_awesome_outlined, Icons.auto_awesome_rounded, 'Assistant'),
        ];
        final activeTab = tabs.isEmpty ? 0 : _tab.clamp(0, tabs.length - 1);
        final dotColor = _state.isOnline
            ? HyprTheme.success
            : (_state.isReconnecting ? HyprTheme.warning : HyprTheme.danger);
        final statusLabel = _state.isOnline
            ? 'Connected · ${_state.currentHostIp}'
            : (_state.isReconnecting
                ? (_state.connectionDetail.isNotEmpty ? _state.connectionDetail : 'Connecting…')
                : 'Disconnected · Tap');

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Scaffold(
            appBar: AppBar(
              backgroundColor: HyprTheme.bgBase,
              surfaceTintColor: Colors.transparent,
              titleSpacing: 16,
              title: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => ConnectionSheet.show(context, _state),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconBadge(Icons.laptop_chromebook_rounded, size: 36),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(widget.api.hostname.isEmpty ? 'HyprLink' : widget.api.hostname,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 7, height: 7, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              statusLabel,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                color: _state.isOffline ? HyprTheme.danger : HyprTheme.textMuted,
                              ),
                            ),
                          ),
                        ]),
                      ]),
                    ),
                  ]),
                ),
              ),
              actions: [
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: HyprTheme.textSecondary),
                  onSelected: (v) {
                    if (v == 'refresh') _state.refresh();
                    if (v == 'network') ConnectionSheet.show(context, _state);
                    if (v == 'player') _openPlayer();
                    if (v == 'about') AboutSheet.show(context, api: widget.api);
                    if (v == 'logout') _logout();
                    if (v == 'logout_all') _logout(everywhere: true);
                  },
                  itemBuilder: (_) => [
                    _menuItem('refresh', Icons.refresh_rounded, 'Refresh'),
                    _menuItem('network', Icons.wifi_find_rounded, 'Network & Address'),
                    _menuItem('player', Icons.music_note_rounded, 'Media Player'),
                    _menuItem('about', Icons.info_outline_rounded, 'About HyprLink'),
                    const PopupMenuDivider(),
                    _menuItem('logout', Icons.logout_rounded, 'Sign out'),
                    _menuItem('logout_all', Icons.devices_other_rounded, 'Sign out all sessions', danger: true),
                  ],
                ),
                const SizedBox(width: 4),
              ],
            ),
            body: Column(children: [
              _buildConnectionBanner(),
              _buildCompatBanner(),
              Expanded(
                child: tabs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            IconBadge(Icons.tune_rounded, size: 52),
                            const SizedBox(height: 14),
                            Text('All modules disabled',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: HyprTheme.textPrimary)),
                            const SizedBox(height: 6),
                            Text(
                              'Enable modules in hyprlink-desktop Settings to show controls here.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: HyprTheme.textMuted),
                            ),
                          ]),
                        ),
                      )
                    : IndexedStack(index: activeTab, children: tabs),
              ),
            ]),
            bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_state.moduleEnabled('media')) NowPlayingBar(state: _state),
              if (navItems.length > 1)
                HyprNavBar(
                  selected: activeTab,
                  onSelected: (i) => setState(() => _tab = i),
                  items: navItems,
                ),
            ]),
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
        value: value,
        child: Row(children: [
          Icon(icon, size: 20, color: danger ? HyprTheme.danger : HyprTheme.textSecondary),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(color: danger ? HyprTheme.danger : HyprTheme.textPrimary)),
        ]),
      );
}
