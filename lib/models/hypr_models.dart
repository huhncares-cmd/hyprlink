import '../l10n/l10n.dart';
import '../theme/hypr_theme.dart';

/// The desktop presented a different TLS certificate than the pinned one.
class CertificateMismatch implements Exception {
  final String seen;
  const CertificateMismatch(this.seen);

  @override
  String toString() => tr("The PC's security certificate has changed.");
}

/// Parsed payload of a single-use `hyprlink://pair?v=2&...` QR code.
class QrPairingPayload {
  final int version;
  final String pairToken;
  final String fingerprint; // colon-separated uppercase SHA-256
  final String hostname;
  final List<String> urls;

  const QrPairingPayload({
    required this.version,
    required this.pairToken,
    required this.fingerprint,
    required this.hostname,
    required this.urls,
  });

  static String normalizeFingerprint(String raw) {
    final hex = raw.replaceAll(':', '').replaceAll(' ', '').trim().toUpperCase();
    if (hex.length != 64 || !RegExp(r'^[0-9A-F]{64}$').hasMatch(hex)) return '';
    final parts = <String>[];
    for (var i = 0; i < 64; i += 2) {
      parts.add(hex.substring(i, i + 2));
    }
    return parts.join(':');
  }

  static String _validatePairingUrl(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('https://')) return '';
    final u = Uri.tryParse(trimmed);
    if (u == null ||
        u.scheme != 'https' ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment ||
        (u.path.isNotEmpty && u.path != '/')) {
      return '';
    }
    final port = u.hasPort ? u.port : 443;
    if (port < 1 || port > 65535) return '';
    final host = u.host.contains(':') ? '[${u.host}]' : u.host;
    return u.hasPort ? 'https://$host:$port' : 'https://$host';
  }

  static QrPairingPayload? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'hyprlink' || uri.host != 'pair') return null;
    final ver = int.tryParse(uri.queryParameters['v'] ?? '') ?? 0;
    final token = (uri.queryParameters['t'] ?? '').trim();
    final fp = normalizeFingerprint(uri.queryParameters['fp'] ?? '');
    final rawHost = (uri.queryParameters['h'] ?? '').replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
    final host = rawHost.length > 64 ? rawHost.substring(0, 64) : rawHost;
    final urls = (uri.queryParameters['u'] ?? '')
        .split(',')
        .map(_validatePairingUrl)
        .where((e) => e.isNotEmpty)
        .toSet()
        .take(8)
        .toList();
    if (ver != 2 || token.length < 20 || fp.isEmpty || urls.isEmpty) return null;
    return QrPairingPayload(
      version: ver,
      pairToken: token,
      fingerprint: fp,
      hostname: host,
      urls: urls,
    );
  }
}

/// Pending AI shell command waiting for explicit user approval.
class PendingCommandConfirmation {
  final String id;
  final String description;
  final String command;
  final String sha256;
  final double expiresAt;

  const PendingCommandConfirmation({
    required this.id,
    required this.description,
    required this.command,
    required this.sha256,
    required this.expiresAt,
  });

  static PendingCommandConfirmation? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    final cmd = (raw['command'] ?? '').toString();
    final sha = (raw['sha256'] ?? '').toString();
    if (id.isEmpty || cmd.isEmpty || sha.isEmpty) return null;
    return PendingCommandConfirmation(
      id: id,
      description: (raw['description'] ?? '').toString(),
      command: cmd,
      sha256: sha,
      expiresAt: (raw['expires_at'] is num) ? (raw['expires_at'] as num).toDouble() : 0,
    );
  }
}

class DiscoveredHost {
  final String ip;
  final String baseUrl;
  final String hostname;
  final String username;
  final String fingerprint;
  final int latencyMs;
  final List<String> allUrls;

  const DiscoveredHost({
    required this.ip,
    required this.baseUrl,
    required this.hostname,
    required this.username,
    required this.fingerprint,
    required this.latencyMs,
    this.allUrls = const [],
  });
}

class AgentStepEntry {
  final String type;
  final String title;
  final String detail;
  final String time;

  const AgentStepEntry({
    required this.type,
    required this.title,
    this.detail = '',
    this.time = '',
  });

  factory AgentStepEntry.fromJson(Map<String, dynamic> j) => AgentStepEntry(
        type: (j['type'] ?? 'status').toString(),
        title: (j['title'] ?? '').toString(),
        detail: (j['detail'] ?? '').toString(),
        time: (j['time'] ?? '').toString(),
      );
}

class ChatMessageItem {
  final String role;
  final String text;
  final String time;
  final String thinking;
  final bool streaming;
  final List<Map<String, dynamic>> actions;
  final List<AgentStepEntry> steps;

  const ChatMessageItem({
    required this.role,
    required this.text,
    this.time = '',
    this.thinking = '',
    this.streaming = false,
    this.actions = const [],
    this.steps = const [],
  });

  bool get isUser => role == 'user';

  factory ChatMessageItem.fromJson(Map<String, dynamic> j) => ChatMessageItem(
        role: (j['role'] ?? 'assistant').toString(),
        text: (j['text'] ?? '').toString(),
        time: (j['timestamp'] ?? '').toString(),
        thinking: (j['thinking'] ?? '').toString(),
        streaming: j['streaming'] == true,
        actions: jsonMaps(j['actions']),
        steps: jsonMaps(j['steps']).map(AgentStepEntry.fromJson).toList(),
      );
}

class ChatSessionInfo {
  final String id;
  final String title;
  final double updated;
  final String preview;
  final String match;

  const ChatSessionInfo({
    required this.id,
    this.title = 'New Chat',
    this.updated = 0,
    this.preview = '',
    this.match = '',
  });

  factory ChatSessionInfo.fromJson(Map<String, dynamic> j) => ChatSessionInfo(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? 'New Chat').toString(),
        updated: (j['updated'] is num) ? (j['updated'] as num).toDouble() : 0,
        preview: (j['preview'] ?? '').toString(),
        match: (j['match'] ?? '').toString(),
      );

  static List<ChatSessionInfo> listFrom(dynamic raw) =>
      jsonMaps(raw).map(ChatSessionInfo.fromJson).where((s) => s.id.isNotEmpty).toList();
}

class HyprAiState {
  final String provider;
  final String model;
  final Map<String, String> providerModels;
  final bool screenContext;
  final bool attachScreenshot;
  final bool systemActions;
  final bool memoryWrites;
  final bool busy;
  final List<ChatMessageItem> history;
  final Map<String, List<Map<String, String>>> models;
  final String sessionId;
  final String sessionTitle;
  final List<ChatSessionInfo> sessions;

  const HyprAiState({
    this.provider = 'openai_oauth',
    this.model = '',
    this.providerModels = const {},
    this.screenContext = false,
    this.attachScreenshot = false,
    this.systemActions = false,
    this.memoryWrites = false,
    this.busy = false,
    this.history = const [],
    this.models = const {},
    this.sessionId = '',
    this.sessionTitle = 'New Chat',
    this.sessions = const [],
  });

  HyprAiState withHistory(List<ChatMessageItem> history, {bool? busy}) => HyprAiState(
        provider: provider,
        model: model,
        providerModels: providerModels,
        screenContext: screenContext,
        attachScreenshot: attachScreenshot,
        systemActions: systemActions,
        memoryWrites: memoryWrites,
        busy: busy ?? this.busy,
        history: history,
        models: models,
        sessionId: sessionId,
        sessionTitle: sessionTitle,
        sessions: sessions,
      );

  List<Map<String, String>> modelsFor(String prov) => models[prov] ?? const [];

  String get modelLabel => modelsFor(provider).firstWhere((m) => m['id'] == model, orElse: () => const {})['label'] ?? model;

  factory HyprAiState.fromJson(Map<String, dynamic> data) {
    if (data['theme'] is Map) {
      HyprTheme.applyServerPalette(Map<String, dynamic>.from(data['theme'] as Map));
    }
    final cfg = data['config'] is Map ? Map<String, dynamic>.from(data['config'] as Map) : <String, dynamic>{};
    final session = data['session'] is Map ? Map<String, dynamic>.from(data['session'] as Map) : <String, dynamic>{};
    final models = <String, List<Map<String, String>>>{};
    if (data['models'] is Map) {
      (data['models'] as Map).forEach((prov, list) {
        models[prov.toString()] = jsonMaps(list)
            .map((m) => {'id': (m['id'] ?? '').toString(), 'label': (m['label'] ?? m['id'] ?? '').toString()})
            .where((m) => m['id']!.isNotEmpty)
            .toList();
      });
    }
    return HyprAiState(
      provider: (cfg['provider'] ?? 'openai_oauth').toString(),
      model: (cfg['model'] ?? '').toString(),
      providerModels: (cfg['provider_models'] is Map)
          ? (cfg['provider_models'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()))
          : const {},
      screenContext: cfg['screen_context'] == true,
      attachScreenshot: cfg['attach_screenshot'] == true,
      systemActions: cfg['system_actions'] == true,
      memoryWrites: cfg['memory_writes'] == true,
      busy: data['busy'] == true,
      history: jsonMaps(data['history']).map(ChatMessageItem.fromJson).toList(),
      models: models,
      sessionId: (session['id'] ?? '').toString(),
      sessionTitle: (session['title'] ?? 'New Chat').toString(),
      sessions: ChatSessionInfo.listFrom(data['sessions']),
    );
  }
}

/// Safely converts a JSON list of maps into strongly-typed string-keyed maps.
List<Map<String, dynamic>> jsonMaps(dynamic raw) =>
    raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];
