import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/screens/login_screen.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/about_sheet.dart';
import 'package:hyprlink/widgets/vault_gate.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
      home: child,
    );

void main() {
  testWidgets('LoginScreen renders QR-first cryptographic pairing UI without Linux password fields', (WidgetTester tester) async {
    await tester.pumpWidget(
      _wrap(
        LoginScreen(
          api: HyprApiClient(const StoredSession()),
          onAuthenticated: () {},
          autoScan: false,
        ),
      ),
    );

    expect(find.text('HyprLink'), findsOneWidget);
    expect(find.text('Scan QR Code on PC'), findsOneWidget);
    expect(find.text('About HyprLink'), findsOneWidget);
    expect(find.text('Linux Account'), findsNothing);
    expect(find.text('Password'), findsNothing);
  });

  testWidgets('LoginScreen manual URI input rejects invalid pairing QR strings', (WidgetTester tester) async {
    await tester.pumpWidget(
      _wrap(
        LoginScreen(
          api: HyprApiClient(const StoredSession()),
          onAuthenticated: () {},
          autoScan: false,
        ),
      ),
    );

    await tester.tap(find.text('Enter pairing code manually'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'http://insecure.example/not-hyprlink');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.textContaining('Invalid HyprLink pairing QR code'), findsOneWidget);
  });

  testWidgets('AboutSheet displays version, protocol, license, author, and Copy Info button', (WidgetTester tester) async {
    final api = HyprApiClient(
      const StoredSession(
        hostname: 'hc-arch',
        certPin: '16:C3:67:B9:EF:47:75:BF:B0:41:B4:B1:74:35:73:E6',
      ),
    );
    await tester.pumpWidget(_wrap(Scaffold(body: AboutSheet(api: api))));
    await tester.pumpAndSettle();

    expect(find.text('HyprLink'), findsOneWidget);
    expect(find.text('v2 · QR + EC P-256'), findsOneWidget);
    expect(find.text('GPL-3.0-or-later'), findsOneWidget);
    expect(find.text('Raphael Matjeschk'), findsOneWidget);
    expect(find.text('hc-arch'), findsOneWidget);
    expect(find.text('Copy Info'), findsOneWidget);
  });

  testWidgets('VaultGate blocks protected content when locked and renders child when unlocked', (WidgetTester tester) async {
    const vaultChannel = MethodChannel('dev.matjeschk.hyprlink/vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      vaultChannel,
      (call) async => {'available': true, 'paired': true, 'has_device_key': true, 'has_vault_key': true, 'vault_key_hw': 'strongbox'},
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vaultChannel, null),
    );

    final api = HyprApiClient(const StoredSession());
    final state = AppState(api, onSessionLost: () {});
    addTearDown(state.dispose);

    state.vaultOpen = false;
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: VaultGate(
            state: state,
            purpose: 'Terminal',
            child: const Text('PROTECTED_CONTENT'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PROTECTED_CONTENT'), findsNothing);
    expect(find.textContaining('Terminal'), findsWidgets);

    state.vaultOpen = true;
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: VaultGate(
            state: state,
            purpose: 'Terminal',
            child: const Text('PROTECTED_CONTENT'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PROTECTED_CONTENT'), findsOneWidget);
  });
}
