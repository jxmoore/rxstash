import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/dashboard/dashboard_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';
import '../../test_temp.dart';

final List<Receipt> _seed = [
  receipt(
    'a',
    serviceDate: DateTime.utc(2026, 3, 4),
    amountCents: 1000,
    createdAt: DateTime.utc(2026, 3, 4),
  ),
  receipt(
    'b',
    provider: 'Bright Smiles Dental',
    category: CategoryIds.dental,
    serviceDate: DateTime.utc(2026, 5, 6),
    amountCents: 3000,
    status: ReimbursementStatus.submitted,
    createdAt: DateTime.utc(2026, 5, 6),
  ),
  receipt(
    'c',
    provider: 'City Eye Care',
    category: CategoryIds.vision,
    serviceDate: DateTime.utc(2026, 8),
    amountCents: 6000,
    status: ReimbursementStatus.reimbursed,
    createdAt: DateTime.utc(2026, 8),
  ),
  receipt(
    'old',
    provider: 'Old Clinic',
    category: CategoryIds.medical,
    serviceDate: DateTime.utc(2024, 2),
    amountCents: 500,
    createdAt: DateTime.utc(2024, 2),
  ),
];

/// Pumps the app on the Home tab with [receipts], "today" pinned to
/// 2026-12-15. Returns the router and the provider container.
Future<(GoRouter, ProviderContainer, LocalReceiptRepository)> pumpDashboard(
  WidgetTester tester, {
  List<Receipt>? receipts,
  Size size = phoneSize,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final db = memoryDatabase();
  final repo = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    for (final r in receipts ?? _seed) {
      await repo.save(r);
    }
  });

  final router = createAppRouter();
  addTearDown(router.dispose);
  final imageDir = tempDir('rxstash_dashboard_test');
  final container = ProviderContainer(
    overrides: [
      routerProvider.overrideWithValue(router),
      appDatabaseProvider.overrideWithValue(db),
      imageStoreProvider.overrideWith((ref) async => ImageStore(imageDir)),
      dashboardClockProvider.overrideWithValue(() => DateTime(2026, 12, 15)),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    container.dispose();
    await db.close();
    deleteTempDir(imageDir);
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const RxStashApp()),
  );
  await tester.pumpAndSettle();
  return (router, container, repo);
}

String tileText(WidgetTester tester, String key) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data)
    .join(' | ');

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first run shows the welcome and a Capture button', (
    tester,
  ) async {
    final (router, _, _) = await pumpDashboard(tester, receipts: const []);

    expect(find.text('Welcome to RxStash'), findsOneWidget);
    expect(find.byKey(const ValueKey('dashboard-year')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('dashboard-capture')));
    await tester.pumpAndSettle();
    expect(currentPath(router), Routes.capture);
  });

  testWidgets('tiles show outstanding and this year totals', (tester) async {
    await pumpDashboard(tester);

    expect(tileText(tester, 'tile-outstanding'), contains(r'$45.00'));
    expect(
      tileText(tester, 'tile-outstanding'),
      contains('2 unreimbursed · 1 submitted'),
    );
    expect(tileText(tester, 'tile-reimbursed'), contains(r'$60.00'));
    expect(tileText(tester, 'tile-reimbursed'), contains('Reimbursed in 2026'));
    expect(tileText(tester, 'tile-spent'), contains(r'$100.00'));
    expect(tileText(tester, 'tile-count'), contains('3'));
    expect(tileText(tester, 'tile-count'), contains('4 in all'));
  });

  testWidgets('chart, categories and recent receipts', (tester) async {
    await pumpDashboard(tester);

    expect(find.text('Spending by month, 2026'), findsOneWidget);
    final august = tester.widget<Tooltip>(
      find.byKey(const ValueKey('month-8')),
    );
    expect(august.message, r'Aug: $60.00');

    await tester.ensureVisible(find.byKey(const ValueKey('category-vision')));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('category-vision')),
        matching: find.text('60%'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('category-pharmacy')),
        matching: find.text('10%'),
      ),
      findsOneWidget,
    );
    // Other years don't count toward the breakdown.
    expect(find.byKey(const ValueKey('category-medical')), findsNothing);

    for (final id in ['a', 'b', 'c', 'old']) {
      expect(find.byKey(ValueKey('recent-$id')), findsOneWidget);
    }
  });

  testWidgets('totals update live', (tester) async {
    final (_, _, repo) = await pumpDashboard(tester);

    await tester.runAsync(
      () => repo.save(
        receipt(
          'new',
          serviceDate: DateTime.utc(2026, 12),
          amountCents: 2500,
          createdAt: DateTime.utc(2026, 12),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tileText(tester, 'tile-outstanding'), contains(r'$70.00'));
    expect(tileText(tester, 'tile-spent'), contains(r'$125.00'));
    expect(find.byKey(const ValueKey('recent-new')), findsOneWidget);
  });

  testWidgets('the year selector switches the yearly figures', (tester) async {
    await pumpDashboard(tester);

    await tester.tap(find.byKey(const ValueKey('dashboard-year')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, '2024'));
    await tester.pumpAndSettle();

    expect(tileText(tester, 'tile-spent'), contains(r'$5.00'));
    expect(tileText(tester, 'tile-spent'), contains('Spent in 2024'));
    // Outstanding is every year, so it doesn't change.
    expect(tileText(tester, 'tile-outstanding'), contains(r'$45.00'));
  });

  testWidgets('tiles open the receipts list with the matching filter', (
    tester,
  ) async {
    final (router, container, _) = await pumpDashboard(tester);

    await tapKey(tester, 'tile-outstanding');
    expect(currentPath(router), Routes.receipts);
    expect(
      container.read(receiptFilterProvider),
      const ReceiptFilter(
        statuses: {
          ReimbursementStatus.unreimbursed,
          ReimbursementStatus.submitted,
        },
      ),
    );

    router.go(Routes.home);
    await tester.pumpAndSettle();
    await tapKey(tester, 'tile-reimbursed');
    expect(
      container.read(receiptFilterProvider),
      const ReceiptFilter(
        years: {2026},
        statuses: {ReimbursementStatus.reimbursed},
      ),
    );

    router.go(Routes.home);
    await tester.pumpAndSettle();
    await tapKey(tester, 'category-dental');
    expect(currentPath(router), Routes.receipts);
    expect(
      container.read(receiptFilterProvider),
      const ReceiptFilter(years: {2026}, categories: {CategoryIds.dental}),
    );

    router.go(Routes.home);
    await tester.pumpAndSettle();
    await tapKey(tester, 'recent-see-all');
    expect(container.read(receiptFilterProvider), const ReceiptFilter());
  });

  testWidgets('a recent receipt opens its detail', (tester) async {
    final (router, _, _) = await pumpDashboard(tester);

    await tapKey(tester, 'recent-b');
    expect(currentPath(router), Routes.receiptDetail('b'));
  });

  testWidgets('desktop uses two columns', (tester) async {
    await pumpDashboard(tester, size: desktopSize);

    final chart = tester.getTopLeft(find.text('Spending by month, 2026'));
    final recent = tester.getTopLeft(find.text('Recent receipts'));
    expect(recent.dx, greaterThan(chart.dx + 200));
    expect(recent.dy, chart.dy);
    // All four tiles on one row.
    final outstanding = tester.getTopLeft(
      find.byKey(const ValueKey('tile-outstanding')),
    );
    final count = tester.getTopLeft(find.byKey(const ValueKey('tile-count')));
    expect(count.dy, outstanding.dy);
  });
}
