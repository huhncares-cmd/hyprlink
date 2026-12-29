import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/services/sha256.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/assistant_sheets.dart';
import 'package:hyprlink/widgets/vault_gate.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channels = [
    MethodChannel('dev.matjeschk.hyprlink/files'),
    MethodChannel('dev.matjeschk.hyprlink/media'),
    MethodChannel('dev.matjeschk.hyprlink/vault'),
    MethodChannel('dev.matjeschk.hyprlink/store'),
  ];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    for (final c in channels) {
      messenger.setMockMethodCallHandler(c, (_) async => null);
    }
  });

  tearDown(() {
    for (final c in channels) {
      messenger.setMockMethodCallHandler(c, null);
    }
  });

  test('locking the Vault drops assistant chats and pending confirmations from RAM immediately', () {
    final api = HyprApiClient(const StoredSession(baseUrl: 'https://192.168.1.20:8765', token: 't', certPin: 'AA'));
    final state = AppState(api, onSessionLost: () {});
    addTearDown(state.dispose);

    api.shellToken = 'hl_vlt_x';
    state.setVault(true, triggerRefresh: false);
    expect(state.vaultOpen, isTrue);

    state.ai = HyprAiState.fromJson({
      'history': [
        {'role': 'user', 'text': 'private question'},
      ],
    });
    state.pendingConfirmation = PendingCommandConfirmation.fromJson({
      'id': 'abc',
      'command': 'ls ~/secret',
      'sha256': 'a' * 64,
      'description': 'List',
      'expires_at': 9999999999.0,
    });
    expect(state.ai.history, isNotEmpty);
    expect(state.pendingConfirmation, isNotNull);

    state.setVault(false, triggerRefresh: false);
    expect(state.vaultOpen, isFalse);
    expect(api.shellToken, isEmpty);
    expect(state.ai.history, isEmpty);
    expect(state.pendingConfirmation, isNull);
  });

  test('a share needs the Vault only when the files module is Vault-protected and the Vault is locked', () async {
    final api = HyprApiClient(const StoredSession(baseUrl: 'https://192.168.1.20:8765', token: 't', certPin: 'AA'));
    final state = AppState(api, onSessionLost: () {});
    addTearDown(state.dispose);

    state.applyCapabilitiesForTest({
      'capabilities': {
        'vault_modules': {'files': true},
      },
    });
    expect(await state.shareNeedsVault(), isTrue);

    api.shellToken = 'hl_vlt_x';
    state.setVault(true, triggerRefresh: false);
    expect(await state.shareNeedsVault(), isFalse);

    state.setVault(false, triggerRefresh: false);
    state.applyCapabilitiesForTest({
      'capabilities': {
        'vault_modules': {'files': false},
      },
    });
    expect(await state.shareNeedsVault(), isFalse);
  });

  group('the Vault Key is gone', () {
    late FakeApi api;
    late AppState state;
    late List<String> calls;
    late bool needsKey;

    setUp(() {
      calls = [];
      needsKey = true;
      messenger.setMockMethodCallHandler(channels[2], (call) async {
        if (call.method != 'status') calls.add(call.method);
        if (call.method == 'vaultKeyAllowed') needsKey = false;
        return switch (call.method) {
          'status' => {'available': true, 'paired': !needsKey, 'needsVaultKey': needsKey, 'hasDeviceKey': true},
          'deviceId' => 'phone-1',
          'createVaultKey' => {'device_public_key': 'AQIDBA==', 'vault_public_key': 'BQYHCA==', 'vault_key_hw': 'strongbox'},
          'signVault' => needsKey ? throw PlatformException(code: 'INVALIDATED') : 'c2ln',
          _ => null,
        };
      });
      api = FakeApi()..lastCertDer = Uint8List.fromList([9, 10, 11, 12]);
      api.session = StoredSession(baseUrl: api.session.baseUrl, token: api.session.token, hostname: 'desk', certPin: sha256Fingerprint(api.lastCertDer));
      api.responses['/api/v1/vault/key'] = {'ok': true, '_status': 200, 'request_id': 'r', 'poll_secret': 'p', 'salt': 'test-salt', 'code': '446 368'};
      api.responses['/api/v1/vault/challenge'] = {'ok': true, '_status': 200, 'challenge_id': 'c', 'nonce': 'AAAA'};
      api.responses['/api/v1/vault/unlock'] = {'ok': true, '_status': 200, 'vault_token': 'hl_vlt_new'};
      state = AppState(api, onSessionLost: () => calls.add('LOST'))..connection = ConnectionStatus.connected;
      addTearDown(state.dispose);
    });

    Future<void> open(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(
        theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
        home: Scaffold(body: ListenableBuilder(listenable: state, builder: (_, _) => VaultGate(state: state, purpose: 'Files', child: const Text('inside')))),
      ));
      await t.pump();
      await t.tap(find.text('Unlock'));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    test('signs for this PC, and in the old way for an old one', () async {
      needsKey = false;
      final asked = <Object?>[];
      messenger.setMockMethodCallHandler(channels[2], (call) async {
        if (call.method == 'signVault') asked.add(call.arguments);
        return call.method == 'deviceId' ? 'phone-1' : 'c2ln';
      });
      for (final offered in [2, null]) {
        api.responses['/api/v1/vault/challenge'] = {'ok': true, '_status': 200, 'challenge_id': 'c', 'nonce': 'AAAA', 'signature_version': ?offered};
        expect(await state.unlockVaultWithBiometrics(), isNull);
        state.setVault(false, triggerRefresh: false);
      }
      final pin = api.session.certPin;
      expect(asked, [
        {'slot': '', 'nonce': 'AAAA', 'version': 2, 'pin': pin},
        {'slot': '', 'nonce': 'AAAA', 'version': 1, 'pin': pin},
      ]);
      expect([for (final c in api.to('/api/v1/vault/unlock')) c.body!['signature_version']], [2, 1]);
    });

    test('nothing else is forgotten', () async {
      expect(await state.unlockVaultWithBiometrics(), contains('screen lock'));
      expect(calls, ['deviceId', 'signVault']); // neither "clear" nor a lost session
    });

    testWidgets('a new one opens the Vault after the PC allowed it', (t) async {
      api.responses['/api/v1/pair/status'] = {'ok': true, '_status': 200, 'status': 'pending'};
      await open(t);
      await t.pump(const Duration(milliseconds: 1500));
      expect(find.text('446 368'), findsOneWidget);
      expect(find.text('Waiting for desk'), findsOneWidget);
      expect(calls, ['createVaultKey']);

      api.responses['/api/v1/pair/status'] = {'ok': true, '_status': 200, 'status': 'approved', 'device_id': 'phone-1'};
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(calls, ['createVaultKey', 'vaultKeyAllowed', 'deviceId', 'signVault']);
      expect(find.text('inside'), findsOneWidget);
    });

    testWidgets('declined, another code and an old PC are told', (t) async {
      api.responses['/api/v1/pair/status'] = {'ok': true, '_status': 200, 'status': 'denied'};
      await open(t);
      await t.pump(const Duration(milliseconds: 1500));
      await t.pump();
      expect(find.text('This was declined on the PC.'), findsOneWidget);
      for (final (answer, text) in [
        ({'ok': true, '_status': 200, 'request_id': 'r', 'poll_secret': 'p', 'salt': 'test-salt', 'code': '446 369'}, "The codes don't match. Pairing was stopped for your security."),
        ({'ok': false, '_status': 404}, 'For this, update HyprLink on the PC first. Or pair this phone again.'),
      ]) {
        await t.pumpWidget(const SizedBox());
        api.responses['/api/v1/vault/key'] = answer;
        await open(t);
        expect(find.text(text), findsOneWidget);
      }
      expect(calls, isNot(contains('vaultKeyAllowed')));
    });
  });

  group('the PC locks itself after a while without use', () {
    const refused = {'ok': false, '_status': 403, 'requires_vault': true, 'error': 'Vault is locked.'};
    late FakeApi api;
    late AppState state;
    late List<String> notices;

    setUp(() {
      api = FakeApi();
      state = AppState(api, onSessionLost: () {})..connection = ConnectionStatus.connected;
      notices = [];
      state.messages.listen(notices.add);
      addTearDown(state.dispose);
      state.applyCapabilitiesForTest({
        'capabilities': {
          'ai': true,
          'vault_modules': {'ai': true},
        },
      });
      api.shellToken = 'hl_vlt_old';
      state.setVault(true, triggerRefresh: false);
      state.ai = HyprAiState.fromJson(const {
        'config': {'provider': 'gemini_api', 'model': 'gemini-a'},
        'models': {
          'gemini_api': [
            {'id': 'gemini-a', 'label': 'Gemini A'},
            {'id': 'gemini-b', 'label': 'Gemini B'},
          ],
        },
      });
      state.aiLocked = false;
      api.responses['/api/v1/status'] = {'ok': true, '_status': 200, 'ai_locked': true, 'vault_unlocked': false};
    });

    test('the next poll already shows it', () async {
      api.responses['/api/v1/live'] = {'ok': true, '_status': 200, 'vault_unlocked': false};
      await state.poll();
      expect(state.moduleVaultLocked('ai'), isTrue);
      expect(api.shellToken, isEmpty);
    });

    test('coming back to the app shows it, too', () async {
      await state.refresh();
      expect(state.moduleVaultLocked('ai'), isTrue);
    });

    test('a refused change of the model locks and says so', () async {
      api.responses['/api/v1/config'] = refused;
      await state.updateConfig({'provider': 'gemini_api', 'model': 'gemini-b'});
      await Future<void>.delayed(Duration.zero);
      expect(state.moduleVaultLocked('ai'), isTrue);
      expect(notices, ['Locked. Unlock to continue.']);
    });

    test('any other refusal keeps models and chats', () async {
      api.responses['/api/v1/config'] = {'ok': false, '_status': 500, 'error': 'Broken'};
      await state.updateConfig({'model': 'gemini-b'});
      await Future<void>.delayed(Duration.zero);
      expect(state.vaultOpen, isTrue);
      expect((state.ai.model, state.ai.modelsFor('gemini_api').length), ('gemini-a', 2));
      expect(notices, ['Broken']);
    });

    test('a late answer to an old request does not lock again', () {
      api.shellToken = 'hl_vlt_new';
      api.checkVault('hl_vlt_old', refused);
      api.checkVault('', const {'ok': true, 'vault_unlocked': false});
      expect(state.vaultOpen, isTrue);
    });

    testWidgets('an open list of models asks for the fingerprint and comes back afterwards', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
        home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => ModelsSheet.show(context, state), child: const Text('open')))),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Gemini B'), findsOneWidget);
      final data = state.ai;

      state.setVault(false, triggerRefresh: false);
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byType(VaultGate), findsOneWidget);
      expect(find.text('Gemini B'), findsNothing);

      api.shellToken = 'hl_vlt_new';
      state.setVault(true, triggerRefresh: false);
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Loading…'), findsOneWidget);
      state.ai = data;
      state.aiLocked = false;
      state.notifyListeners();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Gemini B'), findsOneWidget);
    });
  });
}
