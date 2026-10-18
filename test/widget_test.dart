import 'package:flutter_test/flutter_test.dart';
import 'package:grocermind_ai/main.dart';

void main() {
  testWidgets('App starts on the splash screen', (tester) async {
    await tester.pumpWidget(const GrocerMindApp());
    expect(find.text('GrocerMind AI'), findsOneWidget);
    // Let the splash timer finish so no timers are left pending.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
  });
}
