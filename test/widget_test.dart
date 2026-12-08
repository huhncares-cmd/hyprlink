import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/screens/login_screen.dart';
import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';
import 'package:hyprlink/theme/hypr_theme.dart';

void main() {
  testWidgets('LoginScreen renders branding and network discovery section', (WidgetTester tester) async {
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
    expect(find.text('Connect to your Linux desktop'), findsOneWidget);
    expect(find.text('Found on network'), findsOneWidget);
  });
}
