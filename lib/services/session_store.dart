import 'dart:convert';
import 'dart:io';

import 'native.dart';

/// Connection + login state, kept encrypted via the Android keystore.
class StoredSession {
  final String baseUrl;
  final String username;
  final String hostname;
  final String token;
  final String certPin;

  const StoredSession({
    this.baseUrl = '',
    this.username = '',
    this.hostname = '',
    this.token = '',
    this.certPin = '',
  });

  StoredSession copyWith({String? baseUrl, String? username, String? hostname, String? token, String? certPin}) {
    return StoredSession(
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      hostname: hostname ?? this.hostname,
      token: token ?? this.token,
      certPin: certPin ?? this.certPin,
    );
  }

  Map<String, String> toJson() => {
        'base_url': baseUrl,
        'username': username,
        'hostname': hostname,
        'token': token,
        'cert_pin': certPin,
      };

  factory StoredSession.fromJson(Map<String, dynamic> j) => StoredSession(
        baseUrl: (j['base_url'] ?? '').toString(),
        username: (j['username'] ?? '').toString(),
        hostname: (j['hostname'] ?? '').toString(),
        token: (j['token'] ?? '').toString(),
        certPin: (j['cert_pin'] ?? '').toString(),
      );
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
