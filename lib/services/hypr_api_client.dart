import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../l10n/l10n.dart';
import '../models/hypr_models.dart';
import '../theme/hypr_theme.dart';
import 'compat.dart';
import 'device_key.dart';
import 'host_discovery.dart';
import 'mjpeg_parser.dart';
import 'native.dart';
import 'session_store.dart';
import 'sha256.dart';

export '../models/hypr_models.dart';

/// Strictly TLS-pinned HTTPS client for hyprlink-desktop.
///
/// The desktop's self-signed EC P-256 certificate SHA-256 fingerprint is obtained out-of-band
/// from the desktop's pairing QR code — no blind TOFU certificates and no Linux passwords.
class HyprApiClient {
  static const int _maxJsonBytes = 8 * 1024 * 1024;
  static const int _maxDownloadBytes = 64 * 1024 * 1024;

  StoredSession session;
  String shellToken = '';

  /// Called when the PC no longer accepts [shellToken]: it locks by itself after a while without use.
  void Function()? onVaultLocked;
  String lastFingerprint = '';
  Uint8List lastCertDer = Uint8List(0);
  late HttpClient _http = _client();

  HyprApiClient(this.session, {this.saves = true});

  /// Whether [session] is the one of the PC in use. An answer of the PC that was in use before must
  /// not bring it back, and a new PC takes over only after it was paired.
  bool saves;

  Future<void> _save() async {
    if (saves) await SessionStore.save(session);
  }

  /// Drops pooled sockets (essential after switching Wi-Fi/VPN networks so stale TCP
  /// keep-alives don't stall new requests). By default keeps any in-flight request alive.
  void resetHttpClient({bool force = false}) {
    try {
      _http.close(force: force);
    } catch (_) {}
    _http = _client();
  }

  String get baseUrl => session.baseUrl;
  String get token => session.token;
  String get hostname => session.hostname;
  bool get isVaultOpen => shellToken.isNotEmpty;

  HttpClient _client() {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 6;
    client.badCertificateCallback = (cert, host, port) {
      final fp = sha256Fingerprint(cert.der);
      lastFingerprint = fp;
      // Strictly reject any unpinned or mismatched TLS certificate.
      final matched = session.certPin.isNotEmpty && fp == session.certPin;
      if (matched) {
        lastCertDer = Uint8List.fromList(cert.der);
      }
      return matched;
    };
    return client;
  }

  static String normalizeBaseUrl(String raw) => HostDiscovery.normalizeBaseUrl(raw);

  static Future<DiscoveredHost?> probe(String baseUrl, {Duration timeout = const Duration(milliseconds: 900)}) =>
      HostDiscovery.probe(baseUrl, timeout: timeout);

  static Future<List<String>> udpDiscover({Duration timeout = const Duration(milliseconds: 550)}) =>
      HostDiscovery.udpDiscover(timeout: timeout);

  static Future<List<DiscoveredHost>> scan({
    String? hint,
    Iterable<String> knownUrls = const [],
    String hostname = '',
    String? matchFingerprint,
    bool deepScan = true,
  }) =>
      HostDiscovery.scan(
        hint: hint,
        knownUrls: knownUrls,
        hostname: hostname,
        matchFingerprint: matchFingerprint,
        deepScan: deepScan,
      );

  void _requirePinnedHttps(Uri uri) {
    if (uri.scheme != 'https') {
      throw const HttpException('Refusing non-HTTPS HyprLink connection');
    }
    if (session.certPin.trim().isEmpty) {
      throw const CertificateMismatch('');
    }
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    var uri = Uri.parse('${session.baseUrl}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    _requirePinnedHttps(uri);
    final vaultToken = shellToken;
    for (var attempt = 0; attempt < 2; attempt++) {
      lastFingerprint = '';
      try {
        final req = await _http.openUrl(method, uri).timeout(timeout);
        req.followRedirects = false;
        _headers(req, extraHeaders);
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          req.headers.contentType = ContentType.json;
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final resp = await req.close().timeout(timeout);
        if (resp.statusCode >= 300 && resp.statusCode < 400) {
          await resp.drain<void>();
          return {'ok': false, '_status': resp.statusCode, 'error': tr('Unexpected answer from the PC')};
        }
        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in resp.timeout(timeout)) {
          total += chunk.length;
          if (total > _maxJsonBytes) {
            throw const HttpException('Response body exceeds size limit');
          }
          builder.add(chunk);
        }
        final text = utf8.decode(builder.takeBytes(), allowMalformed: true);
        final decoded = text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
        final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
        map['_status'] = resp.statusCode;
        if (resp.statusCode >= 400) map['ok'] = false;
        checkVault(vaultToken, map);
        return map;
      } on HttpException catch (e) {
        // Stale HTTP/1.1 keep-alive socket closed by peer before response headers arrived: retry once.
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

  /// True when the PC refused a request because it is locked.
  static bool isLocked(Map<String, dynamic> res) =>
      res['_status'] == 403 && (res['requires_vault'] == true || res['requires_2fa'] == true);

  /// Notices from any answer that the PC has locked itself. [sentToken] is the token of that request:
  /// an answer to an old one must not lock what was unlocked in the meantime.
  @visibleForTesting
  void checkVault(String sentToken, Map<String, dynamic> res) {
    if (sentToken.isEmpty || sentToken != shellToken) return;
    if (isLocked(res) || res['vault_unlocked'] == false) onVaultLocked?.call();
  }

  void _headers(HttpClientRequest req, [Map<String, String>? extraHeaders]) {
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    // The PC answers in the language of this phone.
    req.headers.set(HttpHeaders.acceptLanguageHeader, L10n.language);
    if (session.token.isNotEmpty) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${session.token}');
    if (shellToken.isNotEmpty) {
      req.headers.set('X-Vault-Token', shellToken);
      req.headers.set('X-Shell-Token', shellToken);
    }
    if (extraHeaders != null) {
      extraHeaders.forEach((k, v) {
        if (v.isNotEmpty) req.headers.set(k, v);
      });
    }
  }

  Future<Uint8List?> getBytes(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    var uri = Uri.parse('${session.baseUrl}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    try {
      _requirePinnedHttps(uri);
      final req = await _http.getUrl(uri).timeout(timeout);
      req.followRedirects = false;
      _headers(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in resp.timeout(timeout)) {
        total += chunk.length;
        if (total > _maxDownloadBytes) return null;
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on CertificateMismatch {
      return null;
    } on HttpException {
      return null;
    } on HandshakeException {
      return null;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  // ------------------------------------------------------- roaming & login
  /// Searches for the already-signed-in desktop (verified by its pinned TLS certificate)
  /// across remembered URLs, UDP discovery, and optionally the current LAN subnet.
  Future<DiscoveredHost?> findPinnedDesktop({bool deepScan = true}) async {
    if (session.certPin.isEmpty) return null;
    final hosts = await HostDiscovery.scan(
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
    await _adoptHost(match);
    return match;
  }

  /// Manually switches to a new IP/URL while staying signed in (verifies the pinned TLS cert).
  Future<Map<String, dynamic>> switchEndpoint(String rawUrl) async {
    if (session.certPin.trim().isEmpty) {
      return {'ok': false, 'error': tr('The security certificate is missing. Pair this phone again.')};
    }
    final norm = normalizeBaseUrl(rawUrl);
    if (norm.isEmpty) return {'ok': false, 'error': tr('Invalid address.')};
    final host = await probe(norm, timeout: const Duration(seconds: 3));
    if (host == null) return {'ok': false, 'error': tr("Can't reach a PC at {address}.", {'address': norm})};
    if (host.fingerprint != session.certPin) {
      return {
        'ok': false,
        'error': tr('This is a different PC. Pair this phone with it first.'),
      };
    }
    await _adoptHost(host);
    return {'ok': true, 'host': host};
  }

  Future<void> _adoptHost(DiscoveredHost host) async {
    session = session.withActiveUrl(host.baseUrl, extraUrls: host.allUrls);
    if (host.hostname.isNotEmpty) {
      session = session.copyWith(hostname: host.hostname);
    }
    resetHttpClient();
    await _save();
  }

  /// Remembers additional LAN/VPN IPs reported by the desktop so future Wi-Fi switches roam instantly.
  Future<bool> learnServerIps(List<String> ips, int port) async {
    if (ips.isEmpty || port < 1 || port > 65535) return false;
    final extra = <String>[];
    for (final rawIp in ips) {
      final ip = rawIp.trim();
      if (!HostDiscovery.isAllowedLanIp(ip)) continue;
      final formatted = ip.contains(':') ? '[$ip]:$port' : '$ip:$port';
      final norm = normalizeBaseUrl(formatted);
      if (norm.isNotEmpty) extra.add(norm);
    }
    if (extra.isEmpty) return false;
    final before = session.allKnownUrls;
    final updated = session.withActiveUrl(session.baseUrl, extraUrls: extra);
    if (updated.allKnownUrls.length == before.length && updated.allKnownUrls.every(before.contains)) {
      return false;
    }
    session = updated;
    await _save();
    return true;
  }

  /// Submits a QR pairing request over strictly TLS-pinned HTTPS using the out-of-band QR fingerprint.
  Future<Map<String, dynamic>> submitQrPairing({
    required QrPairingPayload qr,
    required String deviceName,
    required String devicePublicKey,
    required String vaultPublicKey,
    required String deviceKeyHw,
    required String vaultKeyHw,
  }) async {
    for (final candidateUrl in qr.urls) {
      final norm = normalizeBaseUrl(candidateUrl);
      if (norm.isEmpty) continue;
      session = StoredSession(
        baseUrl: norm,
        knownUrls: qr.urls.map(normalizeBaseUrl).where((u) => u.isNotEmpty).toList(),
        hostname: qr.hostname,
        certPin: qr.fingerprint,
        slot: session.slot,
      );
      resetHttpClient(force: true);
      try {
        lastCertDer = Uint8List(0);
        final res = await request(
          'POST',
          '/api/v1/pair/complete',
          timeout: const Duration(seconds: 8),
          body: {
            'pair_token': qr.pairToken,
            'name': deviceName,
            'device_public_key': devicePublicKey,
            'vault_public_key': vaultPublicKey,
            'device_key_hw': deviceKeyHw,
            'vault_key_hw': vaultKeyHw,
            'signature_version': 2,
          },
        );
        if (res['ok'] == true) {
          if (lastCertDer.isEmpty || sha256Fingerprint(lastCertDer) != qr.fingerprint) {
            return {'ok': false, 'error': tr("Couldn't verify the PC. Try pairing again.")};
          }
          final localCode = computePairingSas(
            pairToken: qr.pairToken,
            devicePublicKeyDer: base64Decode(devicePublicKey),
            vaultPublicKeyDer: base64Decode(vaultPublicKey),
            certDer: lastCertDer,
          );
          final remoteCode = (res['code'] ?? '').toString().trim();
          // Fail closed: a desktop that omits the code is treated like a mismatch.
          if (remoteCode != localCode) {
            return {'ok': false, 'error': tr("The codes don't match. Pairing was stopped for your security.")};
          }
          res['code'] = localCode;
          res['verified_locally'] = true;
        }
        return res;
      } on CertificateMismatch {
        return {'ok': false, 'error': tr("This PC doesn't match the QR code. Pairing was stopped for your security.")};
      } catch (_) {
        // The next address may answer.
      }
    }
    return {'ok': false, 'error': tr("Can't reach the PC. Make sure both devices are on the same network.")};
  }

  /// Asks the PC to take a new Vault Key for this phone. [pollQrPairing] tells when it was allowed.
  Future<Map<String, dynamic>> submitVaultKey(GeneratedKeyPairSet keys) async {
    final res = await request('POST', '/api/v1/vault/key', body: {'vault_public_key': keys.vaultPublicKey, 'vault_key_hw': keys.vaultKeyHw});
    if (res['_status'] == 404) return {'ok': false, 'error': tr('For this, update HyprLink on the PC first. Or pair this phone again.')};
    if (res['ok'] != true) return res;
    if (sha256Fingerprint(lastCertDer) != session.certPin) return {'ok': false, 'error': tr("Couldn't verify the PC. Try pairing again.")};
    final code = computeRenewalSas(
      salt: '${res['salt']}',
      devicePublicKeyDer: base64Decode(keys.devicePublicKey),
      vaultPublicKeyDer: base64Decode(keys.vaultPublicKey),
      certDer: lastCertDer,
    );
    return res['code'] == code ? res : {'ok': false, 'error': tr("The codes don't match. Pairing was stopped for your security.")};
  }

  /// Whether this app and the PC fit together, which the PC also tells without a login. Null if it
  /// does not answer.
  Future<CompatProblem?> compatProblem() async {
    try {
      final phone = await Native.phoneStatus();
      final info = await request('GET', '/api/v1/health', timeout: const Duration(seconds: 5));
      return info['ok'] == true ? CompatProblem.of(info, appVersion: (phone['app_version'] ?? '').toString()) : null;
    } catch (_) {
      return null;
    }
  }

  /// Polls desktop approval status using the single-phone poll secret.
  Future<Map<String, dynamic>> pollQrPairing(String requestId, String pollSecret) async {
    final res = await request(
      'GET',
      '/api/v1/pair/status',
      query: {'id': requestId},
      extraHeaders: {'X-Pair-Secret': pollSecret},
      timeout: const Duration(seconds: 6),
    );
    if (res['status'] == 'approved' && res['token'] != null && res['token'].toString().isNotEmpty) {
      session = session.copyWith(
        token: res['token'].toString(),
        username: (res['username'] ?? session.username).toString(),
        hostname: (res['hostname'] ?? session.hostname).toString(),
      );
      await _save();
    }
    return res;
  }

  /// Re-authenticates a paired phone via its non-biometric Device Key challenge-response.
  Future<Map<String, dynamic>> authDeviceChallenge(String deviceId) =>
      request('POST', '/api/v1/auth/challenge', body: {'device_id': deviceId});

  Map<String, dynamic> _signed(String deviceId, Map<String, dynamic> challenge, String signature) => {
        'device_id': deviceId,
        'challenge_id': '${challenge['challenge_id']}',
        'signature': signature,
        'signature_version': DeviceKey.signatureVersion(challenge),
      };

  Future<Map<String, dynamic>> verifyDeviceChallenge(String deviceId, Map<String, dynamic> challenge, String signature) async {
    final res = await request(
      'POST',
      '/api/v1/auth/device',
      body: _signed(deviceId, challenge, signature),
    );
    if (res['ok'] == true && res['token'] != null) {
      session = session.copyWith(
        token: res['token'].toString(),
        username: (res['username'] ?? session.username).toString(),
        hostname: (res['hostname'] ?? session.hostname).toString(),
      );
      await _save();
    }
    return res;
  }

  Future<void> logout({bool everywhere = false, bool skipRemote = false}) async {
    if (!skipRemote && session.token.isNotEmpty) {
      try {
        await request('POST', '/api/v1/auth/logout', body: {'everywhere': everywhere}, timeout: const Duration(seconds: 5));
      } catch (_) {}
    }
    shellToken = '';
    session = session.copyWith(token: '', certPin: '');
    // Delete the encrypted session key first so a Keystore write failure can never leave a live token on disk.
    await SessionStore.clear();
    await SessionStore.save(session);
  }

  // ------------------------------------------------------------ assistant
  Future<Map<String, dynamic>> fetchLive(Map<String, String> phone) =>
      request('GET', '/api/v1/live', query: phone, timeout: const Duration(seconds: 8));

  Future<Map<String, dynamic>> confirmAiCommand(String id, String sha256, {required bool approved}) =>
      request('POST', '/api/v1/ai/confirm', body: {'id': id, 'sha256': sha256, 'approved': approved});

  Future<Map<String, dynamic>> sendChat(String prompt, String sessionId) => request('POST', '/api/v1/chat',
      body: {'prompt': prompt, 'async': true, if (sessionId.isNotEmpty) 'session_id': sessionId});

  Future<Map<String, dynamic>> sessionAction(String action, {String? id, String? title}) =>
      request('POST', '/api/v1/sessions', body: {'action': action, 'id': ?id, 'title': ?title});

  Future<List<ChatSessionInfo>> searchSessions(String q) async =>
      ChatSessionInfo.listFrom((await request('GET', '/api/v1/sessions', query: {'q': q}))['sessions']);

  Future<Map<String, dynamic>> updateConfig(Map<String, dynamic> patch) => request('POST', '/api/v1/config', body: patch);

  Future<Map<String, dynamic>> syncModels() =>
      request('POST', '/api/v1/models/fetch', body: {}, timeout: const Duration(seconds: 50));

  Future<List<Map<String, dynamic>>> fetchMemories() async => jsonMaps((await request('GET', '/api/v1/memory'))['memories']);

  /// Manual memory edits always require an unlocked Vault on the desktop (403 `requires_vault`).
  Future<Map<String, dynamic>> saveMemory(String title, String content) =>
      request('POST', '/api/v1/memory', body: {'title': title, 'content': content});

  Future<Map<String, dynamic>> deleteMemory(String filename) =>
      request('POST', '/api/v1/memory/delete', body: {'filename': filename});

  // ---------------------------------------------------------------- input
  Future<void> sendMouse({
    double dx = 0,
    double dy = 0,
    double scrollY = 0,
    double scrollX = 0,
    String button = '',
    String action = 'click',
    double? normX,
    double? normY,
    String? output,
  }) async {
    try {
      await request('POST', '/api/v1/input/mouse', timeout: const Duration(seconds: 3), body: {
        if (dx != 0) 'dx': dx,
        if (dy != 0) 'dy': dy,
        if (scrollY != 0) 'scroll_y': scrollY,
        if (scrollX != 0) 'scroll_x': scrollX,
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
  Future<Map<String, dynamic>> listFiles([String? dir, bool showHidden = false]) => request('GET', '/api/v1/files', query: {
        if (dir != null && dir.isNotEmpty) 'dir': dir,
        if (showHidden) 'hidden': '1',
      });

  Future<Map<String, dynamic>> openOnDesktop(String path) => request('POST', '/api/v1/files/open', body: {'path': path});

  /// Text and links. Files go through [Transfers].
  Future<Map<String, dynamic>> shareText(String text, {String subject = '', bool open = false}) => request('POST', '/api/v1/share', body: {
        'open_on_desktop': open,
        'text': text.trim(),
        if (subject.trim().isNotEmpty) 'subject': subject.trim(),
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

  Future<Map<String, dynamic>> controlMedia({int? volume, String? action, double? position}) => request(
      'POST', '/api/v1/media',
      body: {'volume': ?volume, 'position': ?position, if (action != null && action.isNotEmpty) 'action': action});

  Future<Uint8List?> mediaArt(String key) => getBytes('/api/v1/media/art', query: {'k': key}, timeout: const Duration(seconds: 10));

  Future<int> fetchBrightness() async => ((await request('GET', '/api/v1/display'))['brightness'] as num?)?.toInt() ?? -1;

  Future<void> setBrightness(int value) => request('POST', '/api/v1/display', body: {'brightness': value});

  Future<Map<String, dynamic>> fetchWindows() => request('GET', '/api/v1/windows');

  Future<Map<String, dynamic>> windowAction(String action, {String? address, int? workspace, int? pid}) =>
      request('POST', '/api/v1/windows/action', body: {'action': action, 'address': ?address, 'workspace': ?workspace, 'pid': ?pid});

  Future<Map<String, dynamic>> fetchSystem() => request('GET', '/api/v1/system');

  Future<Map<String, dynamic>> launchPhoneScrcpy({String package = '', String appName = ''}) =>
      request('POST', '/api/v1/phone/scrcpy', body: {'package': package, 'app_name': appName});

  Future<List<Map<String, dynamic>>> fetchMacros() async => jsonMaps((await request('GET', '/api/v1/macros'))['macros']);

  Future<List<Map<String, dynamic>>> saveMacro(Map<String, dynamic> macro) async =>
      jsonMaps((await request('POST', '/api/v1/macros', body: {'action': 'save', ...macro}))['macros']);

  Future<List<Map<String, dynamic>>> deleteMacro(String id) async =>
      jsonMaps((await request('POST', '/api/v1/macros', body: {'action': 'delete', 'id': id}))['macros']);

  /// [output]: monitor name, 'focused' or null for the whole desktop. Lower [quality] = smaller frames.
  Future<Uint8List?> screenshot({String? output, int quality = 75}) =>
      getBytes('/api/v1/screenshot.jpg', query: {'q': '$quality', 'output': ?output}, timeout: const Duration(seconds: 15));

  /// Low-latency MJPEG stream (/api/v1/screen/stream). Yields complete JPEG frames
  /// over a single persistent HTTPS connection without per-frame HTTP overhead.
  Stream<Uint8List> screenStream({
    String? output,
    int quality = 55,
    double scale = 0.75,
    int fps = 15,
  }) async* {
    final client = _client();
    try {
      final query = <String, String>{
        'q': '$quality',
        'scale': scale.toStringAsFixed(2),
        'fps': '$fps',
        if (output != null && output.isNotEmpty) 'output': output,
      };
      final uri = Uri.parse('${session.baseUrl}/api/v1/screen/stream').replace(queryParameters: query);
      _requirePinnedHttps(uri);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      req.followRedirects = false;
      _headers(req);
      final resp = await req.close().timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return;
      }
      yield* parseMjpegStream(resp.timeout(const Duration(seconds: 8)));
    } finally {
      client.close(force: true);
    }
  }

  // --------------------------------------------------------------- vault
  Future<Map<String, dynamic>> shellState() => request('GET', '/api/v1/vault/state');

  Future<Map<String, dynamic>> vaultChallenge(String deviceId) =>
      request('POST', '/api/v1/vault/challenge', body: {'device_id': deviceId});

  Future<Map<String, dynamic>> unlockVault(String deviceId, Map<String, dynamic> challenge, String signature) async {
    final res = await request('POST', '/api/v1/vault/unlock',
        body: _signed(deviceId, challenge, signature));
    if (res['ok'] == true) shellToken = (res['vault_token'] ?? res['shell_token'] ?? '').toString();
    return res;
  }

  Future<void> revokeVaultDevice(String deviceId) async {
    try {
      await request('POST', '/api/v1/vault/revoke', body: {'device_id': deviceId});
    } catch (_) {}
  }

  Future<void> lockVault() async {
    try {
      await request('POST', '/api/v1/vault/lock', body: {});
    } catch (_) {}
    shellToken = '';
  }

  // ------------------------------------------------------------- terminal
  Future<Map<String, dynamic>> terminalOpen(int cols, int rows, String id) =>
      request('POST', '/api/v1/term/open', body: {'cols': cols, 'rows': rows, if (id.isNotEmpty) 'id': id});

  Future<Map<String, dynamic>> terminalInput(String id, String data) =>
      request('POST', '/api/v1/term/input', body: {'id': id, 'data': data});

  Future<Map<String, dynamic>> terminalResize(String id, int cols, int rows) =>
      request('POST', '/api/v1/term/resize', body: {'id': id, 'cols': cols, 'rows': rows});

  Future<Map<String, dynamic>> terminalClose(String id) => request('POST', '/api/v1/term/close', body: {'id': id});

  /// Server-sent events of a terminal: {'o': offset, 'd': base64} chunks, {'exit': code} at the end,
  /// or {'error': status} when the stream is refused. Uses its own connection (it stays open).
  Stream<Map<String, dynamic>> terminalStream(String id, int offset) async* {
    final client = _client();
    try {
      final uri = Uri.parse('${session.baseUrl}/api/v1/term/stream').replace(queryParameters: {'id': id, 'offset': '$offset'});
      _requirePinnedHttps(uri);
      final req = await client.getUrl(uri);
      req.followRedirects = false;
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
