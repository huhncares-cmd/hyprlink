import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../theme/hypr_theme.dart';
import 'session_store.dart';
import 'sha256.dart';

/// The desktop presented a different TLS certificate than the pinned one.
class CertificateMismatch implements Exception {
  final String seen;
  const CertificateMismatch(this.seen);
  @override
  String toString() => 'Das Zertifikat des Desktops hat sich geändert.';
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

  const AgentStepEntry({required this.type, required this.title, this.detail = '', this.time = ''});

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
        actions: _maps(j['actions']),
        steps: _maps(j['steps']).map(AgentStepEntry.fromJson).toList(),
      );
}

class ChatSessionInfo {
  final String id;
  final String title;
  final double updated;
  final String preview;
  final String match;

  const ChatSessionInfo({required this.id, this.title = 'Neuer Chat', this.updated = 0, this.preview = '', this.match = ''});

  factory ChatSessionInfo.fromJson(Map<String, dynamic> j) => ChatSessionInfo(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? 'Neuer Chat').toString(),
        updated: (j['updated'] is num) ? (j['updated'] as num).toDouble() : 0,
        preview: (j['preview'] ?? '').toString(),
        match: (j['match'] ?? '').toString(),
      );

  static List<ChatSessionInfo> listFrom(dynamic raw) =>
      _maps(raw).map(ChatSessionInfo.fromJson).where((s) => s.id.isNotEmpty).toList();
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
    this.sessionTitle = 'Neuer Chat',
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
    if (data['theme'] is Map) HyprTheme.applyServerPalette(Map<String, dynamic>.from(data['theme'] as Map));
    final cfg = data['config'] is Map ? Map<String, dynamic>.from(data['config'] as Map) : <String, dynamic>{};
    final session = data['session'] is Map ? Map<String, dynamic>.from(data['session'] as Map) : <String, dynamic>{};
    final models = <String, List<Map<String, String>>>{};
    if (data['models'] is Map) {
      (data['models'] as Map).forEach((prov, list) {
        models[prov.toString()] = _maps(list)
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
      history: _maps(data['history']).map(ChatMessageItem.fromJson).toList(),
      models: models,
      sessionId: (session['id'] ?? '').toString(),
      sessionTitle: (session['title'] ?? 'Neuer Chat').toString(),
      sessions: ChatSessionInfo.listFrom(data['sessions']),
    );
  }
}

List<Map<String, dynamic>> _maps(dynamic raw) =>
    raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

/// HTTPS client for mobile-bridge.py. The desktop uses a self-signed certificate whose
/// SHA-256 fingerprint is pinned on first login (trust on first use).
class HyprApiClient {
  StoredSession session;
  String shellToken = '';
  String lastFingerprint = '';
  bool _allowUnpinned = false;
  late HttpClient _http = _client(pinned: true);

  HyprApiClient(this.session);

  /// Drops pooled sockets (essential after switching Wi-Fi/VPN networks so stale TCP
  /// keep-alives don't stall new requests). By default keeps any in-flight request alive.
  void resetHttpClient({bool force = false}) {
    try {
      _http.close(force: force);
    } catch (_) {}
    _http = _client(pinned: true);
  }

  String get baseUrl => session.baseUrl;
  String get token => session.token;
  String get hostname => session.hostname;
  bool get isVaultOpen => shellToken.isNotEmpty;

  HttpClient _client({required bool pinned}) {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 6;
    client.badCertificateCallback = (cert, host, port) {
      final fp = sha256Fingerprint(cert.der);
      lastFingerprint = fp;
      if (!pinned) return true; // discovery only reads /health
      return session.certPin.isEmpty ? _allowUnpinned : fp == session.certPin;
    };
    return client;
  }

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    url = url.replaceFirst(RegExp(r'^http://'), 'https://');
    if (!url.startsWith('https://')) url = 'https://$url';
    url = url.replaceFirst(RegExp(r'/+$'), '').replaceFirst(RegExp(r'/api/v1$'), '');
    final uri = Uri.tryParse(url);
    if (uri != null && !uri.hasPort) url = 'https://${uri.host}:${HyprTheme.defaultPort}';
    return url;
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    var uri = Uri.parse('${session.baseUrl}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final req = await _http.openUrl(method, uri).timeout(timeout);
        _headers(req);
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          req.headers.contentType = ContentType.json;
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final resp = await req.close().timeout(timeout);
        final text = await resp.transform(utf8.decoder).join().timeout(timeout);
        final decoded = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
        final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
        map['_status'] = resp.statusCode;
        if (resp.statusCode >= 400) map['ok'] = false;
        return map;
      } on HttpException catch (e) {
        // Stale HTTP/1.1 keep-alive socket closed by peer before response headers arrived: retry once on a fresh socket.
        if (attempt == 0 && e.message.toLowerCase().contains('connection closed')) {
          resetHttpClient(force: false);
          continue;
        }
        rethrow;
      } on HandshakeException {
        if (session.certPin.isNotEmpty && lastFingerprint.isNotEmpty && lastFingerprint != session.certPin) {
          throw CertificateMismatch(lastFingerprint);
        }
        rethrow;
      }
    }
    throw const HttpException('Request failed after retry');
  }

  void _headers(HttpClientRequest req) {
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (session.token.isNotEmpty) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${session.token}');
    if (shellToken.isNotEmpty) req.headers.set('X-Shell-Token', shellToken);
  }

  Future<Uint8List?> getBytes(String path, {Map<String, String>? query, Duration timeout = const Duration(seconds: 60)}) async {
    var uri = Uri.parse('${session.baseUrl}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    try {
      final req = await _http.getUrl(uri).timeout(timeout);
      _headers(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(timeout)) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on HandshakeException {
      return null;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  // ---------------------------------------------------------------- login
  /// Probes a host without trusting it yet; returns the health info and certificate fingerprint.
  static Future<DiscoveredHost?> probe(String baseUrl, {Duration timeout = const Duration(milliseconds: 900)}) async {
    final url = normalizeBaseUrl(baseUrl);
    if (url.isEmpty) return null;
    final api = HyprApiClient(StoredSession(baseUrl: url));
    final client = api._client(pinned: false)..connectionTimeout = timeout;
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse('$url/api/v1/health')).timeout(timeout);
      final resp = await req.close().timeout(timeout);
      final data = jsonDecode(await resp.transform(utf8.decoder).join().timeout(timeout));
      if (data is! Map || data['service'] != 'quickshell-ai-mobile-bridge') return null;
      final port = (data['port'] as num?)?.toInt() ?? Uri.parse(url).port;
      final extraIps = (data['ips'] is List) ? (data['ips'] as List).map((e) => e.toString().trim()).where((s) => s.isNotEmpty) : const <String>[];
      final allUrls = <String>[
        url,
        for (final ip in extraIps) normalizeBaseUrl('$ip:$port'),
      ];
      return DiscoveredHost(
        ip: Uri.parse(url).host,
        baseUrl: url,
        hostname: (data['hostname'] ?? '').toString(),
        username: (data['username'] ?? '').toString(),
        fingerprint: api.lastFingerprint,
        latencyMs: sw.elapsedMilliseconds,
        allUrls: allUrls.toSet().toList(),
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Broadcasts a lightweight UDP discovery packet on port 8766 and collects candidate URLs.
  /// Bridges reply within ~10 ms on the same LAN, even across subnets larger than /24.
  static Future<List<String>> udpDiscover({Duration timeout = const Duration(milliseconds: 550)}) async {
    final urls = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final discPort = HyprTheme.defaultPort + 1;
      final payload = utf8.encode('HYPRLINK_DISCOVER');

      final targets = <InternetAddress>{InternetAddress('255.255.255.255')};
      try {
        for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
          for (final addr in iface.addresses) {
            final p = addr.address.split('.');
            if (p.length == 4 && !addr.isLoopback) {
              targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
            }
          }
        }
      } catch (_) {}

      final sub = sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        try {
          final data = jsonDecode(utf8.decode(dg.data));
          if (data is! Map || data['service'] != 'quickshell-ai-mobile-bridge') return;
          final port = (data['port'] as num?)?.toInt() ?? HyprTheme.defaultPort;
          urls.add(normalizeBaseUrl('${dg.address.address}:$port'));
          if (data['ips'] is List) {
            for (final ip in data['ips'] as List) {
              final s = ip.toString().trim();
              if (s.isNotEmpty) urls.add(normalizeBaseUrl('$s:$port'));
            }
          }
        } catch (_) {}
      });

      for (final target in targets) {
        try {
          sock.send(payload, target, discPort);
        } catch (_) {}
      }
      await Future<void>.delayed(timeout);
      await sub.cancel();
    } catch (_) {
      // UDP broadcast blocked or unavailable on this interface
    } finally {
      sock?.close();
    }
    return urls.toList();
  }

  /// Multi-phase discovery:
  /// 1. Fast probe of remembered URLs, `<hostname>.local`, and instant UDP LAN broadcast.
  /// 2. Optional `/24` subnet scan fallback (needed on campus/enterprise Wi-Fi that drops broadcasts).
  static Future<List<DiscoveredHost>> scan({
    String? hint,
    Iterable<String> knownUrls = const [],
    String hostname = '',
    String? matchFingerprint,
    bool deepScan = true,
  }) async {
    final found = <String, DiscoveredHost>{};
    final probed = <String>{};

    Future<bool> probeBatch(Iterable<String> rawUrls, Duration timeout) async {
      final batch = <String>[];
      for (final raw in rawUrls) {
        final norm = normalizeBaseUrl(raw);
        if (norm.isNotEmpty && probed.add(norm)) batch.add(norm);
      }
      if (batch.isEmpty) return false;
      final results = await Future.wait(batch.map((u) => probe(u, timeout: timeout)));
      for (final host in results) {
        if (host == null) continue;
        found[host.baseUrl] = host;
        if (matchFingerprint != null && matchFingerprint.isNotEmpty && host.fingerprint == matchFingerprint) {
          return true;
        }
      }
      return false;
    }

    // Phase 1: remembered addresses + mDNS .local + instant UDP discovery
    final udpFuture = udpDiscover();
    final quickCandidates = <String>[
      if (hint != null && hint.trim().isNotEmpty) hint,
      ...knownUrls,
      if (hostname.trim().isNotEmpty) '${hostname.trim()}.local:${HyprTheme.defaultPort}',
    ];
    if (await probeBatch(quickCandidates, const Duration(milliseconds: 900))) {
      return found.values.toList()..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    }

    final udpUrls = await udpFuture;
    if (await probeBatch(udpUrls, const Duration(milliseconds: 900))) {
      return found.values.toList()..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    }

    if (!deepScan) {
      return found.values.toList()..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    }

    // Phase 2: /24 subnet scan on all active IPv4 interfaces
    final prefixes = <String>{};
    try {
      for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final addr in iface.addresses) {
          final p = addr.address.split('.');
          if (p.length == 4 && !addr.isLoopback) prefixes.add('${p[0]}.${p[1]}.${p[2]}');
        }
      }
    } catch (_) {}

    final ips = <String>[
      for (final p in prefixes)
        for (var i = 1; i < 255; i++) '$p.$i:${HyprTheme.defaultPort}',
    ];
    for (var i = 0; i < ips.length; i += 48) {
      final slice = ips.sublist(i, (i + 48).clamp(0, ips.length));
      if (await probeBatch(slice, const Duration(milliseconds: 550))) {
        break;
      }
    }
    return found.values.toList()..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
  }

  /// Searches for our already-signed-in desktop (verified by its pinned TLS certificate)
  /// across remembered URLs, UDP discovery, and optionally the current LAN subnet.
  /// If found on a new IP/Wi-Fi, seamlessly switches the endpoint without logging out.
  Future<DiscoveredHost?> findPinnedDesktop({bool deepScan = true}) async {
    if (session.certPin.isEmpty) return null;
    final hosts = await scan(
      hint: session.baseUrl,
      knownUrls: session.allKnownUrls,
      hostname: session.hostname,
      matchFingerprint: session.certPin,
      deepScan: deepScan,
    );
    final match = hosts.cast<DiscoveredHost?>().firstWhere(
          (h) => h != null && h.fingerprint == session.certPin,
          orElse: () => null,
        );
    if (match == null) return null;
    session = session.withActiveUrl(match.baseUrl, extraUrls: match.allUrls);
    if (match.hostname.isNotEmpty) {
      session = session.copyWith(hostname: match.hostname);
    }
    resetHttpClient();
    await SessionStore.save(session);
    return match;
  }

  /// Manually switches to a new IP/URL while staying signed in (verifies the pinned TLS cert).
  Future<Map<String, dynamic>> switchEndpoint(String rawUrl) async {
    final norm = normalizeBaseUrl(rawUrl);
    if (norm.isEmpty) return {'ok': false, 'error': 'Ungültige Adresse.'};
    final host = await probe(norm, timeout: const Duration(seconds: 3));
    if (host == null) return {'ok': false, 'error': 'Desktop unter $norm nicht erreichbar.'};
    if (session.certPin.isNotEmpty && host.fingerprint != session.certPin) {
      return {
        'ok': false,
        'error': 'Anderes Zertifikat – das ist ein anderer Desktop. Melde dich ab, um einen anderen Desktop zu verbinden.',
      };
    }
    session = session.withActiveUrl(host.baseUrl, extraUrls: host.allUrls);
    if (host.hostname.isNotEmpty) {
      session = session.copyWith(hostname: host.hostname);
    }
    resetHttpClient();
    await SessionStore.save(session);
    return {'ok': true, 'host': host};
  }

  /// Remembers additional LAN/VPN IPs reported by the desktop so future Wi-Fi switches roam instantly.
  Future<bool> learnServerIps(List<String> ips, int port) async {
    if (ips.isEmpty) return false;
    final extra = ips.map((ip) => normalizeBaseUrl('$ip:$port')).where((u) => u.isNotEmpty).toList();
    final before = session.allKnownUrls;
    final updated = session.withActiveUrl(session.baseUrl, extraUrls: extra);
    if (updated.allKnownUrls.length == before.length &&
        updated.allKnownUrls.every((u) => before.contains(u))) {
      return false;
    }
    session = updated;
    await SessionStore.save(session);
    return true;
  }

  /// Logs in with the Linux account. The certificate seen during this login gets pinned.
  Future<Map<String, dynamic>> login({
    required String baseUrl,
    required String username,
    required String password,
    required String expectedFingerprint,
    Iterable<String> extraUrls = const [],
  }) async {
    final norm = normalizeBaseUrl(baseUrl);
    session = session.withActiveUrl(norm, extraUrls: extraUrls).copyWith(username: username.trim(), token: '', certPin: '');
    resetHttpClient();
    _allowUnpinned = true;
    try {
      final res = await request('POST', '/api/v1/auth/login', body: {'username': username.trim(), 'password': password});
      if (res['ok'] == true && res['token'] != null) {
        if (expectedFingerprint.isNotEmpty && lastFingerprint != expectedFingerprint) {
          return {'ok': false, 'error': 'Zertifikat hat sich während der Anmeldung geändert.'};
        }
        session = session.withActiveUrl(norm, extraUrls: extraUrls).copyWith(
              token: res['token'].toString(),
              hostname: (res['hostname'] ?? '').toString(),
              certPin: lastFingerprint,
            );
        await SessionStore.save(session);
      }
      return res;
    } finally {
      _allowUnpinned = false;
    }
  }

  Future<void> logout({bool everywhere = false}) async {
    if (everywhere) {
      try {
        await request('POST', '/api/v1/auth/logout', body: {});
      } catch (_) {}
    }
    shellToken = '';
    session = session.copyWith(token: '', certPin: '');
    await SessionStore.save(session);
  }

  // ------------------------------------------------------------ assistant
  Future<HyprAiState> fetchStatus() async => HyprAiState.fromJson(await request('GET', '/api/v1/status'));

  Future<Map<String, dynamic>> fetchLive(Map<String, String> phone) =>
      request('GET', '/api/v1/live', query: phone, timeout: const Duration(seconds: 8));

  Future<Map<String, dynamic>> sendChat(String prompt, String sessionId) => request('POST', '/api/v1/chat',
      body: {'prompt': prompt, 'async': true, if (sessionId.isNotEmpty) 'session_id': sessionId});

  Future<HyprAiState> sessionAction(String action, {String? id, String? title}) async =>
      HyprAiState.fromJson(await request('POST', '/api/v1/sessions', body: {'action': action, 'id': ?id, 'title': ?title}));

  Future<List<ChatSessionInfo>> searchSessions(String q) async =>
      ChatSessionInfo.listFrom((await request('GET', '/api/v1/sessions', query: {'q': q}))['sessions']);

  Future<HyprAiState> updateConfig(Map<String, dynamic> patch) async =>
      HyprAiState.fromJson(await request('POST', '/api/v1/config', body: patch));

  Future<HyprAiState> syncModels() async =>
      HyprAiState.fromJson(await request('POST', '/api/v1/models/fetch', body: {}, timeout: const Duration(seconds: 50)));

  Future<List<Map<String, dynamic>>> fetchMemories() async => _maps((await request('GET', '/api/v1/memory'))['memories']);

  Future<void> saveMemory(String title, String content) => request('POST', '/api/v1/memory', body: {'title': title, 'content': content});

  Future<void> deleteMemory(String filename) => request('POST', '/api/v1/memory/delete', body: {'filename': filename});

  // ---------------------------------------------------------------- input
  Future<void> sendMouse({double dx = 0, double dy = 0, double scrollY = 0, String button = '', String action = 'click', double? normX, double? normY, String? output}) async {
    try {
      await request('POST', '/api/v1/input/mouse', timeout: const Duration(seconds: 3), body: {
        if (dx != 0) 'dx': dx,
        if (dy != 0) 'dy': dy,
        if (scrollY != 0) 'scroll_y': scrollY,
        if (button.isNotEmpty) ...{'button': button, 'action': action},
        'norm_x': ?normX,
        'norm_y': ?normY,
        'output': ?output,
      });
    } catch (_) {}
  }

  Future<void> sendKeyboard({String? text, String? key, List<String> mods = const [], bool enter = false}) async {
    try {
      await request('POST', '/api/v1/input/keyboard', timeout: const Duration(seconds: 5), body: {
        if (text != null && text.isNotEmpty) 'text': text,
        if (key != null && key.isNotEmpty) 'key': key,
        if (mods.isNotEmpty) 'mods': mods,
        if (enter) 'enter': true,
      });
    } catch (_) {}
  }

  // ---------------------------------------------------- files & clipboard
  Future<Map<String, dynamic>> listFiles([String? dir]) =>
      request('GET', '/api/v1/files', query: (dir != null && dir.isNotEmpty) ? {'dir': dir} : null);

  Future<Map<String, dynamic>> uploadFile(String name, Uint8List bytes, {bool open = false}) => request('POST', '/api/v1/files/upload',
      body: {'filename': name, 'data_base64': base64Encode(bytes), 'open': open}, timeout: const Duration(seconds: 90));

  Future<Uint8List?> downloadFile(String path) => getBytes('/api/v1/files/download', query: {'path': path});

  Future<Uint8List?> downloadPushedFile(String id) => getBytes('/api/v1/push/file', query: {'id': id});

  Future<Map<String, dynamic>> openOnDesktop(String path) => request('POST', '/api/v1/files/open', body: {'path': path});

  Future<Map<String, dynamic>> shareToDesktop({String? text, String? subject, String? filename, Uint8List? bytes, bool open = true}) =>
      request('POST', '/api/v1/share', timeout: const Duration(seconds: 90), body: {
        'open_on_desktop': open,
        if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
        if (subject != null && subject.trim().isNotEmpty) 'subject': subject.trim(),
        'filename': ?filename,
        if (bytes != null) 'data_base64': base64Encode(bytes),
      });

  Future<Map<String, dynamic>> fetchClipboard() => request('GET', '/api/v1/clipboard');

  Future<Map<String, dynamic>> clipboardAction(String action, [String? id]) =>
      request('POST', '/api/v1/clipboard', body: {'action': action, 'id': ?id});

  Future<Map<String, dynamic>> sendClipboard(String text, {bool notify = false}) =>
      request('POST', '/api/v1/clipboard', body: {'text': text, 'notify': notify});

  Future<Map<String, dynamic>> sendClipboardMedia(String filename, String mime, Uint8List bytes, {bool notify = false}) =>
      request('POST', '/api/v1/clipboard', timeout: const Duration(seconds: 60), body: {
        'filename': filename,
        'mime': mime,
        'data_base64': base64Encode(bytes),
        'notify': notify,
      });

  Future<Uint8List?> downloadClipboardMedia(String mediaId) =>
      getBytes('/api/v1/clipboard/media', query: {'id': mediaId}, timeout: const Duration(seconds: 30));

  // ------------------------------------------------------------- desktop
  Future<Map<String, dynamic>> desktopAction(String action) async {
    final res = await request('POST', '/api/v1/desktop/action', body: {'action': action});
    if (res['theme'] is Map) HyprTheme.applyServerPalette(Map<String, dynamic>.from(res['theme'] as Map));
    return res;
  }

  Future<Map<String, dynamic>> fetchMedia() => request('GET', '/api/v1/media', timeout: const Duration(seconds: 5));

  Future<Map<String, dynamic>> controlMedia({int? volume, String? action, double? position}) =>
      request('POST', '/api/v1/media', body: {'volume': ?volume, 'position': ?position, if (action != null && action.isNotEmpty) 'action': action});

  Future<Uint8List?> mediaArt(String key) => getBytes('/api/v1/media/art', query: {'k': key}, timeout: const Duration(seconds: 10));

  Future<int> fetchBrightness() async => ((await request('GET', '/api/v1/display'))['brightness'] as num?)?.toInt() ?? -1;

  Future<void> setBrightness(int value) => request('POST', '/api/v1/display', body: {'brightness': value});

  Future<Map<String, dynamic>> fetchWindows() => request('GET', '/api/v1/windows');

  Future<Map<String, dynamic>> windowAction(String action, {String? address, int? workspace, int? pid}) =>
      request('POST', '/api/v1/windows/action', body: {'action': action, 'address': ?address, 'workspace': ?workspace, 'pid': ?pid});

  Future<Map<String, dynamic>> fetchSystem() => request('GET', '/api/v1/system');

  Future<Map<String, dynamic>> launchPhoneScrcpy({String package = '', String appName = ''}) =>
      request('POST', '/api/v1/phone/scrcpy', body: {'package': package, 'app_name': appName});

  Future<List<Map<String, dynamic>>> fetchMacros() async => _maps((await request('GET', '/api/v1/macros'))['macros']);

  Future<List<Map<String, dynamic>>> saveMacro(Map<String, dynamic> macro) async =>
      _maps((await request('POST', '/api/v1/macros', body: {'action': 'save', ...macro}))['macros']);

  Future<List<Map<String, dynamic>>> deleteMacro(String id) async =>
      _maps((await request('POST', '/api/v1/macros', body: {'action': 'delete', 'id': id}))['macros']);

  /// [output]: monitor name, 'focused' or null for the whole desktop. Lower [quality] = smaller frames.
  Future<Uint8List?> screenshot({String? output, int quality = 75}) => getBytes('/api/v1/screenshot.jpg',
      query: {'q': '$quality', 'output': ?output}, timeout: const Duration(seconds: 15));

  static int _indexOfSeq(Uint8List data, int start, List<int> seq) {
    final limit = data.length - seq.length;
    for (var i = start; i <= limit; i++) {
      var match = true;
      for (var j = 0; j < seq.length; j++) {
        if (data[i + j] != seq[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  /// Low-latency MJPEG stream (/api/v1/screen/stream). Yields complete JPEG frames
  /// over a single persistent HTTPS connection without per-frame HTTP overhead.
  Stream<Uint8List> screenStream({
    String? output,
    int quality = 55,
    double scale = 0.75,
    int fps = 15,
  }) async* {
    final client = _client(pinned: true);
    try {
      final query = <String, String>{
        'q': '$quality',
        'scale': scale.toStringAsFixed(2),
        'fps': '$fps',
        if (output != null && output.isNotEmpty) 'output': output,
      };
      final uri = Uri.parse('${session.baseUrl}/api/v1/screen/stream').replace(queryParameters: query);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      _headers(req);
      final resp = await req.close().timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return;
      }

      final buf = BytesBuilder(copy: false);
      var data = Uint8List(0);
      var offset = 0;

      await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
        if (offset == 0 && data.isEmpty) {
          buf.add(chunk);
        } else {
          final rem = data.length - offset;
          if (rem > 0) buf.add(Uint8List.sublistView(data, offset));
          buf.add(chunk);
          offset = 0;
        }
        data = buf.takeBytes();

        while (true) {
          final headerEnd = _indexOfSeq(data, offset, const [13, 10, 13, 10]);
          if (headerEnd < 0) break;
          final headerStr = ascii.decode(Uint8List.sublistView(data, offset, headerEnd), allowInvalid: true);
          final lenMatch = RegExp(r'content-length:\s*(\d+)', caseSensitive: false).firstMatch(headerStr);
          if (lenMatch == null) {
            offset = headerEnd + 4;
            continue;
          }
          final frameLen = int.tryParse(lenMatch.group(1) ?? '') ?? 0;
          final bodyStart = headerEnd + 4;
          final bodyEnd = bodyStart + frameLen;
          if (frameLen <= 0 || frameLen > 16 * 1024 * 1024) {
            offset = bodyStart;
            continue;
          }
          if (bodyEnd > data.length) break;
          yield Uint8List.fromList(Uint8List.sublistView(data, bodyStart, bodyEnd));
          offset = bodyEnd;
          if (offset + 2 <= data.length && data[offset] == 13 && data[offset + 1] == 10) {
            offset += 2;
          }
        }
        if (offset >= data.length) {
          data = Uint8List(0);
          offset = 0;
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  // --------------------------------------------------------------- vault
  Future<Map<String, dynamic>> shellState() => request('GET', '/api/v1/shell/state');

  /// Asks the desktop to trust this phone's public key; the user confirms the code there.
  Future<Map<String, dynamic>> requestPairing(String name, String publicKey) =>
      request('POST', '/api/v1/pair/request', body: {'name': name, 'public_key': publicKey});

  Future<Map<String, dynamic>> pairStatus(String requestId) => request('GET', '/api/v1/pair/status', query: {'id': requestId});

  Future<Map<String, dynamic>> vaultChallenge(String deviceId) => request('POST', '/api/v1/vault/challenge', body: {'device_id': deviceId});

  Future<Map<String, dynamic>> unlockVault(String deviceId, String challengeId, String signature) async {
    final res = await request('POST', '/api/v1/shell/unlock', body: {'device_id': deviceId, 'challenge_id': challengeId, 'signature': signature});
    if (res['ok'] == true) shellToken = res['shell_token'].toString();
    return res;
  }

  Future<void> revokeVaultDevice(String deviceId) async {
    try {
      await request('POST', '/api/v1/vault/revoke', body: {'device_id': deviceId});
    } catch (_) {}
  }

  Future<void> lockVault() async {
    try {
      await request('POST', '/api/v1/shell/lock', body: {});
    } catch (_) {}
    shellToken = '';
  }

  // ------------------------------------------------------------- terminal
  Future<Map<String, dynamic>> terminalOpen(int cols, int rows, String id) =>
      request('POST', '/api/v1/term/open', body: {'cols': cols, 'rows': rows, if (id.isNotEmpty) 'id': id});

  Future<Map<String, dynamic>> terminalInput(String id, String data) => request('POST', '/api/v1/term/input', body: {'id': id, 'data': data});

  Future<Map<String, dynamic>> terminalResize(String id, int cols, int rows) =>
      request('POST', '/api/v1/term/resize', body: {'id': id, 'cols': cols, 'rows': rows});

  Future<Map<String, dynamic>> terminalClose(String id) => request('POST', '/api/v1/term/close', body: {'id': id});

  /// Server-sent events of a terminal: {'o': offset, 'd': base64} chunks, {'exit': code} at the end,
  /// or {'error': status} when the stream is refused. Uses its own connection (it stays open).
  Stream<Map<String, dynamic>> terminalStream(String id, int offset) async* {
    final client = _client(pinned: true);
    try {
      final req = await client.getUrl(Uri.parse('${session.baseUrl}/api/v1/term/stream').replace(queryParameters: {'id': id, 'offset': '$offset'}));
      _headers(req);
      final resp = await req.close();
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        yield {'error': resp.statusCode};
        return;
      }
      await for (final line in resp.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.startsWith('data: ')) yield Map<String, dynamic>.from(jsonDecode(line.substring(6)) as Map);
      }
    } finally {
      client.close(force: true);
    }
  }
}
