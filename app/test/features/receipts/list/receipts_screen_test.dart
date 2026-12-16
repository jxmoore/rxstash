import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/category_icons.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/list/receipt_list_tile.dart';
import 'package:rxstash/features/receipts/list/receipt_search_field.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';

final List<Receipt> _seed = [
  receipt(
    'a',
    description: 'Amoxicillin',
    amountCents: 1000,
    serviceDate: DateTime.utc(2026, 3),
  ),
  receipt(
    'b',
    provider: 'Bright Smiles Dental',
    description: 'Cleaning',
    category: CategoryIds.dental,
    amountCents: 2000,
    status: ReimbursementStatus.submitted,
    serviceDate: DateTime.utc(2026, 5),
    tags: const ['kids'],
  ),
  receipt(
    'c',
    provider: 'City Eye Care',
    description: 'Glasses',
    category: CategoryIds.vision,
    amountCents: 3000,
    status: ReimbursementStatus.reimbursed,
    serviceDate: DateTime.utc(2025, 8),
  ),
];

/// Pumps the app on the Receipts tab with [receipts] in an in-memory DB.
Future<GoRouter> pumpReceipts(
  WidgetTester tester, {
  List<Receipt>? receipts,
  Size size = phoneSize,
}) async {
  final db = memoryDatabase();
  final repo = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    for (final r in receipts ?? _seed) {
      await repo.save(r);
    }
  });
  return await pumpApp(
    tester,
    size: size,
    initialLocation: Routes.receipts,
    db: db,
  );
}

Finder row(String id) => find.byKey(ValueKey('receipt-$id'));

/// Provider names of the visible rows, top to bottom.
List<String> visibleProviders(WidgetTester tester) {
  final tiles = tester
      .widgetList<ReceiptListTile>(find.byType(ReceiptListTile))
      .toList();
  return [for (final t in tiles) t.receipt.provider];
}

Finder sortItem(ReceiptSort sort) =>
    find.widgetWithText(CheckedPopupMenuItem<ReceiptSort>, sort.label);

Future<void> search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(ReceiptSearchField), text);
  await tester.pump(ReceiptSearchField.debounce);
  await tester.pumpAndSettle();
}

/// Opens the chip menu [chipKey] and toggles the entry [label].
Future<void> pickFilter(
  WidgetTester tester,
  String chipKey,
  String label,
) async {
  final chip = find.byKey(ValueKey(chipKey));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(CheckboxMenuButton, label));
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders a row per receipt, newest first', (tester) async {
    await pumpReceipts(tester);

    expect(visibleProviders(tester), [
      'Bright Smiles Dental',
      'Walgreens',
      'City Eye Care',
    ]);
    expect(find.text(r'$10.00'), findsOneWidget);
    expect(
      find.descendant(of: row('c'), matching: find.text('Reimbursed')),
      findsOneWidget,
    );
    // No attachment: the category icon stands in for the thumbnail.
    expect(
      find.descendant(
        of: row('b'),
        matching: find.byIcon(categoryIcon('health_and_safety')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('summary shows count, total and outstanding', (tester) async {
    await pumpReceipts(tester);

    expect(find.text(r'3 receipts · $60.00'), findsOneWidget);
    // Unreimbursed $10 + submitted $20.
    expect(find.text(r'$30.00 outstanding'), findsOneWidget);
  });

  testWidgets('search filters after the debounce', (tester) async {
    await pumpReceipts(tester);

    await tester.enterText(find.byType(ReceiptSearchField), 'walg');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byType(ReceiptListTile), findsNWidgets(3));

    await tester.pump(ReceiptSearchField.debounce);
    await tester.pumpAndSettle();
    expect(visibleProviders(tester), ['Walgreens']);
    expect(find.text(r'1 receipt · $10.00'), findsOneWidget);
  });

  testWidgets('status chip filters and Clear filters resets', (tester) async {
    await pumpReceipts(tester);

    await pickFilter(tester, 'filter-status', 'Reimbursed');
    expect(visibleProviders(tester), ['City Eye Care']);
    expect(find.text(r'$0.00 outstanding'), findsOneWidget);

    await pickFilter(tester, 'filter-status', 'Submitted');
    expect(visibleProviders(tester), ['Bright Smiles Dental', 'City Eye Care']);

    final clear = find.widgetWithText(ActionChip, 'Clear filters');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.byType(ReceiptListTile), findsNWidgets(3));
    expect(find.widgetWithText(ActionChip, 'Clear filters'), findsNothing);
  });

  testWidgets('category chip filters', (tester) async {
    await pumpReceipts(tester);

    await pickFilter(tester, 'filter-category', 'Vision');
    expect(visibleProviders(tester), ['City Eye Care']);
  });

  testWidgets('year chip lists years in the data and filters', (tester) async {
    await pumpReceipts(tester);

    await tester.tap(find.byKey(const ValueKey('filter-year')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxMenuButton, 'All years'), findsOne);
    expect(find.widgetWithText(CheckboxMenuButton, '2026'), findsOne);
    expect(find.widgetWithText(CheckboxMenuButton, '2025'), findsOne);
    expect(find.widgetWithText(CheckboxMenuButton, '2024'), findsNothing);

    await tester.tap(find.widgetWithText(CheckboxMenuButton, '2025'));
    await tester.pumpAndSettle();
    expect(visibleProviders(tester), ['City Eye Care']);

    await tester.tap(find.widgetWithText(CheckboxMenuButton, 'All years'));
    await tester.pumpAndSettle();
    expect(find.byType(ReceiptListTile), findsNWidgets(3));
  });

  testWidgets('tag chip filters', (tester) async {
    await pumpReceipts(tester);

    await pickFilter(tester, 'filter-tags', 'kids');
    expect(visibleProviders(tester), ['Bright Smiles Dental']);
  });

  testWidgets('sort menu changes the order', (tester) async {
    await pumpReceipts(tester);

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(sortItem(ReceiptSort.amountAsc));
    await tester.pumpAndSettle();
    expect(visibleProviders(tester), [
      'Walgreens',
      'Bright Smiles Dental',
      'City Eye Care',
    ]);

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(sortItem(ReceiptSort.providerAsc));
    await tester.pumpAndSettle();
    expect(visibleProviders(tester), [
      'Bright Smiles Dental',
      'City Eye Care',
      'Walgreens',
    ]);
  });

  testWidgets('no receipts yet offers Capture', (tester) async {
    final router = await pumpReceipts(tester, receipts: const []);

    expect(find.text('No receipts yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Capture'));
    await tester.pumpAndSettle();
    expect(currentPath(router), Routes.capture);
  });

  testWidgets('no matches offers Clear filters, which also clears search', (
    tester,
  ) async {
    await pumpReceipts(tester);

    await pickFilter(tester, 'filter-category', 'Dental');
    await search(tester, 'glasses');
    expect(find.text('No matching receipts'), findsOneWidget);
    expect(find.byType(ReceiptListTile), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Clear filters'));
    await tester.pumpAndSettle();
    expect(find.byType(ReceiptListTile), findsNWidgets(3));
    final field = tester.widget<SearchBar>(find.byType(SearchBar));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('tapping a row opens its detail', (tester) async {
    final router = await pumpReceipts(tester);

    await tester.tap(row('a'));
    await tester.pumpAndSettle();
    expect(currentPath(router), Routes.receiptDetail('a'));
  });

  testWidgets('wide layout highlights the open receipt', (tester) async {
    final router = await pumpReceipts(tester, size: desktopSize);

    await tester.tap(row('b'));
    await tester.pumpAndSettle();
    expect(currentPath(router), Routes.receiptDetail('b'));
    // The list stays visible next to the detail.
    expect(tester.widget<ReceiptListTile>(row('b')).selected, isTrue);
    expect(tester.widget<ReceiptListTile>(row('a')).selected, isFalse);
  });

  testWidgets('swiping a row on phone keeps the row', (tester) async {
    await pumpReceipts(tester);

    await tester.drag(row('a'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.byType(ReceiptListTile), findsNWidgets(3));
    expect(
      find.ancestor(of: row('a'), matching: find.byType(Dismissible)),
      findsOneWidget,
    );
  });

  testWidgets('wide layout has no swipe action', (tester) async {
    await pumpReceipts(tester, size: desktopSize);
    expect(find.byType(Dismissible), findsNothing);
    expect(find.byType(ReceiptListTile), findsNWidgets(3));
  });
}
