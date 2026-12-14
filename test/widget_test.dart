import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/screens/login_screen.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/theme/hypr_theme.dart';

void main() {
  testWidgets('LoginScreen renders QR-first cryptographic pairing UI without Linux password fields', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: HyprTheme.buildTheme(HyprTheme.paletteNotifier.value),
        home: LoginScreen(
          api: HyprApiClient(const StoredSession()),
          onAuthenticated: () {},
          autoScan: false,
        ),
      ),
    );

    expect(find.text('HyprLink'), findsOneWidget);
    expect(find.text('Scan QR Code on PC'), findsOneWidget);
    expect(find.text('Linux Account'), findsNothing);
    expect(find.text('Password'), findsNothing);
  });
}
