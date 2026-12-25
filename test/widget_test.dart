import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pagobus/main.dart';
import 'package:pagobus/screens/lock_screen.dart';

void main() {
  testWidgets('PagoBus app starts and shows the lock screen when a PIN is set',
      (WidgetTester tester) async {
    // The app loads settings and the PIN state from SharedPreferences before
    // showing the home screen; without a mock the platform channel is missing
    // and the app stays on its loading spinner forever.
    // A stored PIN hash makes the app start on the lock screen, which (unlike
    // the home screen) needs no SQLite database, so it runs in a plain test.
    SharedPreferences.setMockInitialValues({'app_lock_pin_hash': 'test'});

    await tester.pumpWidget(const PagoBusApp());
    // pumpAndSettle can't be used: looping animations never settle.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(LockScreen), findsOneWidget);
  });
}
