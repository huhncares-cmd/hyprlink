import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../theme/hypr_theme.dart';

class DiscoveredHost {
  final String ip;
  final int port;
  final String baseUrl;
  final String hostname;
  final String username;
  final String version;
  final int latencyMs;

  const DiscoveredHost({
    required this.ip,
    required this.port,
    required this.baseUrl,
    required this.hostname,
    required this.username,
    this.version = '1.1.0',
    this.latencyMs = 0,
  });
}

class HyprHealthInfo {
  final bool ok;
  final String hostname;
  final String username;
  final String authMode;
  final String version;
  final bool busy;
  final String? error;

  const HyprHealthInfo({
    required this.ok,
    this.hostname = '',
    this.username = '',
    this.authMode = 'linux_pam',
    this.version = '',
    this.busy = false,
    this.error,
  });
}

class AgentStepEntry {
  final String type; // "status", "thinking", "command", "memory"
  final String title;
  final String detail;
  final String status;
  final String time;

  const AgentStepEntry({
    required this.type,
    required this.title,
    this.detail = '',
    this.status = '',
    this.time = '',
  });

  factory AgentStepEntry.fromJson(Map<String, dynamic> j) {
    return AgentStepEntry(
      type: (j['type'] ?? 'status').toString(),
      title: (j['title'] ?? j['description'] ?? j['status'] ?? '').toString(),
      detail: (j['detail'] ?? j['output'] ?? j['command'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      time: (j['time'] ?? '').toString(),
    );
  }
}

class ChatMessageItem {
  final String role;
  final String text;
  final String time;
  final String model;
  final String thinking;
  final List<String> commands;
  final List<Map<String, dynamic>> actions;
  final List<AgentStepEntry> steps;

  const ChatMessageItem({
    required this.role,
    required this.text,
    this.time = '',
    this.model = '',
    this.thinking = '',
    this.commands = const [],
    this.actions = const [],
    this.steps = const [],
  });

  bool get isUser => role == 'user';

  factory ChatMessageItem.fromJson(Map<String, dynamic> j) {
    final List<String> cmds = [];
    final List<Map<String, dynamic>> acts = [];
    final rawActs = j['actions'] ?? j['commands'];
    if (rawActs is List) {
      for (final c in rawActs) {
        if (c is Map) {
          final m = Map<String, dynamic>.from(c);
          acts.add(m);
          if (m['command'] != null) {
            cmds.add(m['command'].toString());
          }
        } else if (c != null) {
          cmds.add(c.toString());
        }
      }
    }

    final List<AgentStepEntry> parsedSteps = [];
    if (j['steps'] is List) {
      for (final s in (j['steps'] as List)) {
        if (s is Map) {
          parsedSteps.add(
            AgentStepEntry.fromJson(Map<String, dynamic>.from(s)),
          );
        }
      }
    }

    return ChatMessageItem(
      role: (j['role'] ?? 'assistant').toString(),
      text: (j['text'] ?? j['content'] ?? '').toString(),
      time: (j['time'] ?? j['timestamp'] ?? '').toString(),
      model: (j['model'] ?? '').toString(),
      thinking: (j['thinking'] ?? '').toString(),
      commands: cmds,
      actions: acts,
      steps: parsedSteps,
    );
  }
}

class ChatSessionInfo {
  final String id;
  final String title;
  final double updated;
  final int count;
  final String preview;
  final String match;

  const ChatSessionInfo({
    required this.id,
    this.title = 'Neuer Chat',
    this.updated = 0,
    this.count = 0,
    this.preview = '',
    this.match = '',
  });

  factory ChatSessionInfo.fromJson(Map<String, dynamic> j) {
    return ChatSessionInfo(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? 'Neuer Chat').toString(),
      updated: (j['updated'] is num) ? (j['updated'] as num).toDouble() : 0,
      count: (j['count'] is num) ? (j['count'] as num).toInt() : 0,
      preview: (j['preview'] ?? '').toString(),
      match: (j['match'] ?? '').toString(),
    );
  }

  static List<ChatSessionInfo> listFrom(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => ChatSessionInfo.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }
}

class HyprAiState {
  final String provider;
  final String model;
  final String baseUrl;
  final String apiKey;
  final Map<String, String> apiKeys;
  final Map<String, String> providerModels;
  final bool screenContext;
  final bool attachScreenshot;
  final bool systemActions;
  final bool oauthConnected;
  final String oauthEmail;
  final String oauthPlan;
  final bool busy;
  final String liveStatus;
  final List<ChatMessageItem> history;
  final Map<String, List<Map<String, String>>> models;
  final Map<String, dynamic> user;
  final List<Map<String, dynamic>> kdeDevices;
  final String sessionId;
  final String sessionTitle;
  final List<ChatSessionInfo> sessions;

  const HyprAiState({
    this.provider = 'openai_oauth',
    this.model = 'gpt-6.1-sol',
    this.baseUrl = 'https://api.openai.com/v1',
    this.apiKey = '',
    this.apiKeys = const {},
    this.providerModels = const {},
    this.screenContext = true,
    this.attachScreenshot = true,
    this.systemActions = true,
    this.oauthConnected = false,
    this.oauthEmail = '',
    this.oauthPlan = '',
    this.busy = false,
    this.liveStatus = '',
    this.history = const [],
    this.models = const {},
    this.user = const {},
    this.kdeDevices = const [],
    this.sessionId = '',
    this.sessionTitle = 'Neuer Chat',
    this.sessions = const [],
  });

  List<Map<String, String>> modelsForProvider(String prov) {
    final dyn = models[prov];
    if (dyn != null && dyn.isNotEmpty) {
      return dyn;
    }
    return HyprTheme.fallbackModels[prov] ??
        HyprTheme.fallbackModels['openai_api']!;
  }

  factory HyprAiState.fromJson(Map<String, dynamic> data) {
    if (data['theme'] is Map) {
      HyprTheme.applyServerPalette(
        Map<String, dynamic>.from(data['theme'] as Map),
      );
    }

    final cfg = (data['config'] is Map)
        ? Map<String, dynamic>.from(data['config'] as Map)
        : <String, dynamic>{};
    final oauth = (data['oauth'] is Map)
        ? Map<String, dynamic>.from(data['oauth'] as Map)
        : <String, dynamic>{};

    final Map<String, String> keysMap = {};
    if (cfg['api_keys'] is Map) {
      (cfg['api_keys'] as Map).forEach((k, v) {
        keysMap[k.toString()] = (v ?? '').toString();
      });
    }

    final Map<String, String> provModelsMap = {};
    if (cfg['provider_models'] is Map) {
      (cfg['provider_models'] as Map).forEach((k, v) {
        provModelsMap[k.toString()] = (v ?? '').toString();
      });
    }

    final List<ChatMessageItem> histList = [];
    if (data['history'] is List) {
      for (final item in (data['history'] as List)) {
        if (item is Map) {
          histList.add(
            ChatMessageItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final Map<String, List<Map<String, String>>> parsedModels = {};
    if (data['models'] is Map) {
      (data['models'] as Map).forEach((provKey, listVal) {
        if (listVal is List) {
          final List<Map<String, String>> mList = [];
          for (final entry in listVal) {
            if (entry is Map) {
              final id = (entry['id'] ?? '').toString();
              final label = (entry['label'] ?? id).toString();
              if (id.isNotEmpty) {
                mList.add({'id': id, 'label': label});
              }
            }
          }
          if (mList.isNotEmpty) {
            parsedModels[provKey.toString()] = mList;
          }
        }
      });
    }

    final List<Map<String, dynamic>> kdeList = [];
    if (data['kde_devices'] is List) {
      for (final d in (data['kde_devices'] as List)) {
        if (d is Map) {
          kdeList.add(Map<String, dynamic>.from(d));
        }
      }
    }

    final prov = (cfg['provider'] ?? 'openai_oauth').toString();
    final session = (data['session'] is Map)
        ? Map<String, dynamic>.from(data['session'] as Map)
        : <String, dynamic>{};
    return HyprAiState(
      provider: prov,
      model: (cfg['model'] ?? provModelsMap[prov] ?? 'gpt-6.1-sol').toString(),
      baseUrl: (cfg['base_url'] ?? 'https://api.openai.com/v1').toString(),
      apiKey: (cfg['api_key'] ?? keysMap[prov] ?? '').toString(),
      apiKeys: keysMap,
      providerModels: provModelsMap,
      screenContext: cfg['screen_context'] is bool
          ? (cfg['screen_context'] as bool)
          : true,
      attachScreenshot: cfg['attach_screenshot'] is bool
          ? (cfg['attach_screenshot'] as bool)
          : true,
      systemActions: cfg['system_actions'] is bool
          ? (cfg['system_actions'] as bool)
          : true,
      oauthConnected: oauth['connected'] == true,
      oauthEmail: (oauth['email'] ?? '').toString(),
      oauthPlan: (oauth['plan'] ?? '').toString(),
      busy: data['busy'] == true,
      liveStatus: (data['live_status'] ?? '').toString(),
      history: histList,
      models: parsedModels,
      user: data['user'] is Map
          ? Map<String, dynamic>.from(data['user'] as Map)
          : const {},
      kdeDevices: kdeList,
      sessionId: (session['id'] ?? '').toString(),
      sessionTitle: (session['title'] ?? 'Neuer Chat').toString(),
      sessions: ChatSessionInfo.listFrom(data['sessions']),
    );
  }
}

class HyprSessionStore {
  static File _resolveSessionFile() {
    final candidates = <String>[
      '/data/user/0/dev.matjeschk.hyprlink/files/hyprlink_session.json',
      '/data/data/dev.matjeschk.hyprlink/files/hyprlink_session.json',
      if (Platform.environment['HOME'] != null)
        '${Platform.environment['HOME']}/.config/hyprlink/hyprlink_session.json',
      '${Directory.systemTemp.path}/hyprlink_session.json',
    ];

    for (final path in candidates) {
      try {
        final f = File(path);
        final dir = f.parent;
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return f;
      } catch (_) {
        continue;
      }
    }
    return File('${Directory.systemTemp.path}/hyprlink_session.json');
  }

  static File _resolveSshVaultFile() {
    final candidates = <String>[
      '/data/user/0/dev.matjeschk.hyprlink/files/hyprlink_ssh_vault.json',
      '/data/data/dev.matjeschk.hyprlink/files/hyprlink_ssh_vault.json',
      if (Platform.environment['HOME'] != null)
        '${Platform.environment['HOME']}/.config/hyprlink/hyprlink_ssh_vault.json',
      '${Directory.systemTemp.path}/hyprlink_ssh_vault.json',
    ];

    for (final path in candidates) {
      try {
        final f = File(path);
        final dir = f.parent;
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return f;
      } catch (_) {
        continue;
      }
    }
    return File('${Directory.systemTemp.path}/hyprlink_ssh_vault.json');
  }

  static Future<String> loadSshKey() async {
    try {
      final vf = _resolveSshVaultFile();
      if (await vf.exists()) {
        final raw = await vf.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final k = (decoded['ssh_key'] ?? '').toString().trim();
          if (k.isNotEmpty) return k;
        }
      }
    } catch (_) {}
    try {
      final f = _resolveSessionFile();
      if (await f.exists()) {
        final raw = await f.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return (decoded['ssh_key'] ?? '').toString().trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<void> saveSshKey(String sshKey) async {
    final trimmed = sshKey.trim();
    if (trimmed.isEmpty) return;
    try {
      final vf = _resolveSshVaultFile();
      await vf.writeAsString(
        jsonEncode({
          'ssh_key': trimmed,
          'saved_at': DateTime.now().toIso8601String(),
        }),
      );
    } catch (_) {}
    try {
      final prev = await load();
      final f = _resolveSessionFile();
      prev['ssh_key'] = trimmed;
      await f.writeAsString(jsonEncode(prev));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> load() async {
    Map<String, dynamic> map = {};
    try {
      final f = _resolveSessionFile();
      if (await f.exists()) {
        final raw = await f.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          map = Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}
    final storedKey = await loadSshKey();
    if (storedKey.isNotEmpty) {
      map['ssh_key'] = storedKey;
    }
    return map;
  }

  static Future<void> save({
    required String baseUrl,
    required String username,
    required String token,
    String hostname = '',
    String? shellToken,
    String? sshKey,
  }) async {
    try {
      final prev = await load();
      final effectiveSshKey =
          (sshKey != null && sshKey.trim().isNotEmpty)
              ? sshKey.trim()
              : (prev['ssh_key'] ?? '').toString().trim();
      if (effectiveSshKey.isNotEmpty) {
        await saveSshKey(effectiveSshKey);
      }
      final f = _resolveSessionFile();
      await f.writeAsString(
        jsonEncode({
          'base_url': baseUrl,
          'username': username,
          'token': token,
          'hostname': hostname,
          'shell_token': shellToken ?? (prev['shell_token'] ?? ''),
          'ssh_key': effectiveSshKey,
          'saved_at': DateTime.now().toIso8601String(),
        }),
      );
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final prev = await load();
      final preservedSshKey = (prev['ssh_key'] ?? '').toString().trim();
      if (preservedSshKey.isNotEmpty) {
        await saveSshKey(preservedSshKey);
      }
      final f = _resolveSessionFile();
      await f.writeAsString(
        jsonEncode({
          'base_url': (prev['base_url'] ?? '').toString(),
          'username': (prev['username'] ?? '').toString(),
          'hostname': (prev['hostname'] ?? '').toString(),
          'token': '',
          'shell_token': '',
          'ssh_key': preservedSshKey,
          'saved_at': DateTime.now().toIso8601String(),
        }),
      );
    } catch (_) {}
  }
}

class HyprApiClient {
  String baseUrl;
  String username;
  String token;
  String hostname;
  String shellToken;
  String savedSshKey;

  late final HttpClient _inputHttpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 4;

  HyprApiClient({
    this.baseUrl = HyprTheme.defaultServerUrl,
    this.username = HyprTheme.defaultLinuxUser,
    this.token = '',
    this.hostname = HyprTheme.defaultHostname,
    this.shellToken = '',
    this.savedSshKey = '',
  });

  bool get isShellUnlocked => shellToken.startsWith('qs_shell_');

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return HyprTheme.defaultServerUrl;
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.endsWith('/api/v1')) {
      trimmed = trimmed.substring(0, trimmed.length - 7);
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null && !uri.hasPort && uri.scheme == 'http') {
      trimmed = '${uri.scheme}://${uri.host}:${HyprTheme.defaultPort}';
    }
    return trimmed;
  }

  Uri _buildUri(String endpoint, [Map<String, String>? query]) {
    final cleanBase = normalizeBaseUrl(baseUrl);
    final uri = Uri.parse('$cleanBase$endpoint');
    if (query != null && query.isNotEmpty) {
      return uri.replace(queryParameters: query);
    }
    return uri;
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String endpoint, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 15),
    bool includeAuth = true,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = timeout;
    try {
      final uri = _buildUri(endpoint, query);
      final HttpClientRequest req = await client
          .openUrl(method, uri)
          .timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (includeAuth && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (shellToken.isNotEmpty) {
        req.headers.set('X-Shell-Token', shellToken);
      }
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        req.contentLength = encoded.length;
        req.add(encoded);
      }
      final HttpClientResponse resp = await req.close().timeout(timeout);
      final String rawBody = await resp.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (rawBody.trim().isNotEmpty) {
        final dynamic j = jsonDecode(rawBody);
        if (j is Map) {
          decoded = Map<String, dynamic>.from(j);
        }
      }
      decoded['_http_status'] = resp.statusCode;
      if (resp.statusCode >= 400 && decoded['ok'] == null) {
        decoded['ok'] = false;
      }
      return decoded;
    } finally {
      client.close(force: false);
    }
  }

  Future<HyprHealthInfo> checkHealth([String? overrideUrl]) async {
    if (overrideUrl != null) {
      baseUrl = normalizeBaseUrl(overrideUrl);
    }
    try {
      final res = await _requestJson(
        'GET',
        '/api/v1/health',
        timeout: const Duration(seconds: 2),
        includeAuth: false,
      );
      if (res['ok'] == true &&
          res['service'] == 'quickshell-ai-mobile-bridge') {
        final h = (res['hostname'] ?? HyprTheme.defaultHostname).toString();
        final u = (res['username'] ?? HyprTheme.defaultLinuxUser).toString();
        hostname = h;
        return HyprHealthInfo(
          ok: true,
          hostname: h,
          username: u,
          authMode: (res['auth_mode'] ?? 'linux_pam').toString(),
          version: (res['version'] ?? '1.1.0').toString(),
          busy: res['busy'] == true,
        );
      }
      return HyprHealthInfo(
        ok: false,
        error: (res['error'] ?? 'Unexpected server response').toString(),
      );
    } catch (e) {
      return HyprHealthInfo(
        ok: false,
        error: 'Cannot reach $baseUrl',
      );
    }
  }

  /// Probes a single IP:port for the Quickshell / HyprLink service.
  static Future<DiscoveredHost?> _probeHostIp(
    String ip, {
    int port = HyprTheme.defaultPort,
    Duration timeout = const Duration(milliseconds: 420),
  }) async {
    final sw = Stopwatch()..start();
    final client = HttpClient();
    client.connectionTimeout = timeout;
    try {
      final uri = Uri.parse('http://$ip:$port/api/v1/health');
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) return null;
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      final data = jsonDecode(body);
      if (data is Map && data['service'] == 'quickshell-ai-mobile-bridge') {
        sw.stop();
        return DiscoveredHost(
          ip: ip,
          port: port,
          baseUrl: 'http://$ip:$port',
          hostname: (data['hostname'] ?? 'arch-linux').toString(),
          username: (data['username'] ?? 'user').toString(),
          version: (data['version'] ?? '1.1.0').toString(),
          latencyMs: sw.elapsedMilliseconds,
        );
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// Automatically scans the local Wi-Fi / LAN `/24` subnet(s) on port 8765
  /// to discover all devices supporting the HyprLink / Quickshell bridge.
  Future<List<DiscoveredHost>> scanLocalNetwork({
    void Function(double progress, List<DiscoveredHost> found)? onProgress,
  }) async {
    final Set<String> prefixes = <String>{};

    // 1. Detect active local IPv4 network interfaces on the phone/device
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4 && !addr.address.startsWith('127.')) {
            prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
    } catch (_) {}

    // 2. Also include the currently configured URL's subnet + known home subnets
    final currentUri = Uri.tryParse(normalizeBaseUrl(baseUrl));
    if (currentUri != null) {
      final hp = currentUri.host.split('.');
      if (hp.length == 4 && !currentUri.host.startsWith('127.')) {
        prefixes.add('${hp[0]}.${hp[1]}.${hp[2]}');
      }
    }
    if (prefixes.isEmpty) {
      prefixes.add('192.168.179');
      prefixes.add('192.168.50');
    }

    final Map<String, DiscoveredHost> discovered = {};

    // Fast priority check on current host & common low host IDs first
    final priorityIps = <String>[
      if (currentUri != null && currentUri.host.isNotEmpty) currentUri.host,
      for (final p in prefixes) ...[
        '$p.9',
        '$p.181',
        '$p.131',
        '$p.1',
        '$p.2',
        '$p.10',
        '$p.20',
        '$p.100',
      ],
    ];

    final prioResults = await Future.wait(
      priorityIps.toSet().map((ip) => _probeHostIp(ip)),
    );
    for (final h in prioResults) {
      if (h != null) {
        discovered[h.baseUrl] = h;
      }
    }
    if (onProgress != null) {
      onProgress(0.15, discovered.values.toList());
    }

    // Full /24 sweep in parallel batches of 42 IPs
    final allIps = <String>[];
    for (final prefix in prefixes) {
      for (int i = 1; i <= 254; i++) {
        allIps.add('$prefix.$i');
      }
    }

    const int batchSize = 42;
    for (int start = 0; start < allIps.length; start += batchSize) {
      final end = (start + batchSize < allIps.length)
          ? start + batchSize
          : allIps.length;
      final batch = allIps.sublist(start, end);
      final results = await Future.wait(
        batch.map(
          (ip) => _probeHostIp(
            ip,
            timeout: const Duration(milliseconds: 350),
          ),
        ),
      );
      for (final h in results) {
        if (h != null) {
          discovered[h.baseUrl] = h;
        }
      }
      if (onProgress != null) {
        onProgress(end / allIps.length, discovered.values.toList());
      }
    }

    final sorted = discovered.values.toList()
      ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    return sorted;
  }

  Future<Map<String, dynamic>> loginWithPam({
    required String serverUrl,
    required String linuxUsername,
    required String linuxPassword,
  }) async {
    baseUrl = normalizeBaseUrl(serverUrl);
    username = linuxUsername.trim();
    final res = await _requestJson(
      'POST',
      '/api/v1/auth/login',
      body: {
        'username': username,
        'password': linuxPassword,
      },
      includeAuth: false,
      timeout: const Duration(seconds: 10),
    );
    if (res['ok'] == true && res['token'] != null) {
      token = res['token'].toString();
      hostname = (res['hostname'] ?? hostname).toString();
      username = (res['username'] ?? username).toString();
      await HyprSessionStore.save(
        baseUrl: baseUrl,
        username: username,
        token: token,
        hostname: hostname,
      );
    }
    return res;
  }

  Future<void> logout({bool revokeAll = false}) async {
    if (revokeAll && token.isNotEmpty) {
      try {
        await _requestJson('POST', '/api/v1/auth/logout', body: {});
      } catch (_) {}
    }
    token = '';
    shellToken = '';
    await HyprSessionStore.clear();
  }

  Future<HyprAiState> fetchStatus() async {
    final res = await _requestJson(
      'GET',
      '/api/v1/status',
      timeout: const Duration(seconds: 15),
    );
    if (res['_http_status'] == 401) {
      throw const HttpException('UNAUTHORIZED');
    }
    if (res['theme'] is Map) {
      HyprTheme.applyServerPalette(
        Map<String, dynamic>.from(res['theme'] as Map),
      );
    }
    return HyprAiState.fromJson(res);
  }

  Future<void> syncDesktopTheme() async {
    try {
      final res = await _requestJson(
        'GET',
        '/api/v1/theme',
        timeout: const Duration(seconds: 5),
      );
      if (res['theme'] is Map) {
        HyprTheme.applyServerPalette(
          Map<String, dynamic>.from(res['theme'] as Map),
        );
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> fetchLive({
    int? battery,
    bool? charging,
    String? model,
  }) async {
    final query = <String, String>{};
    if (battery != null && battery >= 0) query['battery'] = battery.toString();
    if (charging != null) query['charging'] = charging ? '1' : '0';
    if (model != null && model.isNotEmpty) query['model'] = model;
    return _requestJson(
      'GET',
      '/api/v1/live',
      query: query.isEmpty ? null : query,
      timeout: const Duration(seconds: 6),
    );
  }

  Future<Map<String, dynamic>> sendChatAsync({
    required String prompt,
    String? sessionId,
    String? provider,
    String? model,
    bool? screenContext,
    bool? attachScreenshot,
    bool? systemActions,
    bool kdeNotify = false,
  }) async {
    final Map<String, dynamic> payload = {
      'prompt': prompt,
      'async': true,
      'kde_notify': kdeNotify,
      if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
    };
    if (provider != null) payload['provider'] = provider;
    if (model != null) payload['model'] = model;
    if (screenContext != null) payload['screen_context'] = screenContext;
    if (attachScreenshot != null) {
      payload['attach_screenshot'] = attachScreenshot;
    }
    if (systemActions != null) payload['system_actions'] = systemActions;

    return _requestJson(
      'POST',
      '/api/v1/chat',
      body: payload,
      timeout: const Duration(seconds: 30),
    );
  }

  Future<List<ChatSessionInfo>> searchSessions(String query) async {
    final res = await _requestJson(
      'GET',
      '/api/v1/sessions',
      query: {'q': query},
    );
    return ChatSessionInfo.listFrom(res['sessions']);
  }

  Future<HyprAiState> sessionAction(
    String action, {
    String? id,
    String? title,
  }) async {
    final res = await _requestJson(
      'POST',
      '/api/v1/sessions',
      body: {
        'action': action,
        if (id != null) 'id': id,
        if (title != null) 'title': title,
      },
    );
    return HyprAiState.fromJson(res);
  }

  Future<HyprAiState> clearChat() async {
    final res = await _requestJson('POST', '/api/v1/clear', body: {});
    return HyprAiState.fromJson(res);
  }

  Future<HyprAiState> updateConfig(Map<String, dynamic> patch) async {
    final res = await _requestJson(
      'POST',
      '/api/v1/config',
      body: patch,
      timeout: const Duration(seconds: 15),
    );
    return HyprAiState.fromJson(res);
  }

  Future<HyprAiState> syncModels() async {
    final res = await _requestJson(
      'POST',
      '/api/v1/models/fetch',
      body: {},
      timeout: const Duration(seconds: 50),
    );
    return HyprAiState.fromJson(res);
  }

  // ---------------------------------------------------------------------------
  // AI Markdown Memory (`~/ai-memory/`)
  // ---------------------------------------------------------------------------
  Future<Map<String, dynamic>> fetchMemories() async {
    return _requestJson('GET', '/api/v1/memory');
  }

  Future<Map<String, dynamic>> saveMemory({
    required String title,
    required String content,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/memory',
      body: {'title': title, 'content': content},
    );
  }

  Future<Map<String, dynamic>> deleteMemory(String filename) async {
    return _requestJson(
      'POST',
      '/api/v1/memory/delete',
      body: {'filename': filename},
    );
  }

  // ---------------------------------------------------------------------------
  // KDE Connect Replacement: Mouse & Keyboard Input (Persistent Keep-Alive)
  // ---------------------------------------------------------------------------
  Future<void> _postInputFast(
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = _buildUri(path);
    final req = await _inputHttpClient.postUrl(uri);
    req.persistentConnection = true;
    req.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/json; charset=utf-8',
    );
    if (token.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    final payloadBytes = utf8.encode(jsonEncode(body));
    req.contentLength = payloadBytes.length;
    req.add(payloadBytes);
    final resp = await req.close().timeout(const Duration(seconds: 2));
    await resp.drain<void>();
  }

  Future<void> sendMouse({
    double dx = 0,
    double dy = 0,
    double scrollY = 0,
    double scrollX = 0,
    String button = '',
    String action = 'click',
    double? normX,
    double? normY,
  }) async {
    try {
      await _postInputFast(
        '/api/v1/input/mouse',
        {
          if (dx != 0) 'dx': dx,
          if (dy != 0) 'dy': dy,
          if (scrollY != 0) 'scroll_y': scrollY,
          if (scrollX != 0) 'scroll_x': scrollX,
          if (button.isNotEmpty) 'button': button,
          if (button.isNotEmpty) 'action': action,
          if (normX != null) 'norm_x': normX,
          if (normY != null) 'norm_y': normY,
        },
      );
    } catch (_) {}
  }

  Future<void> sendKeyboard({
    String? text,
    String? key,
    List<String> mods = const [],
    bool enter = false,
  }) async {
    try {
      await _postInputFast(
        '/api/v1/input/keyboard',
        {
          if (text != null && text.isNotEmpty) 'text': text,
          if (key != null && key.isNotEmpty) 'key': key,
          if (mods.isNotEmpty) 'mods': mods,
          if (enter) 'enter': true,
        },
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // KDE Connect Replacement: File Sharing & Clipboard
  // ---------------------------------------------------------------------------
  Future<Map<String, dynamic>> listFiles({String? dir}) async {
    return _requestJson(
      'GET',
      '/api/v1/files',
      query: (dir != null && dir.isNotEmpty) ? {'dir': dir} : null,
      timeout: const Duration(seconds: 10),
    );
  }

  Future<Map<String, dynamic>> uploadFile({
    required String filename,
    Uint8List? bytes,
    String? textContent,
    bool openAfterUpload = false,
  }) async {
    final body = <String, dynamic>{
      'filename': filename,
      'open': openAfterUpload,
    };
    if (bytes != null) {
      body['data_base64'] = base64Encode(bytes);
    }
    if (textContent != null) {
      body['text'] = textContent;
    }
    return _requestJson(
      'POST',
      '/api/v1/files/upload',
      body: body,
      timeout: const Duration(seconds: 40),
    );
  }

  Future<Uint8List?> downloadFileBytes(String remotePath) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = _buildUri('/api/v1/files/download', {'path': remotePath});
      final req = await client.getUrl(uri);
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (shellToken.isNotEmpty) {
        req.headers.set('X-Shell-Token', shellToken);
      }
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode == 200) {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in resp) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      }
    } catch (_) {
      // Fallback to POST JSON base64 download below
    } finally {
      client.close(force: false);
    }

    try {
      final res = await _requestJson(
        'POST',
        '/api/v1/files/download',
        body: {'path': remotePath},
        timeout: const Duration(seconds: 35),
      );
      if (res['ok'] == true && res['data_base64'] != null) {
        return base64Decode(res['data_base64'].toString());
      }
    } catch (_) {}
    return null;
  }

  Future<String?> downloadFileToDevice(
    String remotePath,
    String fileName,
  ) async {
    final bytes = await downloadFileBytes(remotePath);
    if (bytes == null) return null;

    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_');
    final targetDirs = <String>[
      '/storage/emulated/0/Download/HyprLink',
      '/storage/emulated/0/Download',
      '/sdcard/Download/HyprLink',
      '/sdcard/Download',
      if (Platform.environment['HOME'] != null)
        '${Platform.environment['HOME']}/Downloads',
      '/data/user/0/dev.matjeschk.hyprlink/files',
      Directory.systemTemp.path,
    ];

    for (final d in targetDirs) {
      try {
        final dir = Directory(d);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final out = File('${dir.path}/$safeName');
        await out.writeAsBytes(bytes, flush: true);
        return out.path;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> openOnDesktop(String pathOrUrl) async {
    return _requestJson(
      'POST',
      '/api/v1/files/open',
      body: {'path': pathOrUrl},
      timeout: const Duration(seconds: 6),
    );
  }

  Future<Map<String, dynamic>> shareToDesktop({
    String? text,
    String? subject,
    String? filename,
    Uint8List? bytes,
    bool openOnDesktop = true,
  }) async {
    final body = <String, dynamic>{
      'open_on_desktop': openOnDesktop,
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
      if (subject != null && subject.trim().isNotEmpty)
        'subject': subject.trim(),
      if (filename != null && filename.trim().isNotEmpty)
        'filename': filename.trim(),
      if (bytes != null) 'data_base64': base64Encode(bytes),
    };
    return _requestJson(
      'POST',
      '/api/v1/share',
      body: body,
      timeout: const Duration(seconds: 35),
    );
  }

  Future<String> getDesktopClipboard() async {
    final res = await _requestJson('GET', '/api/v1/clipboard');
    return (res['text'] ?? '').toString();
  }

  Future<Map<String, dynamic>> fetchClipboardData() async {
    return _requestJson('GET', '/api/v1/clipboard');
  }

  Future<Map<String, dynamic>> manageClipboardEntry({
    required String action,
    String? id,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/clipboard',
      body: {
        'action': action,
        if (id != null && id.isNotEmpty) 'id': id,
      },
    );
  }

  Future<bool> sendDesktopClipboard(String text, {bool notify = true}) async {
    final res = await _requestJson(
      'POST',
      '/api/v1/clipboard',
      body: {'text': text, 'notify': notify},
    );
    return res['ok'] == true;
  }

  // ---------------------------------------------------------------------------
  // Safe Desktop Actions & 2-Factor (PAM + SSH Key) Full Shell Vault
  // ---------------------------------------------------------------------------
  Future<Map<String, dynamic>> runSafeDesktopAction(String action) async {
    final res = await _requestJson(
      'POST',
      '/api/v1/desktop/action',
      body: {'action': action},
      timeout: const Duration(seconds: 8),
    );
    if (res['theme'] is Map) {
      HyprTheme.applyServerPalette(
        Map<String, dynamic>.from(res['theme'] as Map),
      );
    }
    return res;
  }

  Future<Map<String, dynamic>> fetchMediaState() async {
    return _requestJson(
      'GET',
      '/api/v1/media',
      timeout: const Duration(seconds: 5),
    );
  }

  Future<Map<String, dynamic>> controlMedia({
    int? volume,
    String? action,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/media',
      body: {
        if (volume != null) 'volume': volume,
        if (action != null && action.isNotEmpty) 'action': action,
      },
      timeout: const Duration(seconds: 5),
    );
  }

  Future<Map<String, dynamic>> fetchWindowsAndProcesses() async {
    return _requestJson(
      'GET',
      '/api/v1/windows',
      timeout: const Duration(seconds: 6),
    );
  }

  Future<Map<String, dynamic>> windowOrProcessAction({
    required String action,
    String? address,
    int? workspace,
    int? pid,
    bool force = false,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/windows/action',
      body: {
        'action': action,
        if (address != null && address.isNotEmpty) 'address': address,
        if (workspace != null) 'workspace': workspace,
        if (pid != null) 'pid': pid,
        'force': force,
      },
      timeout: const Duration(seconds: 6),
    );
  }

  Future<Map<String, dynamic>> fetchShellSessionState() async {
    return _requestJson('GET', '/api/v1/shell/state');
  }

  Future<Map<String, dynamic>> clearShellSession() async {
    return _requestJson(
      'POST',
      '/api/v1/shell/clear',
      body: {
        if (shellToken.isNotEmpty) 'shell_token': shellToken,
      },
    );
  }

  Future<void> persistSshKey(String sshKey) async {
    final trimmed = sshKey.trim();
    if (trimmed.isEmpty) return;
    savedSshKey = trimmed;
    await HyprSessionStore.saveSshKey(trimmed);
  }

  Future<Map<String, dynamic>> unlockShellVault({
    required String linuxPassword,
    required String sshKey,
  }) async {
    final effectiveKey = sshKey.trim();
    if (effectiveKey.isNotEmpty) {
      savedSshKey = effectiveKey;
      await HyprSessionStore.saveSshKey(effectiveKey);
    }
    final res = await _requestJson(
      'POST',
      '/api/v1/shell/unlock',
      body: {
        'username': username,
        'password': linuxPassword,
        'ssh_key': effectiveKey,
      },
      timeout: const Duration(seconds: 10),
    );
    if (res['ok'] == true && res['shell_token'] != null) {
      shellToken = res['shell_token'].toString();
      await HyprSessionStore.save(
        baseUrl: baseUrl,
        username: username,
        token: token,
        hostname: hostname,
        shellToken: shellToken,
        sshKey: savedSshKey,
      );
    }
    return res;
  }

  /// Unlocks the vault with a biometric-protected device secret instead of
  /// Linux password + SSH key.
  Future<Map<String, dynamic>> unlockShellVaultWithDevice({
    required String deviceId,
    required String deviceSecret,
  }) async {
    final res = await _requestJson(
      'POST',
      '/api/v1/shell/unlock',
      body: {'device_id': deviceId, 'device_secret': deviceSecret},
      timeout: const Duration(seconds: 10),
    );
    if (res['ok'] == true && res['shell_token'] != null) {
      shellToken = res['shell_token'].toString();
    }
    return res;
  }

  /// Registers this phone for biometric quick unlock (vault must be unlocked).
  Future<Map<String, dynamic>> enrollVaultDevice() async {
    return _requestJson(
      'POST',
      '/api/v1/vault/enroll',
      body: {'name': 'HyprLink (${Platform.operatingSystem})'},
    );
  }

  Future<Map<String, dynamic>> revokeVaultDevice(String deviceId) async {
    try {
      return await _requestJson(
        'POST',
        '/api/v1/vault/revoke',
        body: {'device_id': deviceId},
      );
    } catch (_) {
      return {'ok': false};
    }
  }

  Future<void> lockShellVault() async {
    try {
      await _requestJson('POST', '/api/v1/shell/lock', body: {});
    } catch (_) {}
    shellToken = '';
    await HyprSessionStore.save(
      baseUrl: baseUrl,
      username: username,
      token: token,
      hostname: hostname,
      shellToken: '',
      sshKey: savedSshKey,
    );
  }

  Future<Map<String, dynamic>> runCommand(
    String command, {
    String? cwd,
    int timeoutSeconds = 25,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/command',
      body: {
        'command': command,
        if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
        if (shellToken.isNotEmpty) 'shell_token': shellToken,
        'timeout': timeoutSeconds,
      },
      timeout: Duration(seconds: timeoutSeconds + 5),
    );
  }

  Future<Map<String, dynamic>> fetchSystemInfo() async {
    return _requestJson(
      'GET',
      '/api/v1/system',
      timeout: const Duration(seconds: 10),
    );
  }

  Future<Map<String, dynamic>> fetchCalendar() async {
    return _requestJson(
      'GET',
      '/api/v1/calendar',
      timeout: const Duration(seconds: 25),
    );
  }

  Future<Uint8List?> fetchScreenshotBytes() async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = _buildUri('/api/v1/screenshot.jpg');
      final req = await client.getUrl(uri);
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: false);
    }
  }
}
