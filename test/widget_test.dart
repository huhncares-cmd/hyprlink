import 'package:flutter_test/flutter_test.dart';
import 'package:hyprlink/main.dart';

void main() {
  testWidgets('HyprLink renders login screen', (WidgetTester tester) async {
    await tester.pumpWidget(const HyprLinkApp());
    await tester.pumpAndSettle();
    expect(find.text('HyprLink'), findsOneWidget);
  });
}
