import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/hypr_theme.dart';
import 'compat.dart' as compat;
import 'desktop_media.dart';
import 'device_key.dart';
import 'hypr_api_client.dart';
import 'native.dart';
import 'remote_terminal.dart';
import 'transfers.dart';

enum ConnectionStatus { connecting, connected, reconnecting, offline }

/// Outcome of a silent device re-authentication after a 401.
enum DeviceReauthResult {
  /// New device session issued.
  success,

  /// The desktop explicitly rejected this device (revoked, unknown, key invalid).
  rejected,

  /// Network/timeout/rate-limit/server error: keep the pairing and retry later.
  transient,
}

/// Shared state of the signed-in app: assistant, media, vault, connection health, and live poll.
class AppState extends ChangeNotifier {
  final HyprApiClient api;
  final VoidCallback onSessionLost;
  final void Function(String baseUrl, List<String> knownUrls)? onEndpointChanged;

  AppState(this.api, {required this.onSessionLost, this.onEndpointChanged}) {
    api.onVaultLocked = () => setVault(false);
    transfers
      ..onLocked = (() => setVault(false))
      ..onSent = (count) => notice(count == 1 ? tr('Sent to the PC') : tr('{n} files sent to the PC', {'n': count}));
  }

  /// Files on their way between phone and PC.
  late final transfers = Transfers(api);

  HyprAiState ai = const HyprAiState();
  String liveStatus = '';
  PendingCommandConfirmation? pendingConfirmation;
  bool sending = false;
  Future<DeviceReauthResult>? _reauthFlight;
  DateTime? _reauthRetryAfter;

  /// Pause between silent re-auth attempts after a transient failure (avoids hammering the desktop).
  @visibleForTesting
  static Duration reauthRetryDelay = const Duration(seconds: 5);
  Map<String, dynamic> media = const {};
  DateTime mediaAt = DateTime.now();
  Uint8List? mediaArt;
  String _artKey = '';
  String activeWindowClass = '';
  String activeWindowTitle = '';

  /// Workspace of the focused window; 0 while unknown.
  int activeWorkspace = 0;
  List<Map<String, dynamic>> macros = const [];
  double pointerSpeed = 1.8;
  static const minPointerSpeed = 0.5, maxPointerSpeed = 3.5;

  /// Whether text typed on the phone is sent off with Enter on the PC.
  bool sendEnter = true;
  bool autoClipboardSync = true;
  bool autoClipboardMediaSync = false;
  int _lastRemoteClipSeq = -1;

  /// Another number whenever something else is on the PC clipboard.
  int get clipboardSeq => _lastRemoteClipSeq;
  String _lastSyncedClip = '';
  bool vaultOpen = false;
  ConnectionStatus _connection = ConnectionStatus.connecting;
  String connectionDetail = '';

  /// [connectionDetail] when something else answers at the PC's address.
  static String get otherDevice => tr('Another device responded');

  /// True from the moment the PC is known to be away until it answers again. Unlike
  /// [connection] it does not flicker between two search attempts.
  bool unreachable = false;

  ConnectionStatus get connection => _connection;
  set connection(ConnectionStatus value) {
    _connection = value;
    if (value == ConnectionStatus.connected) unreachable = false;
    if (value == ConnectionStatus.offline) unreachable = true;
  }

  /// Set when this app and the paired desktop do not fit together (see compat.dart).
  compat.CompatProblem compatProblem = compat.CompatProblem.none;
  int _consecutiveFailures = 0;
  bool _reconnecting = false;
  DateTime? _lastFastScan;
  DateTime? _lastDeepScan;
  final _messages = StreamController<String>.broadcast();
  final _savedFiles = StreamController<SavedFile>.broadcast();
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  Timer? _timer;
  bool _background = false;
  bool _pushWaits = false;
  int _skipped = 0;
  Duration _deepScanPause = _deepScanStart;
  static const _deepScanStart = Duration(seconds: 25);
  bool _polling = false;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Short user-facing notices (desktop pushes etc.).
  Stream<String> get messages => _messages.stream;

  /// Desktop-pushed files saved to Downloads; user chooses explicitly whether to open.
  Stream<SavedFile> get savedFiles => _savedFiles.stream;

  bool get busy => sending || ai.busy;
  bool get isOnline => connection == ConnectionStatus.connected;
  bool get isOffline => connection == ConnectionStatus.offline;
  bool get isReconnecting => connection == ConnectionStatus.reconnecting || connection == ConnectionStatus.connecting;
  String get currentHostIp => Uri.tryParse(api.baseUrl)?.host ?? api.baseUrl;

  void start() {
    connection = ConnectionStatus.connecting;
    connectionDetail = tr('Connecting…');
    Native.secureGet('pointer_speed').then((v) {
      final speed = double.tryParse(v ?? '');
      if (speed != null) setPointerSpeed(speed);
    });
    Native.secureGet('send_enter').then((v) {
      sendEnter = v != '0';
      notifyListeners();
    });
    Native.secureGet('auto_clip_sync').then((v) {
      if (v != null) {
        autoClipboardSync = v != '0';
        notifyListeners();
      }
      Native.setAutoClipboardSync(autoClipboardSync);
    });
    Native.secureGet('auto_clip_media_sync').then((v) {
      autoClipboardMediaSync = v == '1';
      Native.setAutoClipboardMediaSync(autoClipboardMediaSync);
      notifyListeners();
    });
    checkCompat();
    refresh();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: _background ? 10 : 2), (_) => _tick());
  }

  /// Every 2 s while somebody looks at the app. In the background it only asks if the background
  /// service does not listen, or if something is known to wait, and rarely while the PC is away.
  Future<void> _tick() async {
    if (_background && !_pushWaits) {
      if (_consecutiveFailures > 3 && ++_skipped % 6 != 0) return;
      if (!await DesktopMediaNotification.appHasToAsk()) return;
    }
    await poll();
  }

  /// The background service heard that the PC has something for this phone.
  Future<void> onPushWaiting() async {
    _pushWaits = true;
    await poll();
  }

  void onAppPaused() {
    if (_background) return;
    _background = true;
    _startTimer();
  }

  /// Asks the PC for its version without a login. With a changed protocol the login itself fails, and
  /// that must not look like a removed pairing. True if app and PC do not fit together.
  Future<bool> checkCompat() async {
    final found = await api.compatProblem();
    if (found != null) _setCompat(found);
    return compatProblem.exists;
  }

  void _setCompat(compat.CompatProblem problem) {
    if (problem.text == compatProblem.text) return;
    compatProblem = problem;
    notifyListeners();
  }

  /// While the slider moves only the speed changes; [save] keeps it for the next start.
  void setPointerSpeed(double speed, {bool save = false}) {
    pointerSpeed = speed.clamp(minPointerSpeed, maxPointerSpeed);
    notifyListeners();
    if (save) Native.secureSet('pointer_speed', pointerSpeed.toStringAsFixed(2));
  }

  void setSendEnter(bool enabled) {
    sendEnter = enabled;
    notifyListeners();
    Native.secureSet('send_enter', enabled ? '1' : '0');
  }

  Future<void> setAutoClipboardSync(bool enabled) async {
    autoClipboardSync = enabled;
    notifyListeners();
    await Native.secureSet('auto_clip_sync', enabled ? '1' : '0');
    await Native.setAutoClipboardSync(enabled);
  }

  Future<void> setAutoClipboardMediaSync(bool enabled) async {
    autoClipboardMediaSync = enabled;
    notifyListeners();
    await Native.secureSet('auto_clip_media_sync', enabled ? '1' : '0');
    await Native.setAutoClipboardMediaSync(enabled);
  }

  /// Called by MainActivity whenever the phone clipboard changes while HyprLink has focus.
  Future<void> onPhoneClipboardChanged(String text) async {
    final trimmed = text.trim();
    if (!autoClipboardSync || moduleVaultLocked('clipboard') || !moduleEnabled('clipboard') || trimmed.isEmpty || text == _lastSyncedClip || !isOnline) return;
    _lastSyncedClip = text;
    try {
      await api.sendClipboard(text, notify: false);
    } catch (_) {}
  }

  /// Called by MainActivity when the user copied an image or file on the phone.
  Future<void> onPhoneClipboardMedia(Map<dynamic, dynamic> item) async {
    if (!autoClipboardMediaSync || moduleVaultLocked('clipboard') || !moduleEnabled('clipboard') || !isOnline) return;
    final bytes = item['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) return;
    final sig = (item['sig'] ?? '').toString();
    if (sig.isNotEmpty && sig == _lastSyncedClip) return;
    if (sig.isNotEmpty) _lastSyncedClip = sig;
    final name = (item['filename'] ?? 'clipboard.png').toString();
    final mime = (item['mime'] ?? 'application/octet-stream').toString();
    try {
      await api.sendClipboardMedia(name, mime, bytes, notify: false);
    } catch (_) {}
  }

  void rememberSyncedClip(String text) {
    if (text.isNotEmpty) _lastSyncedClip = text;
  }

  /// Called when the app returns from the background (e.g., right after switching Wi-Fi networks).
  /// Never force-closes in-flight requests (like an active biometric vault unlock).
  Future<void> onAppResumed() async {
    _background = false;
    _deepScanPause = _deepScanStart;
    _lastDeepScan = null;
    if (_timer != null) _startTimer();
    api.resetHttpClient(force: false);
    await refresh();
  }

  void _markConnected() {
    final wasOffline = connection != ConnectionStatus.connected;
    _consecutiveFailures = 0;
    connection = ConnectionStatus.connected;
    connectionDetail = currentHostIp;
    if (wasOffline) notifyListeners();
  }

  void _handleNetworkFailure({bool immediateReconnect = false}) {
    _consecutiveFailures++;
    if (_consecutiveFailures == 1 && connection == ConnectionStatus.connected && !immediateReconnect) {
      connection = ConnectionStatus.reconnecting;
      connectionDetail = tr('Checking the connection…');
      notifyListeners();
      return;
    }
    // After 2 failed polls (or on startup / resume), show disconnected state and roam across networks.
    if (media.isNotEmpty) {
      media = const {};
      mediaArt = null;
      _artKey = '';
    }
    if (sending) {
      sending = false;
      liveStatus = '';
    }
    if (!_reconnecting) {
      final now = clock();
      // Looking at every address of the network costs battery and rarely helps, so it gets rarer. In
      // the background nobody is waiting for it.
      final canDeep = !_background && (_lastDeepScan == null || now.difference(_lastDeepScan!) >= _deepScanPause);
      final canFast = _lastFastScan == null || now.difference(_lastFastScan!) >= const Duration(seconds: 6);
      if (canDeep && _lastDeepScan != null) _deepScanPause = _longer(_deepScanPause);
      if (canDeep || ((immediateReconnect || canFast) && (!_background || _pushWaits))) {
        unawaited(reconnect(deepScan: !_background && (immediateReconnect || canDeep)));
      } else if (connection != ConnectionStatus.offline) {
        connection = ConnectionStatus.offline;
        connectionDetail = tr('Unreachable');
        notifyListeners();
      }
    } else {
      notifyListeners();
    }
  }

  static Duration _longer(Duration pause) => pause * 2 < const Duration(minutes: 5) ? pause * 2 : const Duration(minutes: 5);

  /// Actively searches for our pinned desktop on remembered IPs, UDP broadcast, and LAN subnet.
  Future<bool> reconnect({bool deepScan = true, bool userInitiated = false}) async {
    if (_reconnecting) return false;
    _reconnecting = true;
    connection = ConnectionStatus.reconnecting;
    connectionDetail = deepScan ? tr('Searching the network…') : tr('Trying known addresses…');
    notifyListeners();
    try {
      _lastFastScan = clock();
      if (deepScan) _lastDeepScan = _lastFastScan;
      final prevUrl = api.baseUrl;
      final host = await api.findPinnedDesktop(deepScan: deepScan);
      if (host != null) {
        _consecutiveFailures = 0;
        _deepScanPause = _deepScanStart;
        connection = ConnectionStatus.connected;
        connectionDetail = host.ip;
        onEndpointChanged?.call(api.baseUrl, api.session.allKnownUrls);
        if (host.baseUrl != prevUrl) {
          notice(tr('PC found at {address}', {'address': host.ip}));
        } else if (userInitiated) {
          notice(tr('Reconnected to the PC'));
        }
        notifyListeners();
        unawaited(refresh());
        return true;
      }
      connection = ConnectionStatus.offline;
      connectionDetail = tr('Unreachable');
      notifyListeners();
      return false;
    } finally {
      _reconnecting = false;
    }
  }

  /// Manually switches to a new desktop IP/URL without signing out.
  Future<String?> switchEndpoint(String rawUrl) async {
    connection = ConnectionStatus.reconnecting;
    connectionDetail = tr('Connecting…');
    notifyListeners();
    final res = await api.switchEndpoint(rawUrl);
    if (res['ok'] == true) {
      _consecutiveFailures = 0;
      connection = ConnectionStatus.connected;
      connectionDetail = currentHostIp;
      onEndpointChanged?.call(api.baseUrl, api.session.allKnownUrls);
      notifyListeners();
      await refresh();
      notice(tr('Connected to {address}', {'address': currentHostIp}));
      return null;
    }
    connection = ConnectionStatus.offline;
    connectionDetail = tr('Unreachable');
    notifyListeners();
    return (res['error'] ?? tr("Couldn't connect.")).toString();
  }

  @override
  void dispose() {
    _disposed = true;
    terminal.dispose();
    transfers.dispose();
    _timer?.cancel();
    _messages.close();
    _savedFiles.close();
    super.dispose();
  }

  void notice(String text) => _messages.add(text);

  /// Takes over the assistant's new state. A refusal keeps the old one and says why.
  void _applyAi(Map<String, dynamic> res) {
    if (res['ok'] == false) {
      _check(res);
      notice(HyprApiClient.isLocked(res) ? tr('Locked. Unlock to continue.') : (res['error'] ?? tr('Something went wrong')).toString());
      return;
    }
    ai = HyprAiState.fromJson(res);
    notifyListeners();
  }

  /// The desktop hides chats, memory and the screen until the vault is open; [ai] is empty until then.
  bool aiLocked = true;

  /// Controlled by the desktop (`capabilities.ai`). When false, the Assistant tab is hidden.
  bool aiEnabled = false;

  /// Controlled by the desktop (`capabilities.strict_vault`). When true, ALL features require Vault unlock.
  bool strictVault = false;

  /// True when the desktop reports an installed theme toggle script (`capabilities.has_theme_toggle`).
  bool hasThemeToggle = false;

  /// Controlled by desktop Settings (`capabilities.allow_local_only_notifications`, default false).
  bool allowLocalOnlyNotifications = false;
  bool _allowLocalOnlySynced = false;

  /// Granular per-module Vault policy controlled from hyprlink-desktop Settings.
  Map<String, bool> vaultModules = const {};

  /// True once the desktop has sent its capabilities (module and Vault policy) at least once.
  bool _capabilitiesLoaded = false;

  /// True when the desktop enforces Strict Vault and the Vault is currently locked.
  bool get strictLocked => strictVault && !vaultOpen;

  /// True when a specific module requires Vault authentication under the desktop's active policy.
  bool moduleRequiresVault(String id) => strictVault || (vaultModules[id] == true);

  /// True when a module is enabled AND currently blocked until the Vault is unlocked.
  bool moduleVaultLocked(String id) => moduleEnabled(id) && moduleRequiresVault(id) && !vaultOpen;

  /// Per-module visibility & permissions controlled from hyprlink-desktop Settings.
  Map<String, bool> modules = const {};

  bool moduleEnabled(String id) {
    if (id == 'ai') return aiEnabled;
    return modules[id] ?? true;
  }

  bool get showControlTab =>
      moduleEnabled('trackpad') ||
      moduleEnabled('keyboard') ||
      moduleEnabled('macropad') ||
      moduleEnabled('workspaces') ||
      moduleEnabled('media');

  bool get showFilesTab => moduleEnabled('clipboard') || moduleEnabled('files');

  bool get showPcTab =>
      moduleEnabled('terminal') ||
      moduleEnabled('quick_actions') ||
      moduleEnabled('scrcpy') ||
      moduleEnabled('notifications') ||
      moduleEnabled('screen') ||
      moduleEnabled('windows');

  void _applyCapabilities(Map<String, dynamic> res) {
    if (_disposed) return;
    if (res['capabilities'] is Map) {
      _capabilitiesLoaded = true;
      final caps = Map<String, dynamic>.from(res['capabilities'] as Map);
      transfers.pcTakesStreams = caps['file_stream'] == true;
      if (caps['ai'] is bool) aiEnabled = caps['ai'] == true;
      if (caps['strict_vault'] is bool) strictVault = caps['strict_vault'] == true;
      if (caps['has_theme_toggle'] is bool) hasThemeToggle = caps['has_theme_toggle'] == true;
      if (caps['allow_local_only_notifications'] is bool) {
        final allowLocal = caps['allow_local_only_notifications'] == true;
        if (!_allowLocalOnlySynced || allowLocal != allowLocalOnlyNotifications) {
          _allowLocalOnlySynced = true;
          allowLocalOnlyNotifications = allowLocal;
          unawaited(Native.setAllowLocalOnlyNotifications(allowLocal));
        }
      }
      if (caps['modules'] is Map) {
        final raw = Map<String, dynamic>.from(caps['modules'] as Map);
        modules = raw.map((k, v) => MapEntry(k, v == true));
        if (modules.containsKey('ai')) aiEnabled = modules['ai'] == true;
      }
      final rawVault = caps['effective_vault_modules'] ?? caps['vault_modules'];
      if (rawVault is Map) {
        vaultModules = Map<String, dynamic>.from(rawVault).map((k, v) => MapEntry(k, v == true));
      }
    } else if (res['ai_disabled'] == true) {
      aiEnabled = false;
    }
  }

  /// Exposed for unit testing capability parsing.
  @visibleForTesting
  void applyCapabilitiesForTest(Map<String, dynamic> res) => _applyCapabilities(res);

  /// The desktop shell (PTY); shared by the PC tab and the fullscreen terminal.
  late final RemoteTerminal terminal = RemoteTerminal(api, onVaultLost: () => setVault(false));
  double terminalFontSize = 13;

  void setVault(bool open, {bool triggerRefresh = true}) {
    if (_disposed) return; // a late answer of a PC that is no longer in use
    final effectiveOpen = open && api.shellToken.isNotEmpty;
    if (!effectiveOpen) {
      api.shellToken = '';
      // Drop Vault-protected assistant data from RAM right away instead of waiting for refresh().
      ai = const HyprAiState();
      aiLocked = true;
      pendingConfirmation = null;
      terminal.disconnect(clearScreen: true);
      unawaited(Native.stopDesktopAudio());
      unawaited(Native.clearCaches());
    }
    unawaited(Native.setVaultSecure(effectiveOpen));
    unawaited(DesktopMediaNotification.syncVaultToken(effectiveOpen ? api.shellToken : ''));
    final changed = vaultOpen != effectiveOpen;
    vaultOpen = effectiveOpen;
    notifyListeners();
    if (changed && triggerRefresh) refresh(); // load (or drop) the assistant's chats
  }

  /// Closes the Vault on the PC and forgets everything it protected.
  Future<void> lockVault() async {
    try {
      await api.lockVault();
    } catch (_) {}
    setVault(false);
  }

  /// Unlocks the desktop Vault with the biometric Vault Key (fingerprint or screen lock prompt).
  ///
  /// Returns null on success, an empty string when there is nothing to show (prompt cancelled,
  /// pairing gone and the session already handed to [onSessionLost]), otherwise an error message.
  Future<String?> unlockVaultWithBiometrics() async {
    try {
      final deviceId = await DeviceKey.deviceId(api.session.slot);
      if (deviceId.isEmpty) return tr('Pair this phone with the QR code first.');
      final challenge = await api.vaultChallenge(deviceId);
      if (challenge['device_unknown'] == true) {
        await DeviceKey.clear(api.session.slot);
        onSessionLost();
        return '';
      }
      if (challenge['ok'] != true) return (challenge['error'] ?? tr("The PC isn't responding")).toString();
      final signature = await DeviceKey.signVault(challenge, api.session);
      if (signature == null) return ''; // user cancelled the prompt
      final res = await api.unlockVault(deviceId, challenge, signature);
      if (res['ok'] == true) {
        setVault(true);
        return null;
      }
      if (res['device_unknown'] == true) {
        await DeviceKey.clear(api.session.slot);
        onSessionLost();
        return '';
      }
      return (res['error'] ?? tr("Couldn't unlock")).toString();
    } on DeviceKeyException catch (e) {
      return e.message;
    } catch (e) {
      return tr("Couldn't unlock. The PC isn't responding.");
    }
  }

  /// Whether sending a share to the desktop (the `files` module) needs a Vault unlock first.
  ///
  /// A share often cold-starts the app (it was swiped away, so the Vault token is gone), before
  /// the first poll has loaded the desktop's Vault policy; in that case ask the desktop directly.
  /// The desktop rejects a locked upload before reading its body, so guessing wrong would only
  /// surface as a broken connection instead of a Vault prompt.
  Future<bool> shareNeedsVault() async {
    if (vaultOpen) return false;
    if (!_capabilitiesLoaded) await _syncVaultStateFromBootstrap();
    return !vaultOpen && moduleRequiresVault('files');
  }

  Future<DeviceReauthResult> _trySilentDeviceReauth() {
    final existing = _reauthFlight;
    if (existing != null) return existing;
    final flight = _performSilentDeviceReauth();
    _reauthFlight = flight;
    flight.whenComplete(() {
      if (identical(_reauthFlight, flight)) _reauthFlight = null;
    });
    return flight;
  }

  /// Maps a failed challenge/verify response to "the desktop rejected this device" vs. a
  /// transient condition (rate limit, server error, connectivity) that must not wipe keys.
  @visibleForTesting
  static DeviceReauthResult classifyReauthFailure(Map<String, dynamic> res) {
    if (res['device_unknown'] == true) return DeviceReauthResult.rejected;
    // 401 from /auth/challenge or /auth/device is an explicit server-side reject
    // (unknown device or a signature the desktop no longer accepts).
    if (res['_status'] == 401) return DeviceReauthResult.rejected;
    return DeviceReauthResult.transient;
  }

  Future<DeviceReauthResult> _performSilentDeviceReauth() async {
    try {
      final devId = await DeviceKey.deviceId(api.session.slot);
      if (devId.isEmpty) return DeviceReauthResult.rejected; // nothing left to re-authenticate with
      final ch = await api.authDeviceChallenge(devId);
      if (ch['ok'] != true) return classifyReauthFailure(ch);
      final sig = await DeviceKey.signDevice(ch, api.session);
      if (sig.isEmpty) return DeviceReauthResult.transient;
      final res = await api.verifyDeviceChallenge(devId, ch, sig);
      if (res['ok'] == true && api.token.isNotEmpty) {
        onEndpointChanged?.call(api.baseUrl, api.session.allKnownUrls);
        return DeviceReauthResult.success;
      }
      if (res['ok'] == true) return DeviceReauthResult.transient;
      return classifyReauthFailure(res);
    } on DeviceKeyException catch (e) {
      // Keystore key invalidated / pairing removed: re-pairing is the only way back.
      return e.invalidated ? DeviceReauthResult.rejected : DeviceReauthResult.transient;
    } catch (_) {
      // Wi-Fi drop, timeout, TLS/socket errors: keep the pairing and retry later.
      return DeviceReauthResult.transient;
    }
  }

  /// Handles 401 centrally; returns false when the session is gone. The client reports a lock itself.
  bool _check(Map<String, dynamic> res) {
    if (res['_status'] == 401) {
      unawaited(_handle401());
      return false;
    }
    if (HyprApiClient.isLocked(res) && res['strict_vault'] == true) strictVault = true;
    return true;
  }

  Future<void> _handle401() async {
    final now = DateTime.now();
    final retryAfter = _reauthRetryAfter;
    if (retryAfter != null && now.isBefore(retryAfter)) return;
    switch (await _trySilentDeviceReauth()) {
      case DeviceReauthResult.success:
        _reauthRetryAfter = null;
        await refresh();
      case DeviceReauthResult.rejected:
        if (await checkCompat()) {
          // The update brings the login back, so the pairing stays.
          _reauthRetryAfter = DateTime.now().add(reauthRetryDelay);
          _handleNetworkFailure();
          return;
        }
        // Only an explicit desktop reject (revoked / unknown device) ends the pairing.
        await DeviceKey.clear(api.session.slot);
        onSessionLost();
      case DeviceReauthResult.transient:
        _reauthRetryAfter = DateTime.now().add(reauthRetryDelay);
        _handleNetworkFailure();
    }
  }

  /// Exposed for unit testing the 401 handling.
  @visibleForTesting
  Future<void> handle401ForTest() => _handle401();

  Future<void> _syncVaultStateFromBootstrap() async {
    try {
      final st = await api.shellState();
      if (!_check(st)) return;
      _markConnected();
      if (st['strict_vault'] is bool) strictVault = st['strict_vault'] == true;
      _applyCapabilities(st);
      setVault(st['unlocked'] == true && api.shellToken.isNotEmpty, triggerRefresh: false);
    } catch (_) {}
  }

  Future<void> refresh() async {
    try {
      final res = await api.request('GET', '/api/v1/status', timeout: const Duration(seconds: 6));
      if (!_check(res)) return;
      if (HyprApiClient.isLocked(res)) {
        await _syncVaultStateFromBootstrap();
        return;
      }
      _markConnected();
      if (res['lan_ips'] is List) {
        final ips = (res['lan_ips'] as List).map((e) => e.toString()).toList();
        final port = (res['port'] as num?)?.toInt() ?? HyprTheme.defaultPort;
        if (await api.learnServerIps(ips, port)) {
          onEndpointChanged?.call(api.baseUrl, api.session.allKnownUrls);
        }
      }
      _applyCapabilities(res);
      aiLocked = res['ai_locked'] == true;
      if (aiEnabled) ai = HyprAiState.fromJson(res);
      if (moduleEnabled('media') && res['media'] is Map) _setMedia(Map<String, dynamic>.from(res['media'] as Map));
      if (moduleEnabled('macropad') && !moduleVaultLocked('macropad')) unawaited(loadMacros());
      notifyListeners();
    } on CertificateMismatch {
      await _handleCertificateMismatch();
    } catch (_) {
      _handleNetworkFailure(immediateReconnect: connection == ConnectionStatus.connecting);
    }
  }

  Future<void> _handleCertificateMismatch() async {
    // A different device may own the old IP on another Wi-Fi: try finding our pinned desktop first.
    if (!await reconnect(deepScan: true)) {
      connection = ConnectionStatus.offline;
      connectionDetail = otherDevice;
      notifyListeners();
    }
  }

  Future<void> poll() async {
    if (_polling || _reconnecting) return; // A push that waits is fetched with the next tick.
    _polling = true;
    final fetching = _pushWaits;
    _pushWaits = false;
    try {
      final phone = await Native.phoneStatus();
      final res = await api.fetchLive({
        if ((phone['battery'] as int? ?? -1) >= 0) 'battery': '${phone['battery']}',
        if (phone['charging'] is bool) 'charging': phone['charging'] == true ? '1' : '0',
        if (phone['model'] != null) 'model': '${phone['model']}',
        if (phone['app_version'] is String && (phone['app_version'] as String).isNotEmpty)
          'app_version': phone['app_version'] as String,
        'file_stream': '1', // the PC may offer files of any size
      });
      if (!_check(res)) return;
      if (HyprApiClient.isLocked(res)) {
        await _syncVaultStateFromBootstrap();
        return;
      }
      _markConnected();
      if (res['media'] is Map) _setMedia(Map<String, dynamic>.from(res['media'] as Map));
      if (res['active_window'] is Map) {
        final aw = Map<String, dynamic>.from(res['active_window'] as Map);
        activeWindowClass = (aw['class'] ?? '').toString();
        activeWindowTitle = (aw['title'] ?? '').toString();
        // An empty workspace has no focused window: keep what we last knew.
        final ws = (aw['workspace'] as num?)?.toInt() ?? 0;
        if (ws > 0) activeWorkspace = ws;
      }
      if (res['clipboard'] is Map) _handleRemoteClipboard(Map<String, dynamic>.from(res['clipboard'] as Map));
      _applyCapabilities(res);
      _setCompat(compat.CompatProblem.of(res, appVersion: (phone['app_version'] ?? '').toString()));
      if (res['desktop_push'] is Map) await _handlePushes(Map<String, dynamic>.from(res['desktop_push'] as Map));
      await _handleLiveAiUpdate(res);
      notifyListeners();
    } on CertificateMismatch {
      await _handleCertificateMismatch();
    } catch (_) {
      _pushWaits = _pushWaits || fetching;
      _handleNetworkFailure();
    } finally {
      _polling = false;
    }
  }

  @visibleForTesting
  void handleRemoteClipboardForTest(Map<String, dynamic> cb) => _handleRemoteClipboard(cb);

  void _handleRemoteClipboard(Map<String, dynamic> cb) {
    final seq = (cb['seq'] as num?)?.toInt() ?? 0;
    final kind = (cb['kind'] ?? 'text').toString();
    final text = (cb['text'] ?? '').toString();
    final mediaId = (cb['media_id'] ?? '').toString();
    final filename = (cb['filename'] ?? 'clipboard.png').toString();
    final source = (cb['source'] ?? 'desktop').toString();
    if (_lastRemoteClipSeq < 0 || seq < _lastRemoteClipSeq) {
      // Baseline on first poll so startup never overwrites the phone's existing clipboard,
      // while ensuring the desktop's very first copy (seq == 1) is never dropped. After a restart
      // the desktop counts from the beginning again.
      _lastRemoteClipSeq = seq;
      return;
    }
    if (seq <= _lastRemoteClipSeq) return;
    _lastRemoteClipSeq = seq;
    if (source == 'phone') return;

    if (kind == 'text' && autoClipboardSync && text.isNotEmpty && text != _lastSyncedClip) {
      _lastSyncedClip = text;
      unawaited(Native.setClipboard(text));
    } else if ((kind == 'image' || kind == 'file') &&
        autoClipboardMediaSync &&
        mediaId.isNotEmpty &&
        'media:$mediaId' != _lastSyncedClip) {
      _lastSyncedClip = 'media:$mediaId';
      unawaited(_pullRemoteClipboardMedia(mediaId, filename));
    }
  }

  Future<void> _pullRemoteClipboardMedia(String mediaId, String filename) async {
    final bytes = await api.downloadClipboardMedia(mediaId);
    if (bytes != null && bytes.isNotEmpty) {
      await Native.setClipboardMedia(filename, bytes, mediaId: mediaId);
    }
  }

  Future<void> _handleLiveAiUpdate(Map<String, dynamic> res) async {
    final busyNow = res['busy'] == true;
    final live = res['live'];
    if (live is Map && (live['session_id'] ?? ai.sessionId) == ai.sessionId) {
      liveStatus = (live['live_status'] ?? '').toString();
      pendingConfirmation = PendingCommandConfirmation.fromJson(live['pending_confirmation']);
      if (live['history'] is List) {
        ai = ai.withHistory(jsonMaps(live['history']).map(ChatMessageItem.fromJson).toList(), busy: true);
      }
    } else if (!busyNow) {
      pendingConfirmation = null;
    }
    if (!busyNow && (sending || ai.busy)) {
      sending = false;
      liveStatus = '';
      pendingConfirmation = null;
      await refresh();
    }
  }

  Future<void> confirmAiCommand(bool approved) async {
    final pend = pendingConfirmation;
    if (pend == null) return;
    pendingConfirmation = null;
    notifyListeners();
    try {
      final res = await api.confirmAiCommand(pend.id, pend.sha256, approved: approved);
      if (res['ok'] == true) {
        notice(approved ? tr('Running on the PC') : tr('Command denied'));
      } else {
        notice((res['error'] ?? tr('Something went wrong')).toString());
      }
    } catch (e) {
      notice(tr("The PC isn't responding"));
    }
  }

  Future<void> _handlePushes(Map<String, dynamic> push) async {
    final clip = (push['pending_clipboard'] ?? '').toString();
    if (clip.isNotEmpty) {
      _lastSyncedClip = clip;
      await Native.setClipboard(clip);
      notice(tr('Copied from the PC'));
    }
    if (push['pending_ping'] != null) {
      HapticFeedback.heavyImpact();
      await Native.ring();
      notice(tr('Your PC is ringing this phone'));
    }
    if (push['pending_file'] is Map) {
      final file = Map<String, dynamic>.from(push['pending_file'] as Map);
      final transfer = transfers.receive((file['id'] ?? '').toString(), (file['name'] ?? 'file').toString(), size: (file['size'] as num?)?.toInt() ?? -1);
      // Never auto-launch pushed files (e.g. APKs): the user taps Open.
      unawaited(transfer?.finished.then((saved) {
        if (saved != null && !_disposed) _savedFiles.add(saved);
      }));
    }
    if (push['pending_reply'] is Map) {
      final r = Map<String, dynamic>.from(push['pending_reply'] as Map);
      final ok = await Native.replyNotification((r['key'] ?? '').toString(), (r['text'] ?? '').toString());
      if (ok) notice(tr('Your reply from the PC was sent'));
    }
    if (push['pending_notif_action'] is Map) {
      final a = Map<String, dynamic>.from(push['pending_notif_action'] as Map);
      final idx = (a['index'] as num?)?.toInt() ?? -1;
      if (idx >= 0) {
        await Native.triggerNotificationAction((a['key'] ?? '').toString(), idx);
      }
    }
    if (push['pending_dismiss'] is String) {
      await Native.dismissNotification(push['pending_dismiss'].toString());
    }
  }

  Future<void> send(String prompt) async {
    final text = prompt.trim();
    if (text.isEmpty || busy) return;
    sending = true;
    liveStatus = tr('Sending…');
    ai = ai.withHistory([...ai.history, ChatMessageItem(role: 'user', text: text)], busy: true);
    notifyListeners();
    try {
      final res = await api.sendChat(text, ai.sessionId);
      if (res['ok'] != true) {
        _check(res);
        sending = false;
        liveStatus = '';
        notice((res['error'] ?? tr("Couldn't send")).toString());
        await refresh();
      }
    } catch (e) {
      sending = false;
      liveStatus = '';
      notice(tr("Couldn't send. The PC isn't responding."));
      notifyListeners();
    }
  }

  Future<void> sessionAction(String action, {String? id, String? title}) async {
    try {
      _applyAi(await api.sessionAction(action, id: id, title: title));
    } catch (e) {
      notice(tr("The PC isn't responding"));
    }
  }

  Future<void> updateConfig(Map<String, dynamic> patch) async {
    try {
      _applyAi(await api.updateConfig(patch));
    } catch (e) {
      notice(tr("Couldn't save. The PC isn't responding."));
    }
  }

  Future<void> syncModels() async {
    try {
      _applyAi(await api.syncModels());
    } catch (e) {
      notice(tr("The PC isn't responding"));
    }
  }

  Future<void> goToWorkspace(int number) async {
    activeWorkspace = number;
    notifyListeners();
    try {
      await api.desktopAction('workspace_$number');
    } catch (_) {
      notice(tr("The PC isn't responding"));
    }
  }

  Future<void> loadMacros() async {
    try {
      macros = await api.fetchMacros();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> saveMacro(Map<String, dynamic> macro) async {
    try {
      macros = await api.saveMacro(macro);
      notifyListeners();
    } catch (e) {
      notice(tr("Couldn't save. The PC isn't responding."));
    }
  }

  Future<void> deleteMacro(String id) async {
    try {
      macros = await api.deleteMacro(id);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> controlMedia({int? volume, String? action, double? position}) async {
    HapticFeedback.selectionClick();
    try {
      final res = await api.controlMedia(volume: volume, action: action, position: position);
      if (res['ok'] == true) {
        _setMedia(res);
        notifyListeners();
      }
    } catch (_) {}
  }

  bool get hasMedia => (media['title'] ?? '').toString().isNotEmpty;

  /// Playback position, advanced locally between polls while playing.
  double get mediaPosition {
    final pos = (media['position_sec'] as num?)?.toDouble() ?? 0;
    final len = (media['length_sec'] as num?)?.toDouble() ?? 0;
    if (media['playing'] != true) return pos;
    final now = pos + DateTime.now().difference(mediaAt).inMilliseconds / 1000;
    return len > 0 ? now.clamp(0, len) : now;
  }

  void _setMedia(Map<String, dynamic> m) {
    media = m;
    mediaAt = DateTime.now();
    final key = '${m['art_url'] ?? ''}|${m['title'] ?? ''}';
    if (key == _artKey) return;
    _artKey = key;
    if ((m['art_url'] ?? '').toString().isEmpty) {
      mediaArt = null;
      return;
    }
    api.mediaArt(key.hashCode.toRadixString(16)).then((bytes) {
      if (_artKey != key) return;
      mediaArt = bytes;
      notifyListeners();
    });
  }

  static String providerLabel(String id) => id == 'custom' ? tr('Custom server') : HyprTheme.providerLabels[id] ?? id;
}
