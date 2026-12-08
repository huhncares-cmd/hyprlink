import '../theme/hypr_theme.dart';

/// The desktop presented a different TLS certificate than the pinned one.
class CertificateMismatch implements Exception {
  final String seen;
  const CertificateMismatch(this.seen);

  @override
  String toString() => 'The desktop TLS certificate has changed.';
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
    this.screenContext = true,
    this.attachScreenshot = true,
    this.systemActions = true,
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
        busy: busy ?? this.busy,
        history: history,
        models: models,
        sessionId: sessionId,
        sessionTitle: sessionTitle,
        sessions: sessions,
      );

  List<Map<String, String>> modelsFor(String prov) => models[prov] ?? const [];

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
      screenContext: cfg['screen_context'] != false,
      attachScreenshot: cfg['attach_screenshot'] != false,
      systemActions: cfg['system_actions'] != false,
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
