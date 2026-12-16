import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/screens/login_screen.dart';
import 'package:hyprlink/screens/tabs/pc_tab.dart';
import 'package:hyprlink/services/app_state.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/theme/hypr_theme.dart';
import 'package:hyprlink/widgets/about_sheet.dart';
import 'package:hyprlink/widgets/markdown_message_view.dart';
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
        hostname: 'test-desktop',
        certPin: '01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF',
      ),
    );
    await tester.pumpWidget(_wrap(Scaffold(body: AboutSheet(api: api))));
    await tester.pumpAndSettle();

    expect(find.text('HyprLink'), findsOneWidget);
    expect(find.text('v2 · QR + EC P-256'), findsOneWidget);
    expect(find.text('GPL-3.0-or-later'), findsOneWidget);
    expect(find.text('Raphael Matjeschk'), findsOneWidget);
    expect(find.text('test-desktop'), findsOneWidget);
    expect(find.text('Copy Info'), findsOneWidget);
  });

  testWidgets('VaultGate blocks protected content when locked and renders child when unlocked', (WidgetTester tester) async {
    const vaultChannel = MethodChannel('dev.matjeschk.hyprlink/vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      vaultChannel,
      (call) async => {'available': true, 'paired': true, 'hasDeviceKey': true, 'hasVaultKey': true, 'vaultKeyHw': 'strongbox'},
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
    expect(find.text('Unlock Vault'), findsOneWidget);
    expect(find.textContaining('StrongBox'), findsOneWidget);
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

  testWidgets('PcTab Quick Actions renders universal desktop controls and gates optional tiles by capability', (WidgetTester tester) async {
    final api = HyprApiClient(const StoredSession());
    final state = AppState(api, onSessionLost: () {});
    addTearDown(state.dispose);

    state.modules = {
      'quick_actions': true,
      'media': false,
      'terminal': false,
      'screen': false,
      'windows': false,
      'notifications': false,
      'scrcpy': false,
    };
    state.hasThemeToggle = false;

    await tester.pumpWidget(_wrap(Scaffold(body: PcTab(state: state))));
    await tester.pumpAndSettle();

    expect(find.text('Quick Actions'), findsOneWidget);
    expect(find.text('Lock'), findsOneWidget);
    expect(find.text('Wake'), findsOneWidget);
    expect(find.text('Sleep'), findsOneWidget);
    expect(find.text('Fullscreen'), findsOneWidget);
    expect(find.text('Float'), findsOneWidget);
    expect(find.text('Close Win'), findsOneWidget);

    // Bar-specific buttons must be gone
    expect(find.text('Reload Bar'), findsNothing);
    expect(find.text('AI Bar'), findsNothing);
    expect(find.text('Calendar'), findsNothing);

    // Theme & Media tiles are gated by capability/module flags
    expect(find.text('Theme'), findsNothing);
    expect(find.text('Vol +'), findsNothing);

    // Enabling hasThemeToggle + media makes them appear
    state.hasThemeToggle = true;
    state.modules = {...state.modules, 'media': true};
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Vol +'), findsOneWidget);
  });

  testWidgets('MarkdownMessageView hides Run on untagged code blocks and requires confirmation for bash blocks', (WidgetTester tester) async {
    final executed = <String>[];

    // 1. Untagged code fence must NOT expose Run in Shell
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: MarkdownMessageView(
            text: '```\nrm -rf /tmp/test\n```',
            onRunCommand: executed.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Run in Shell'), findsNothing);

    // 2. Explicit bash block requires explicit dialog confirmation
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: MarkdownMessageView(
            text: '```bash\necho hello\n```',
            onRunCommand: executed.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Run in Shell'), findsOneWidget);

    await tester.tap(find.text('Run in Shell'));
    await tester.pumpAndSettle();
    expect(find.text('Run command in desktop shell?'), findsOneWidget);
    expect(executed, isEmpty);

    // Cancel must not run the command
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(executed, isEmpty);

    // Confirming Run executes the exact command
    await tester.tap(find.text('Run in Shell'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    expect(executed, ['echo hello']);
  });
}
