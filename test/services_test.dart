import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/device_key.dart';
import 'package:hyprlink/services/host_discovery.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/mjpeg_parser.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/services/sha256.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HostDiscovery.normalizeBaseUrl & LAN IP filter', () {
    test('normalizes bare IPs, case-insensitive http URLs, IPv6 literals, and strips paths/userinfo', () {
      expect(HostDiscovery.normalizeBaseUrl('192.168.1.20'), 'https://192.168.1.20:8765');
      expect(HostDiscovery.normalizeBaseUrl('http://10.0.0.5:9000/'), 'https://10.0.0.5:9000');
      expect(HostDiscovery.normalizeBaseUrl('HTTP://10.0.0.5:9000/api/v1?x=1#frag'), 'https://10.0.0.5:9000');
      expect(HostDiscovery.normalizeBaseUrl('https://user:pass@192.168.1.20:8765/foo'), 'https://192.168.1.20:8765');
      expect(HostDiscovery.normalizeBaseUrl('https://host.local:8765/api/v1'), 'https://host.local:8765');
      expect(HostDiscovery.normalizeBaseUrl('[fd00::1]'), 'https://[fd00::1]:8765');
      expect(HostDiscovery.normalizeBaseUrl('https://'), '');
      expect(HostDiscovery.normalizeBaseUrl('   '), '');
    });

    test('accepts only private/local LAN IP literals and rejects public or loopback addresses', () {
      expect(HostDiscovery.isAllowedLanIp('192.168.1.50'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('10.0.0.5'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('172.16.0.1'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('100.64.10.2'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('169.254.1.2'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('fe80::1'), isTrue);
      expect(HostDiscovery.isAllowedLanIp('fd12:3456::1'), isTrue);

      expect(HostDiscovery.isAllowedLanIp('8.8.8.8'), isFalse);
      expect(HostDiscovery.isAllowedLanIp('127.0.0.1'), isFalse);
      expect(HostDiscovery.isAllowedLanIp('172.32.0.1'), isFalse);
      expect(HostDiscovery.isAllowedLanIp('evil.example.com'), isFalse);
      expect(HostDiscovery.isAllowedLanIp(''), isFalse);
    });
  });

  group('SHA-256 & independent pairing SAS derivation', () {
    test('matches FIPS 180-4 known answer vectors', () {
      expect(
        sha256Fingerprint(utf8.encode('abc')).replaceAll(':', '').toLowerCase(),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        sha256Fingerprint(const []).replaceAll(':', '').toLowerCase(),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('a new Vault Key gets the same code on both sides', () {
      Uint8List bytes(List<int> b) => Uint8List.fromList(b);
      // Mirrors test_renewal_sas_deterministic_vector there
      expect(computeRenewalSas(salt: 'test-salt', devicePublicKeyDer: bytes([1, 2, 3, 4]), vaultPublicKeyDer: bytes([5, 6, 7, 8]), certDer: bytes([9, 10, 11, 12])), '446 368');
    });

    test('derives exact cross-platform 6-digit SAS matching Python desktop', () {
      // Mirrors test_pairing_sas_deterministic_vector in hyprlink-desktop/tests/test_security_regression.py
      final sas = computePairingSas(
        pairToken: 'test-pair-token-v2',
        devicePublicKeyDer: Uint8List.fromList([0x01, 0x02, 0x03, 0x04]),
        vaultPublicKeyDer: Uint8List.fromList([0x05, 0x06, 0x07, 0x08]),
        certDer: Uint8List.fromList([0x09, 0x0a, 0x0b, 0x0c]),
      );
      expect(sas, '855 056');

      // Any single-byte modification in token, device key, vault key, or cert MUST alter the SAS
      expect(
        computePairingSas(
          pairToken: 'test-pair-token-v3',
          devicePublicKeyDer: Uint8List.fromList([0x01, 0x02, 0x03, 0x04]),
          vaultPublicKeyDer: Uint8List.fromList([0x05, 0x06, 0x07, 0x08]),
          certDer: Uint8List.fromList([0x09, 0x0a, 0x0b, 0x0c]),
        ),
        isNot(sas),
      );
      expect(
        computePairingSas(
          pairToken: 'test-pair-token-v2',
          devicePublicKeyDer: Uint8List.fromList([0x01, 0x02, 0x03, 0x05]),
          vaultPublicKeyDer: Uint8List.fromList([0x05, 0x06, 0x07, 0x08]),
          certDer: Uint8List.fromList([0x09, 0x0a, 0x0b, 0x0c]),
        ),
        isNot(sas),
      );
      expect(
        computePairingSas(
          pairToken: 'test-pair-token-v2',
          devicePublicKeyDer: Uint8List.fromList([0x01, 0x02, 0x03, 0x04]),
          vaultPublicKeyDer: Uint8List.fromList([0x05, 0x06, 0x07, 0x09]),
          certDer: Uint8List.fromList([0x09, 0x0a, 0x0b, 0x0c]),
        ),
        isNot(sas),
      );
      expect(
        computePairingSas(
          pairToken: 'test-pair-token-v2',
          devicePublicKeyDer: Uint8List.fromList([0x01, 0x02, 0x03, 0x04]),
          vaultPublicKeyDer: Uint8List.fromList([0x05, 0x06, 0x07, 0x08]),
          certDer: Uint8List.fromList([0x09, 0x0a, 0x0b, 0x0d]),
        ),
        isNot(sas),
      );
    });
  });

  group('parseMjpegStream', () {
    test('extracts multiple complete JPEG frames split across arbitrary chunks', () async {
      final frame1 = Uint8List.fromList([0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9]);
      final frame2 = Uint8List.fromList([0xFF, 0xD8, 0xAA, 0xBB, 0xCC, 0xFF, 0xD9]);
      final payload = BytesBuilder()
        ..add(ascii.encode('--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame1.length}\r\n\r\n'))
        ..add(frame1)
        ..add(ascii.encode('\r\n--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame2.length}\r\n\r\n'))
        ..add(frame2)
        ..add(ascii.encode('\r\n'));

      final bytes = payload.takeBytes();
      final chunks = <List<int>>[];
      for (var i = 0; i < bytes.length; i += 7) {
        chunks.add(bytes.sublist(i, (i + 7).clamp(0, bytes.length)));
      }

      final frames = await parseMjpegStream(Stream<List<int>>.fromIterable(chunks)).toList();
      expect(frames, hasLength(2));
      expect(frames[0], equals(frame1));
      expect(frames[1], equals(frame2));
    });

    test('rejects streams with oversized unterminated headers', () async {
      final oversized = Uint8List(70 * 1024)..fillRange(0, 70 * 1024, 0x41);
      await expectLater(
        parseMjpegStream(Stream<List<int>>.value(oversized)).toList(),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('HyprAiState models', () {
    test('parses config, history, steps, and sessions safely with conservative defaults', () {
      final state = HyprAiState.fromJson({
        'busy': true,
        'config': {'provider': 'gemini', 'model': 'gemini-2.5-pro', 'screen_context': false},
        'session': {'id': 'abc', 'title': 'Debug session'},
        'sessions': [
          {'id': 'abc', 'title': 'Debug session', 'updated': 1234.5, 'preview': 'hi'},
          {'id': '', 'title': 'ignored'},
        ],
        'history': [
          {
            'role': 'user',
            'text': 'hello',
            'steps': [
              {'type': 'tool', 'title': 'Run command', 'detail': 'uname -a'}
            ],
          }
        ],
      });

      expect(state.busy, isTrue);
      expect(state.provider, 'gemini');
      expect(state.model, 'gemini-2.5-pro');
      expect(state.screenContext, isFalse);
      expect(state.attachScreenshot, isFalse);
      expect(state.systemActions, isFalse);
      expect(state.memoryWrites, isFalse);
      expect(state.sessions, hasLength(1));
      expect(state.history.single.isUser, isTrue);
      expect(state.history.single.steps.single.title, 'Run command');
    });
  });

  group('QR pairing payload & AI command confirmation parsing', () {
    test('parses valid v2 QR URI and rejects malformed or unpinned URIs', () {
      const fp64 = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const uri = 'hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&h=test-desktop&u=https%3A%2F%2F192.168.1.20%3A8765';
      final parsed = QrPairingPayload.tryParse(uri);
      expect(parsed, isNotNull);
      expect(parsed!.version, 2);
      expect(parsed.hostname, 'test-desktop');
      expect(parsed.urls, ['https://192.168.1.20:8765']);
      expect(parsed.fingerprint.split(':'), hasLength(32));

      // Rejects missing/short fingerprint, non-https URLs, wrong version, and URLs with userinfo/paths
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=1&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=short&fp=$fp64&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=bad&u=https://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&u=http://1.2.3.4:8765'), isNull);
      expect(QrPairingPayload.tryParse('hyprlink://pair?v=2&t=abcdefghijklmnopqrstuvwxyz1234&fp=$fp64&u=https://user@1.2.3.4:8765/path'), isNull);
    });

    test('parses pending AI command confirmation safely', () {
      final p = PendingCommandConfirmation.fromJson({
        'id': 'req123',
        'description': 'Check kernel',
        'command': 'uname -a',
        'sha256': 'deadbeef',
        'expires_at': 1234567890,
      });
      expect(p, isNotNull);
      expect(p!.command, 'uname -a');
      expect(PendingCommandConfirmation.fromJson({'id': 'only-id'}), isNull);
      expect(PendingCommandConfirmation.fromJson(null), isNull);
    });
  });

  group('DeviceKeyStatus hardware detection labels', () {
    test('maps Keystore hardware security levels accurately', () {
      expect(const DeviceKeyStatus(vaultKeyHw: 'strongbox').securityBadge, 'Security chip (StrongBox)');
      expect(const DeviceKeyStatus(vaultKeyHw: 'trusted_environment').securityBadge, 'Secure hardware (TEE)');
      expect(const DeviceKeyStatus(vaultKeyHw: 'tee').securityBadge, 'Secure hardware (TEE)');
      expect(const DeviceKeyStatus(vaultKeyHw: 'software').securityBadge, 'Software only');
      expect(const DeviceKeyStatus(vaultKeyHw: 'unknown').securityBadge, '');
    });
  });

  group('StoredSession URL roaming & clearing', () {
    test('deduplicates active and known URLs and clears credentials cleanly', () {
      const s = StoredSession(
        baseUrl: 'https://192.168.1.10:8765',
        knownUrls: ['https://10.0.0.2:8765', 'https://192.168.1.10:8765'],
        token: 'hl_dev_secret',
        certPin: 'AA:BB:CC',
        hostname: 'test-desktop',
      );
      expect(s.allKnownUrls, ['https://192.168.1.10:8765', 'https://10.0.0.2:8765']);

      final roamed = s.withActiveUrl('https://100.64.0.5:8765', extraUrls: ['https://10.0.0.2:8765']);
      expect(roamed.baseUrl, 'https://100.64.0.5:8765');
      expect(roamed.allKnownUrls.first, 'https://100.64.0.5:8765');
      expect(roamed.allKnownUrls, contains('https://192.168.1.10:8765'));

      final cleared = roamed.copyWith(token: '', certPin: '');
      expect(cleared.token, isEmpty);
      expect(cleared.certPin, isEmpty);
      expect(cleared.hostname, 'test-desktop');
    });
  });

  group('AppState granular Vault, Strict Vault & module visibility', () {
    test('enforces granular Vault modules and global Strict Vault override', () {
      final api = HyprApiClient(const StoredSession(baseUrl: 'https://127.0.0.1:8765', token: 'hl_dev_x', certPin: 'AA'));
      final state = AppState(api, onSessionLost: () {});
      addTearDown(state.dispose);

      state.modules = {'trackpad': true, 'clipboard': true, 'files': true, 'terminal': true, 'media': false};
      state.vaultModules = {'clipboard': true, 'files': true, 'trackpad': false};
      state.strictVault = false;
      state.vaultOpen = false;

      expect(state.moduleEnabled('media'), isFalse);
      expect(state.moduleVaultLocked('trackpad'), isFalse);
      expect(state.moduleVaultLocked('clipboard'), isTrue);
      expect(state.moduleVaultLocked('media'), isFalse); // disabled module isn't merely Vault-locked

      // Strict Vault overrides ALL individual module settings
      state.strictVault = true;
      expect(state.strictLocked, isTrue);
      expect(state.moduleRequiresVault('trackpad'), isTrue);
      expect(state.moduleVaultLocked('trackpad'), isTrue);

      // Unlocking Vault clears module locks; locking clears api.shellToken
      api.shellToken = 'hl_vlt_test';
      state.setVault(true);
      expect(state.vaultOpen, isTrue);
      expect(state.strictLocked, isFalse);
      expect(state.moduleVaultLocked('trackpad'), isFalse);

      state.setVault(false);
      expect(state.vaultOpen, isFalse);
      expect(api.shellToken, isEmpty);
      expect(state.moduleVaultLocked('trackpad'), isTrue);
    });

    test('hides tabs automatically when all of their modules are disabled on desktop', () {
      final api = HyprApiClient(const StoredSession());
      final state = AppState(api, onSessionLost: () {});
      addTearDown(state.dispose);

      state.modules = {
        'trackpad': false,
        'keyboard': false,
        'macropad': false,
        'workspaces': false,
        'media': false,
        'clipboard': false,
        'files': false,
        'terminal': false,
        'quick_actions': false,
        'scrcpy': false,
        'notifications': false,
        'screen': false,
        'windows': false,
      };
      state.aiEnabled = false;

      expect(state.showControlTab, isFalse);
      expect(state.showFilesTab, isFalse);
      expect(state.showPcTab, isFalse);

      state.modules = {...state.modules, 'clipboard': true};
      expect(state.showFilesTab, isTrue);
      expect(state.showControlTab, isFalse);
    });

    test('parses has_theme_toggle & allow_local_only_notifications capabilities and handles first clipboard seq=1', () async {
      final api = HyprApiClient(const StoredSession());
      final state = AppState(api, onSessionLost: () {});
      addTearDown(state.dispose);

      expect(state.hasThemeToggle, isFalse);
      expect(state.allowLocalOnlyNotifications, isFalse);

      state.applyCapabilitiesForTest({
        'capabilities': {
          'ai': true,
          'strict_vault': false,
          'has_theme_toggle': true,
          'allow_local_only_notifications': true,
        },
      });
      expect(state.hasThemeToggle, isTrue);
      expect(state.allowLocalOnlyNotifications, isTrue);

      final writtenClips = <String>[];
      const filesChannel = MethodChannel('dev.matjeschk.hyprlink/files');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        filesChannel,
        (call) async {
          if (call.method == 'setClipboardText' && call.arguments is Map) {
            writtenClips.add((call.arguments as Map)['text'].toString());
            return true;
          }
          return true;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(filesChannel, null),
      );

      // Baseline poll at seq=0 must NOT drop the desktop's first copy at seq=1
      state.handleRemoteClipboardForTest({'seq': 0, 'kind': 'text', 'text': '', 'source': 'desktop'});
      state.handleRemoteClipboardForTest({'seq': 1, 'kind': 'text', 'text': 'first copy', 'source': 'desktop'});
      await Future<void>.delayed(Duration.zero);
      expect(writtenClips, ['first copy']);
      // Calling again with seq=1 is idempotent (must not re-write duplicate)
      state.handleRemoteClipboardForTest({'seq': 1, 'kind': 'text', 'text': 'first copy', 'source': 'desktop'});
      await Future<void>.delayed(Duration.zero);
      expect(writtenClips, ['first copy']);
    });
  });

  group('HyprApiClient logout everywhere, strict pinned HTTPS & TLS-pinned pairing', () {
    HttpOverrides? prevOverrides;
    setUp(() {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() {
      HttpOverrides.global = prevOverrides;
    });

    Future<({SecurityContext ctx, Uint8List certDer, String certFp, Directory tmp})> createEphemeralTls() async {
      final tmp = await Directory.systemTemp.createTemp('hyprlink_dart_tls_');
      final certFile = '${tmp.path}/cert.pem';
      final keyFile = '${tmp.path}/key.pem';
      final gen = await Process.run('openssl', [
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
        '-nodes', '-days', '1', '-subj', '/CN=localhost',
        '-keyout', keyFile, '-out', certFile,
      ]);
      expect(gen.exitCode, 0);
      final derRes = await Process.run('openssl', ['x509', '-in', certFile, '-outform', 'DER'], stdoutEncoding: null);
      expect(derRes.exitCode, 0);
      final certDer = Uint8List.fromList(derRes.stdout as List<int>);
      final certFp = sha256Fingerprint(certDer);
      final ctx = SecurityContext()
        ..useCertificateChain(certFile)
        ..usePrivateKey(keyFile);
      return (ctx: ctx, certDer: certDer, certFp: certFp, tmp: tmp);
    }

    test('refuses plaintext HTTP, empty certPin, and HTTP 302 redirects (fails closed)', () async {
      final tls = await createEphemeralTls();
      addTearDown(() => tls.tmp.delete(recursive: true));

      final httpsServer = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, tls.ctx);
      addTearDown(httpsServer.close);
      httpsServer.listen((req) async {
        req.response
          ..statusCode = 302
          ..headers.set(HttpHeaders.locationHeader, 'https://evil.example.invalid/steal')
          ..close();
      });

      // 1. Plaintext http:// must throw HttpException before opening a connection
      final httpApi = HyprApiClient(const StoredSession(baseUrl: 'http://127.0.0.1:8765', token: 'tok', certPin: 'AA:BB'));
      await expectLater(httpApi.request('GET', '/api/v1/status'), throwsA(isA<HttpException>()));

      // 2. Empty certPin must fail closed with CertificateMismatch
      final unpinnedApi = HyprApiClient(StoredSession(baseUrl: 'https://127.0.0.1:${httpsServer.port}', token: 'tok', certPin: ''));
      await expectLater(unpinnedApi.request('GET', '/api/v1/status'), throwsA(isA<CertificateMismatch>()));
      expect((await unpinnedApi.switchEndpoint('127.0.0.1:${httpsServer.port}'))['ok'], isFalse);

      // 3. 302 redirect must NOT be followed and must return ok=false with _status=302
      final pinnedApi = HyprApiClient(
        StoredSession(baseUrl: 'https://127.0.0.1:${httpsServer.port}', token: 'tok', certPin: tls.certFp),
      );
      final redirRes = await pinnedApi.request('GET', '/api/v1/status');
      expect(redirRes['ok'], isFalse);
      expect(redirRes['_status'], 302);
    });

    test('every answer can tell that the PC has locked itself', () async {
      final tls = await createEphemeralTls();
      addTearDown(() => tls.tmp.delete(recursive: true));
      final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, tls.ctx);
      addTearDown(server.close);
      server.listen((req) async {
        final refused = req.uri.path == '/api/v1/config';
        req.response
          ..statusCode = refused ? 403 : 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(refused ? {'ok': false, 'requires_vault': true} : {'ok': true, 'vault_unlocked': req.headers.value('X-Vault-Token') == 'good'}));
        await req.response.close();
      });
      var locked = 0;
      final api = HyprApiClient(StoredSession(baseUrl: 'https://127.0.0.1:${server.port}', token: 'tok', certPin: tls.certFp))
        ..onVaultLocked = () => locked++;

      await api.request('GET', '/api/v1/live');
      expect(locked, 0, reason: 'nothing was unlocked');
      api.shellToken = 'good';
      await api.request('GET', '/api/v1/live');
      expect(locked, 0);
      await api.request('POST', '/api/v1/config', body: {});
      expect(locked, 1);
      api.shellToken = 'expired';
      await api.request('GET', '/api/v1/live');
      expect(locked, 2);
    });

    test('logout forwards everywhere flag over pinned HTTPS and wipes local tokens', () async {
      final tls = await createEphemeralTls();
      addTearDown(() => tls.tmp.delete(recursive: true));

      final captured = <Map<String, dynamic>>[];
      final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, tls.ctx);
      addTearDown(server.close);
      server.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        captured.add({
          'path': req.uri.path,
          'auth': req.headers.value(HttpHeaders.authorizationHeader),
          'body': jsonDecode(raw),
        });
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true}))
          ..close();
      });

      final baseUrl = 'https://127.0.0.1:${server.port}';
      final api = HyprApiClient(StoredSession(baseUrl: baseUrl, token: 'hl_dev_abc', certPin: tls.certFp));
      api.shellToken = 'hl_vlt_xyz';

      await api.logout(everywhere: true);
      expect(captured, hasLength(1));
      expect(captured.single['path'], '/api/v1/auth/logout');
      expect(captured.single['auth'], 'Bearer hl_dev_abc');
      expect((captured.single['body'] as Map)['everywhere'], isTrue);
      expect(api.token, isEmpty);
      expect(api.shellToken, isEmpty);
      expect(api.session.certPin, isEmpty);
    });

    test('submitQrPairing verifies cert pin & independent SAS and rejects tampered server code', () async {
      // Generate an ephemeral self-signed EC P-256 cert via openssl for local HTTPS test server
      final tmp = await Directory.systemTemp.createTemp('hyprlink_dart_tls_');
      addTearDown(() => tmp.delete(recursive: true));
      final certFile = '${tmp.path}/cert.pem';
      final keyFile = '${tmp.path}/key.pem';
      final gen = await Process.run('openssl', [
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1',
        '-nodes', '-days', '1', '-subj', '/CN=localhost',
        '-keyout', keyFile, '-out', certFile,
      ]);
      expect(gen.exitCode, 0);
      final derRes = await Process.run('openssl', ['x509', '-in', certFile, '-outform', 'DER'], stdoutEncoding: null);
      expect(derRes.exitCode, 0);
      final certDer = Uint8List.fromList(derRes.stdout as List<int>);
      final certFp = sha256Fingerprint(certDer);

      final ctx = SecurityContext()
        ..useCertificateChain(certFile)
        ..usePrivateKey(keyFile);

      var tamperCode = false;
      var omitCode = false;
      final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
      addTearDown(server.close);
      server.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        final expectedCode = computePairingSas(
          pairToken: body['pair_token'].toString(),
          devicePublicKeyDer: base64Decode(body['device_public_key'].toString()),
          vaultPublicKeyDer: base64Decode(body['vault_public_key'].toString()),
          certDer: certDer,
        );
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'ok': true,
            'request_id': 'req1',
            'poll_secret': 'sec1',
            if (!omitCode) 'code': tamperCode ? '000 000' : expectedCode,
          }))
          ..close();
      });

      final qr = QrPairingPayload(
        version: 2,
        pairToken: 'abcdefghijklmnopqrstuvwxyz1234',
        fingerprint: certFp,
        hostname: 'testbox',
        urls: ['https://127.0.0.1:${server.port}'],
      );
      final devPub = base64Encode([1, 2, 3, 4]);
      final vltPub = base64Encode([5, 6, 7, 8]);

      // 1. Valid pinned cert + matching locally-derived SAS succeeds
      final api = HyprApiClient(const StoredSession());
      final okRes = await api.submitQrPairing(
        qr: qr,
        deviceName: 'Test Phone',
        devicePublicKey: devPub,
        vaultPublicKey: vltPub,
        deviceKeyHw: 'strongbox',
        vaultKeyHw: 'strongbox',
      );
      expect(okRes['ok'], isTrue);
      expect(okRes['verified_locally'], isTrue);
      expect(
        okRes['code'],
        computePairingSas(
          pairToken: qr.pairToken,
          devicePublicKeyDer: Uint8List.fromList([1, 2, 3, 4]),
          vaultPublicKeyDer: Uint8List.fromList([5, 6, 7, 8]),
          certDer: certDer,
        ),
      );

      // 2. Tampered server SAS code MUST abort pairing
      tamperCode = true;
      final badCodeRes = await api.submitQrPairing(
        qr: qr,
        deviceName: 'Test Phone',
        devicePublicKey: devPub,
        vaultPublicKey: vltPub,
        deviceKeyHw: 'strongbox',
        vaultKeyHw: 'strongbox',
      );
      expect(badCodeRes['ok'], isFalse);
      expect(badCodeRes['error'].toString().toLowerCase(), contains("codes don't match"));

      // 2b. A server that omits the SAS code MUST abort pairing too (fail closed)
      tamperCode = false;
      omitCode = true;
      final noCodeRes = await api.submitQrPairing(
        qr: qr,
        deviceName: 'Test Phone',
        devicePublicKey: devPub,
        vaultPublicKey: vltPub,
        deviceKeyHw: 'strongbox',
        vaultKeyHw: 'strongbox',
      );
      expect(noCodeRes['ok'], isFalse);
      expect(noCodeRes['error'].toString().toLowerCase(), contains("codes don't match"));
      omitCode = false;

      // 3. Mismatched TLS certificate pin MUST abort pairing
      tamperCode = false;
      final wrongQr = QrPairingPayload(
        version: 2,
        pairToken: qr.pairToken,
        fingerprint: List.filled(32, 'FF').join(':'),
        hostname: 'testbox',
        urls: ['https://127.0.0.1:${server.port}'],
      );
      final badPinRes = await api.submitQrPairing(
        qr: wrongQr,
        deviceName: 'Test Phone',
        devicePublicKey: devPub,
        vaultPublicKey: vltPub,
        deviceKeyHw: 'strongbox',
        vaultKeyHw: 'strongbox',
      );
      expect(badPinRes['ok'], isFalse);
      expect(badPinRes['error'].toString().toLowerCase(), contains("doesn't match the qr code"));
    });

    test('v2.1.2 regressions: MJPEG bounds, IPv6 learnServerIps, Vault secure flag & audio stop', () async {
      // 1. Oversized MJPEG header WITH trailing CRLFCRLF must still throw FormatException
      final hugeHeader = Uint8List.fromList([...List.filled(70 * 1024, 65), 13, 10, 13, 10]);
      await expectLater(
        parseMjpegStream(Stream.value(hugeHeader)).toList(),
        throwsA(isA<FormatException>()),
      );

      // 2. Oversized Content-Length frame (>16 MB) must throw FormatException
      final hugeFrameHdr = utf8.encode('--hyprframe\r\nContent-Length: 20000000\r\n\r\n');
      await expectLater(
        parseMjpegStream(Stream.value(hugeFrameHdr)).toList(),
        throwsA(isA<FormatException>()),
      );

      // 3. learnServerIps brackets IPv6 cleanly and filters public IPs / invalid ports
      final api = HyprApiClient(const StoredSession(baseUrl: 'https://192.168.1.10:8765', certPin: 'AA:BB'));
      final learned = await api.learnServerIps(['fd00::42', '8.8.8.8', '10.0.0.5'], 8765);
      expect(learned, isTrue);
      expect(api.session.allKnownUrls, contains('https://[fd00::42]:8765'));
      expect(api.session.allKnownUrls, contains('https://10.0.0.5:8765'));
      expect(api.session.allKnownUrls.any((u) => u.contains('8.8.8.8')), isFalse);
      expect(await api.learnServerIps(['192.168.1.99'], 0), isFalse);

      // 4. AppState.setVault toggles FLAG_SECURE and stops desktop audio when locked
      final channelCalls = <String, dynamic>{};
      const filesChannel = MethodChannel('dev.matjeschk.hyprlink/files');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        filesChannel,
        (call) async {
          channelCalls[call.method] = call.arguments;
          return true;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(filesChannel, null),
      );

      final st = AppState(api, onSessionLost: () {});
      addTearDown(st.dispose);
      api.shellToken = 'hl_vlt_test';
      st.setVault(true, triggerRefresh: false);
      await Future<void>.delayed(Duration.zero);
      expect(st.vaultOpen, isTrue);
      expect((channelCalls['setSecureWindow'] as Map?)?['enabled'], isTrue);

      st.setVault(false, triggerRefresh: false);
      await Future<void>.delayed(Duration.zero);
      expect(st.vaultOpen, isFalse);
      expect(api.shellToken, isEmpty);
      expect(channelCalls.containsKey('stopDesktopAudio'), isTrue);
      expect((channelCalls['setSecureWindow'] as Map?)?['enabled'], isFalse);
    });
  });
}
