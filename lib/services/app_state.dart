import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/hypr_theme.dart';
import 'hypr_api_client.dart';
import 'native.dart';
import 'remote_terminal.dart';

/// Shared state of the signed-in app: assistant, media, vault and the 2 s live poll.
class AppState extends ChangeNotifier {
  final HyprApiClient api;
  final VoidCallback onSessionLost;

  AppState(this.api, {required this.onSessionLost});

  HyprAiState ai = const HyprAiState();
  String liveStatus = '';
  bool sending = false;
  Map<String, dynamic> media = const {};
  DateTime mediaAt = DateTime.now();
  Uint8List? mediaArt;
  String _artKey = '';
  bool vaultOpen = false;
  final _messages = StreamController<String>.broadcast();
  Timer? _timer;
  bool _polling = false;

  /// Short user-facing notices (desktop pushes etc.).
  Stream<String> get messages => _messages.stream;

  bool get busy => sending || ai.busy;

  void start() {
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
  }

  @override
  void dispose() {
    terminal.dispose();
    _timer?.cancel();
    _messages.close();
    super.dispose();
  }

  void notice(String text) => _messages.add(text);

  void setAi(HyprAiState state) {
    ai = state;
    notifyListeners();
  }

  /// The desktop hides chats, memory and the screen until the vault is open.
  bool aiLocked = true;

  /// The desktop shell (PTY); shared by the PC tab and the fullscreen terminal.
  late final RemoteTerminal terminal = RemoteTerminal(api, onVaultLost: () => setVault(false));
  double terminalFontSize = 10;

  void setVault(bool open) {
    if (!open) {
      api.shellToken = '';
      terminal.disconnect();
    }
    final changed = vaultOpen != open;
    vaultOpen = open;
    notifyListeners();
    if (changed) refresh(); // load (or drop) the assistant's chats
  }

  /// Handles 401 / changed certificate centrally; returns false when the session is gone.
  bool _check(Map<String, dynamic> res) {
    if (res['_status'] == 401) {
      onSessionLost();
      return false;
    }
    if (res['_status'] == 403 && res['requires_2fa'] == true && vaultOpen) setVault(false);
    return true;
  }

  Future<void> refresh() async {
    try {
      final res = await api.request('GET', '/api/v1/status');
      if (!_check(res)) return;
      aiLocked = res['ai_locked'] == true;
      ai = HyprAiState.fromJson(res);
      if (res['media'] is Map) _setMedia(Map<String, dynamic>.from(res['media'] as Map));
      notifyListeners();
    } on CertificateMismatch {
      onSessionLost();
    } catch (_) {}
  }

  Future<void> poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final phone = await Native.phoneStatus();
      final res = await api.fetchLive({
        if ((phone['battery'] as int? ?? -1) >= 0) 'battery': '${phone['battery']}',
        if (phone['charging'] is bool) 'charging': phone['charging'] == true ? '1' : '0',
        if (phone['model'] != null) 'model': '${phone['model']}',
      });
      if (!_check(res)) return;
      if (res['media'] is Map) _setMedia(Map<String, dynamic>.from(res['media'] as Map));
      if (res['desktop_push'] is Map) await _handlePushes(Map<String, dynamic>.from(res['desktop_push'] as Map));

      final busyNow = res['busy'] == true;
      final live = res['live'];
      if (live is Map && (live['session_id'] ?? ai.sessionId) == ai.sessionId) {
        liveStatus = (live['live_status'] ?? '').toString();
        if (live['history'] is List) {
          ai = ai.withHistory(
            (live['history'] as List).whereType<Map>().map((m) => ChatMessageItem.fromJson(Map<String, dynamic>.from(m))).toList(),
            busy: true,
          );
        }
      }
      if (!busyNow && (sending || ai.busy)) {
        sending = false;
        liveStatus = '';
        await refresh();
      }
      notifyListeners();
    } on CertificateMismatch {
      onSessionLost();
    } catch (_) {
      // desktop temporarily unreachable
    } finally {
      _polling = false;
    }
  }

  Future<void> _handlePushes(Map<String, dynamic> push) async {
    final clip = (push['pending_clipboard'] ?? '').toString();
    if (clip.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: clip));
      notice('Zwischenablage vom Desktop übernommen');
    }
    if (push['pending_ping'] != null) {
      HapticFeedback.heavyImpact();
      await Native.ring();
      notice('Ping vom Desktop');
    }
    if (push['pending_file'] is Map) {
      final file = Map<String, dynamic>.from(push['pending_file'] as Map);
      final bytes = await api.downloadPushedFile((file['id'] ?? '').toString());
      if (bytes != null) {
        final saved = await Native.saveToDownloads((file['name'] ?? 'datei').toString(), bytes);
        notice('Gespeichert: ${saved ?? file['name']}');
      }
    }
  }

  Future<void> send(String prompt) async {
    final text = prompt.trim();
    if (text.isEmpty || busy) return;
    sending = true;
    liveStatus = 'Wird gesendet…';
    ai = ai.withHistory([...ai.history, ChatMessageItem(role: 'user', text: text)], busy: true);
    notifyListeners();
    try {
      final res = await api.sendChat(text, ai.sessionId);
      if (res['ok'] != true) {
        _check(res);
        sending = false;
        liveStatus = '';
        notice((res['error'] ?? 'Senden fehlgeschlagen').toString());
        await refresh();
      }
    } catch (e) {
      sending = false;
      liveStatus = '';
      notice('Senden fehlgeschlagen: $e');
      notifyListeners();
    }
  }

  Future<void> sessionAction(String action, {String? id, String? title}) async {
    try {
      setAi(await api.sessionAction(action, id: id, title: title));
    } catch (e) {
      notice('Aktion fehlgeschlagen: $e');
    }
  }

  Future<void> updateConfig(Map<String, dynamic> patch) async {
    try {
      setAi(await api.updateConfig(patch));
    } catch (e) {
      notice('Einstellung nicht gespeichert: $e');
    }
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

  static String providerLabel(String id) => HyprTheme.providerLabels[id] ?? id;
}
