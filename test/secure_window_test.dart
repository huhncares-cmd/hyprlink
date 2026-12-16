import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/services/native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const filesChannel = MethodChannel('dev.matjeschk.hyprlink/files');
  const storeChannel = MethodChannel('dev.matjeschk.hyprlink/store');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<bool> secureCalls;
  late Map<String, String?> store;

  setUp(() {
    Native.resetSecureWindowForTest();
    secureCalls = [];
    store = {};
    messenger.setMockMethodCallHandler(filesChannel, (call) async {
      if (call.method == 'setSecureWindow') {
        secureCalls.add((call.arguments as Map)['enabled'] == true);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(storeChannel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      final key = args['key'].toString();
      switch (call.method) {
        case 'get':
          return store[key];
        case 'set':
          store[key] = args['value'] as String?;
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(filesChannel, null);
    messenger.setMockMethodCallHandler(storeChannel, null);
    Native.resetSecureWindowForTest();
  });

  test('sensitive screens set FLAG_SECURE by default', () async {
    await Native.setVaultSecure(true);
    expect(Native.secureWindowWanted, isTrue);
    expect(secureCalls.last, isTrue);

    await Native.setVaultSecure(false);
    await Native.pushSecureOverlay();
    expect(secureCalls.last, isTrue);
    await Native.popSecureOverlay();
    expect(secureCalls.last, isFalse);
  });

  test('screenshot opt-in clears FLAG_SECURE immediately and persists', () async {
    await Native.setVaultSecure(true);
    await Native.pushSecureOverlay();
    expect(secureCalls.last, isTrue);

    await Native.setAllowScreenshots(true);
    expect(Native.allowScreenshots, isTrue);
    expect(Native.secureWindowWanted, isFalse);
    expect(secureCalls.last, isFalse);
    expect(store['allow_screenshots'], '1');

    // Opening further sensitive overlays must not re-enable protection while opted in.
    await Native.pushSecureOverlay();
    expect(secureCalls.last, isFalse);
  });

  test('revoking the opt-in restores protection on open sensitive screens', () async {
    await Native.setAllowScreenshots(true);
    await Native.setVaultSecure(true);
    expect(secureCalls.last, isFalse);

    await Native.setAllowScreenshots(false);
    expect(secureCalls.last, isTrue);
    expect(store['allow_screenshots'], '0');
  });

  test('persisted preference is restored, unknown values stay protected', () async {
    store['allow_screenshots'] = '1';
    expect(await Native.loadAllowScreenshots(), isTrue);

    store['allow_screenshots'] = 'yes';
    expect(await Native.loadAllowScreenshots(), isFalse);

    store.remove('allow_screenshots');
    expect(await Native.loadAllowScreenshots(), isFalse);
  });
}
