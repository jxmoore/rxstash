import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/features/dashboard/dashboard_screen.dart';

void main() {
  testWidgets('app starts on the dashboard', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: RxStashApp()));
    await tester.pumpAndSettle();
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.text('RxStash'), findsOneWidget);
  });
}
