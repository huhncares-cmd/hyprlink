import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channels = [
    MethodChannel('dev.matjeschk.hyprlink/files'),
    MethodChannel('dev.matjeschk.hyprlink/media'),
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
}
