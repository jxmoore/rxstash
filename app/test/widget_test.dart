import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/features/dashboard/dashboard_screen.dart';

import 'app/helpers.dart';

void main() {
  testWidgets('app starts on the dashboard', (tester) async {
    // The dashboard reads the database, so use the in-memory one.
    await pumpApp(tester, size: phoneSize);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.text('RxStash'), findsOneWidget);
  });
}
