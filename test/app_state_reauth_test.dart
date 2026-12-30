import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/compat.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';

/// API client double: scripted challenge/verify answers, no network.
class _FakeApi extends HyprApiClient {
  _FakeApi() : super(const StoredSession(baseUrl: 'https://192.168.1.20:8765', token: 'old', certPin: 'AA'));

  Object? challenge; // Map response or an exception to throw
  Object? verify;
  Map<String, dynamic> health = {'ok': true, '_status': 200};
  int challengeCalls = 0;

  @override
  Future<Map<String, dynamic>> authDeviceChallenge(String deviceId) async {
    challengeCalls++;
    final c = challenge;
    if (c is Exception) throw c;
    return c as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> verifyDeviceChallenge(String deviceId, Map<String, dynamic> challenge, String signature) async {
    final v = verify;
    if (v is Exception) throw v;
    final res = v as Map<String, dynamic>;
    if (res['ok'] == true) session = session.copyWith(token: 'fresh');
    return res;
  }

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    Duration timeout = const Duration(seconds: 15),
  }) async =>
      path == '/api/v1/health' ? health : {'ok': true, '_status': 200};

  @override
  Future<DiscoveredHost?> findPinnedDesktop({bool deepScan = true}) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const vault = MethodChannel('dev.matjeschk.hyprlink/vault');
  const files = MethodChannel('dev.matjeschk.hyprlink/files');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late int clearCalls;
  late String deviceId;
  late PlatformException? signError;

  setUp(() {
    clearCalls = 0;
    deviceId = 'dev-1';
    signError = null;
    AppState.reauthRetryDelay = const Duration(seconds: 5);
    messenger.setMockMethodCallHandler(vault, (call) async {
      switch (call.method) {
        case 'deviceId':
          return deviceId;
        case 'signDevice':
          if (signError != null) throw signError!;
          return 'sig';
        case 'clear':
          clearCalls++;
          return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(files, (_) async => null);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(vault, null);
    messenger.setMockMethodCallHandler(files, null);
  });

  ({AppState state, _FakeApi api, List<int> lost}) build() {
    final api = _FakeApi();
    final lost = <int>[];
    final state = AppState(api, onSessionLost: () => lost.add(1));
    addTearDown(state.dispose);
    return (state: state, api: api, lost: lost);
  }

  Map<String, dynamic> okChallenge() => {'ok': true, 'nonce': 'n', 'challenge_id': 'c', '_status': 200};

  group('classifyReauthFailure', () {
    test('device_unknown and 401 are explicit rejects', () {
      expect(AppState.classifyReauthFailure({'_status': 401, 'device_unknown': true}), DeviceReauthResult.rejected);
      expect(AppState.classifyReauthFailure({'_status': 401, 'device_unknown': false}), DeviceReauthResult.rejected);
      expect(AppState.classifyReauthFailure({'_status': 403, 'device_unknown': true}), DeviceReauthResult.rejected);
    });

    test('rate limits, server errors and empty answers are transient', () {
      for (final status in [0, 429, 500, 502, 503, 403]) {
        expect(AppState.classifyReauthFailure({'_status': status, 'ok': false}), DeviceReauthResult.transient,
            reason: 'status $status');
      }
      expect(AppState.classifyReauthFailure(const {}), DeviceReauthResult.transient);
    });
  });

  group('_handle401', () {
    test('successful silent re-auth keeps the pairing and session', () async {
      final t = build();
      t.api.challenge = okChallenge();
      t.api.verify = {'ok': true, 'token': 'fresh', '_status': 200};
      await t.state.handle401ForTest();
      expect(clearCalls, 0);
      expect(t.lost, isEmpty);
      expect(t.api.token, 'fresh');
    });

    test('device_unknown from the desktop clears the device key and ends the session', () async {
      final t = build();
      t.api.challenge = {'ok': false, '_status': 401, 'device_unknown': true};
      await t.state.handle401ForTest();
      expect(clearCalls, 1);
      expect(t.lost, [1]);
    });

    test('rejected signature (401 on verify) clears the device key', () async {
      final t = build();
      t.api.challenge = okChallenge();
      t.api.verify = {'ok': false, '_status': 401, 'device_unknown': false};
      await t.state.handle401ForTest();
      expect(clearCalls, 1);
      expect(t.lost, [1]);
    });

    test('a PC with a newer protocol does not end the pairing, the update brings the login back', () async {
      final t = build();
      t.api.challenge = {'ok': false, '_status': 401, 'device_unknown': true};
      t.api.health = {'ok': true, '_status': 200, 'version': '9.0.0', 'auth_protocol': kAuthProtocol + 1};
      await t.state.handle401ForTest();
      expect(t.state.compatProblem.tooOld, TooOld.app);
      expect(clearCalls, 0);
      expect(t.lost, isEmpty);
    });

    test('Wi-Fi drop during re-auth keeps the device key and session', () async {
      final t = build();
      t.api.challenge = const SocketException('Network is unreachable');
      await t.state.handle401ForTest();
      expect(clearCalls, 0);
      expect(t.lost, isEmpty);
    });

    test('timeouts, rate limits and 5xx keep the device key', () async {
      for (final failure in <Object>[
        const HttpException('Connection closed before full header was received'),
        {'ok': false, '_status': 429},
        {'ok': false, '_status': 503},
      ]) {
        final t = build();
        t.api.challenge = failure;
        await t.state.handle401ForTest();
        expect(clearCalls, 0, reason: '$failure');
        expect(t.lost, isEmpty, reason: '$failure');
      }
    });

    test('network failure on verify keeps the device key', () async {
      final t = build();
      t.api.challenge = okChallenge();
      t.api.verify = const SocketException('Connection reset by peer');
      await t.state.handle401ForTest();
      expect(clearCalls, 0);
      expect(t.lost, isEmpty);
    });

    test('invalidated keystore key is a reject, a temporary keystore error is not', () async {
      var t = build();
      t.api.challenge = okChallenge();
      signError = PlatformException(code: 'INVALIDATED');
      await t.state.handle401ForTest();
      expect(clearCalls, 1);
      expect(t.lost, [1]);

      clearCalls = 0;
      t = build();
      t.api.challenge = okChallenge();
      signError = PlatformException(code: 'KEYSTORE_BUSY', message: 'busy');
      await t.state.handle401ForTest();
      expect(clearCalls, 0);
      expect(t.lost, isEmpty);
    });

    test('transient failures back off before the next re-auth attempt', () async {
      final t = build();
      t.api.challenge = const SocketException('offline');
      await t.state.handle401ForTest();
      await t.state.handle401ForTest();
      expect(t.api.challengeCalls, 1);

      AppState.reauthRetryDelay = Duration.zero;
      final t2 = build();
      t2.api.challenge = const SocketException('offline');
      await t2.state.handle401ForTest();
      await t2.state.handle401ForTest();
      expect(t2.api.challengeCalls, 2);
    });
  });
}
