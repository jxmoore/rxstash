import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/features/capture/capture_screen.dart';
import 'package:rxstash/features/dashboard/dashboard_screen.dart';
import 'package:rxstash/features/receipts/receipt_detail_screen.dart';
import 'package:rxstash/features/receipts/receipt_edit_screen.dart';
import 'package:rxstash/features/receipts/receipts_screen.dart';
import 'package:rxstash/features/settings/settings_screen.dart';

import 'helpers.dart';

Finder navLabel(Type navType, String label) =>
    find.descendant(of: find.byType(navType), matching: find.text(label));

void main() {
  group('phone layout', () {
    testWidgets('uses a bottom NavigationBar and the Capture FAB', (
      tester,
    ) async {
      await pumpApp(tester, size: phoneSize);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('switches tabs', (tester) async {
      final router = await pumpApp(tester, size: phoneSize);

      await tester.tap(navLabel(NavigationBar, 'Receipts'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptsScreen), findsOneWidget);
      expect(currentPath(router), Routes.receipts);

      await tester.tap(navLabel(NavigationBar, 'Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      await tester.tap(navLabel(NavigationBar, 'Home'));
      await tester.pumpAndSettle();
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(currentPath(router), Routes.home);
    });

    testWidgets('Capture FAB opens /capture full screen', (tester) async {
      final router = await pumpApp(tester, size: phoneSize);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(currentPath(router), Routes.capture);
      expect(find.byType(CaptureScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets('receipt detail is pushed over the list', (tester) async {
      final router = await pumpApp(
        tester,
        size: phoneSize,
        initialLocation: Routes.receipts,
      );
      expect(find.byType(ReceiptsScreen), findsOneWidget);

      router.go(Routes.receiptDetail('r1'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptDetailScreen), findsOneWidget);
      // The list is underneath, offstage.
      expect(find.byType(ReceiptsScreen), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptsScreen), findsOneWidget);
      expect(find.byType(ReceiptDetailScreen), findsNothing);
    });

    testWidgets('tabs keep their own stacks', (tester) async {
      final router = await pumpApp(tester, size: phoneSize);
      router.go(Routes.receiptDetail('r1'));
      await tester.pumpAndSettle();

      await tester.tap(navLabel(NavigationBar, 'Home'));
      await tester.pumpAndSettle();
      await tester.tap(navLabel(NavigationBar, 'Receipts'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptDetailScreen), findsOneWidget);
      expect(currentPath(router), Routes.receiptDetail('r1'));
    });

    testWidgets('edit and new receipt routes', (tester) async {
      final router = await pumpApp(tester, size: phoneSize);

      router.go(Routes.receiptEdit('r1'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReceiptEditScreen>(find.byType(ReceiptEditScreen))
            .receiptId,
        'r1',
      );

      router.go(Routes.newReceipt);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReceiptEditScreen>(find.byType(ReceiptEditScreen))
            .receiptId,
        isNull,
      );
    });
  });

  group('desktop layout', () {
    testWidgets('uses an extended NavigationRail', (tester) async {
      await pumpApp(tester, size: desktopSize);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isTrue,
      );
    });

    testWidgets('rail is compact below 1200', (tester) async {
      await pumpApp(tester, size: mediumDesktopSize);
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
        isFalse,
      );
    });

    testWidgets('switches tabs with the rail', (tester) async {
      final router = await pumpApp(tester, size: desktopSize);

      await tester.tap(navLabel(NavigationRail, 'Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(currentPath(router), Routes.settings);

      await tester.tap(navLabel(NavigationRail, 'Receipts'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptsScreen), findsOneWidget);
      expect(currentPath(router), Routes.receipts);
    });

    testWidgets('rail Capture action opens /capture', (tester) async {
      final router = await pumpApp(tester, size: desktopSize);

      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byType(FloatingActionButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(currentPath(router), Routes.capture);
      expect(find.byType(CaptureScreen), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('selected receipt shows next to the list', (tester) async {
      final router = await pumpApp(
        tester,
        size: desktopSize,
        initialLocation: Routes.receipts,
      );
      expect(find.byType(ReceiptsScreen), findsOneWidget);
      expect(find.text('No receipt selected'), findsOneWidget);

      router.go(Routes.receiptDetail('r1'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptsScreen), findsOneWidget);
      expect(find.byType(ReceiptDetailScreen), findsOneWidget);

      final listRect = tester.getRect(find.byType(ReceiptsScreen));
      final detailRect = tester.getRect(find.byType(ReceiptDetailScreen));
      expect(detailRect.left, greaterThanOrEqualTo(listRect.right));
    });
  });
}
