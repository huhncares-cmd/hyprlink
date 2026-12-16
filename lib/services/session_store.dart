import 'dart:convert';
import 'dart:io';

import 'native.dart';

/// Connection + login state, kept encrypted via the Android keystore.
class StoredSession {
  final String baseUrl;
  final List<String> knownUrls;
  final String username;
  final String hostname;
  final String token;
  final String certPin;

  const StoredSession({
    this.baseUrl = '',
    this.knownUrls = const [],
    this.username = '',
    this.hostname = '',
    this.token = '',
    this.certPin = '',
  });

  /// All remembered endpoints for this desktop (current active URL first, deduplicated).
  List<String> get allKnownUrls {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in [baseUrl, ...knownUrls]) {
      final u = raw.trim();
      if (u.isNotEmpty && seen.add(u)) out.add(u);
    }
    return out;
  }

  StoredSession copyWith({
    String? baseUrl,
    List<String>? knownUrls,
    String? username,
    String? hostname,
    String? token,
    String? certPin,
  }) {
    return StoredSession(
      baseUrl: baseUrl ?? this.baseUrl,
      knownUrls: knownUrls ?? this.knownUrls,
      username: username ?? this.username,
      hostname: hostname ?? this.hostname,
      token: token ?? this.token,
      certPin: certPin ?? this.certPin,
    );
  }

  /// Switches the active URL and remembers it alongside any additional LAN/VPN URLs (max 12).
  StoredSession withActiveUrl(String url, {Iterable<String> extraUrls = const []}) {
    final merged = <String>[];
    final seen = <String>{};
    for (final raw in [url, ...extraUrls, baseUrl, ...knownUrls]) {
      final u = raw.trim();
      if (u.isNotEmpty && seen.add(u)) merged.add(u);
      if (merged.length >= 12) break;
    }
    return copyWith(baseUrl: url.trim(), knownUrls: merged);
  }

  Map<String, dynamic> toJson() => {
        'base_url': baseUrl,
        'known_urls': allKnownUrls,
        'username': username,
        'hostname': hostname,
        'token': token,
        'cert_pin': certPin,
      };

  factory StoredSession.fromJson(Map<String, dynamic> j) {
    final base = (j['base_url'] ?? '').toString();
    final rawKnown = j['known_urls'];
    final known = <String>[
      if (base.isNotEmpty) base,
      if (rawKnown is List) ...rawKnown.map((e) => e.toString()).where((s) => s.isNotEmpty),
    ];
    final seen = <String>{};
    return StoredSession(
      baseUrl: base,
      knownUrls: [for (final u in known) if (seen.add(u)) u],
      username: (j['username'] ?? '').toString(),
      hostname: (j['hostname'] ?? '').toString(),
      token: (j['token'] ?? '').toString(),
      certPin: (j['cert_pin'] ?? '').toString(),
    );
  }
}

class SessionStore {
  SessionStore._();

  static const _key = 'session';
  static const _legacyFiles = [
    '/data/user/0/dev.matjeschk.hyprlink/files/hyprlink_session.json',
    '/data/user/0/dev.matjeschk.hyprlink/files/hyprlink_ssh_vault.json', // deleted, never read for keys
  ];

  static Future<StoredSession> load() async {
    final raw = await Native.secureGet(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final session = StoredSession.fromJson(json);
        if (json.containsKey('ssh_key')) await save(session); // drop SSH keys stored by older versions
        return session;
      } on FormatException {
        // fall through
      }
    }
    return _migrateLegacy();
  }

  static Future<void> save(StoredSession session) => Native.secureSet(_key, jsonEncode(session.toJson()));

  static Future<void> clear() => Native.secureSet(_key, null);

  /// Older versions kept the session as plain JSON files; they are read for host/user and deleted.
  static Future<StoredSession> _migrateLegacy() async {
    var merged = <String, dynamic>{};
    for (final path in _legacyFiles) {
      final f = File(path);
      try {
        if (await f.exists()) {
          final data = jsonDecode(await f.readAsString());
          if (data is Map) merged = {...merged, ...data.map((k, v) => MapEntry(k.toString(), v))};
          await f.delete();
        }
      } catch (_) {
        // unreadable leftovers are simply dropped
      }
    }
    // Old sessions used plain HTTP without a certificate pin: keep host/user, require a new login.
    final session = StoredSession(
      baseUrl: (merged['base_url'] ?? '').toString().replaceFirst('http://', 'https://'),
      username: (merged['username'] ?? '').toString(),
      hostname: (merged['hostname'] ?? '').toString(),
    );
    if (merged.isNotEmpty) await save(session);
    return session;
  }
}
